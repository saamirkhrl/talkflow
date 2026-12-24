import Foundation

/// The user's own API keys, in a file only this user can read:
/// `~/Library/Application Support/<bundle id>/keys.json` (folder 0700, file
/// 0600, left out of Time Machine), apart from the user's data folder.
///
/// Not the Keychain: talkflow is signed with its own certificate rather than an
/// Apple team ID, so macOS ties a Keychain item to the exact build that saved
/// it and asked for the login password after every update and reinstall.
/// Keys saved there by older versions are left alone (reading them would show
/// that prompt); the user adds the key once more.
///
/// Dragging the app to the Trash runs no code, so the keys are dropped at the
/// next launch instead: `InstallIdentity.checkAtLaunch()` sees a freshly
/// installed bundle (one the updater did not put there) and calls `removeAll()`.
/// Stats, settings and notes in `UserData.directory` are never touched.
enum APIKeys {
    enum Provider: String {
        case openAI = "openai"
        case anthropic = "anthropic"
        /// The key of the user's own Microsoft Foundry resource (AzureFoundry).
        case azure = "azure"
        /// The key of the user's own OpenRouter account (OpenRouter).
        case openRouter = "openrouter"

        var name: String {
            switch self {
            case .openAI: return "OpenAI"
            case .anthropic: return "Anthropic"
            case .azure: return "Azure AI Foundry"
            case .openRouter: return "OpenRouter"
            }
        }
    }

    /// TALKFLOW_KEYS_DIR is for tests only, so they never touch the real keys.
    static let directory: URL = {
        if let dir = ProcessInfo.processInfo.environment["TALKFLOW_KEYS_DIR"] { return URL(fileURLWithPath: dir) }
        let id = Bundle.main.bundleIdentifier ?? "com.samir.talkflow"
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/\(id)")
    }()

    static var fileURL: URL { directory.appendingPathComponent("keys.json") }

    /// Read once and kept, so a hold never waits on the disk.
    private static var cache: [String: String]?
    private static let lock = NSLock()

    static func key(for provider: Provider) -> String? {
        lock.lock(); defer { lock.unlock() }
        let value = loaded()[provider.rawValue] ?? ""
        return value.isEmpty ? nil : value
    }

    static func hasKey(_ provider: Provider) -> Bool { key(for: provider) != nil }

    @discardableResult
    static func save(_ value: String, for provider: Provider) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock(); defer { lock.unlock() }
        var keys = loaded()
        keys[provider.rawValue] = trimmed.isEmpty ? nil : trimmed
        let ok = write(keys)
        if ok { cache = keys } else { print("talkflowd: could not save the \(provider.name) key to \(fileURL.path)") }
        return ok
    }

    static func remove(_ provider: Provider) {
        lock.lock(); defer { lock.unlock() }
        var keys = loaded()
        keys[provider.rawValue] = nil
        _ = write(keys)
        cache = keys
    }

    /// Every saved key, gone (a reinstall, or Uninstall).
    static func removeAll() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
        cache = [:]
    }

    /// The folder, created 0700 and left out of backups. Shared with `InstallIdentity`.
    static func ensureDirectory() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // Callers hold `lock`.
    private static func loaded() -> [String: String] {
        if let cache { return cache }
        let keys = (try? Data(contentsOf: fileURL))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        cache = keys
        return keys
    }

    /// Written to a 0600 temporary file and renamed over, so a crash never leaves half a file.
    private static func write(_ keys: [String: String]) -> Bool {
        let fm = FileManager.default
        if keys.isEmpty {
            try? fm.removeItem(at: fileURL)
            return !fm.fileExists(atPath: fileURL.path)
        }
        guard (try? ensureDirectory()) != nil,
              let data = try? JSONSerialization.data(withJSONObject: keys, options: [.sortedKeys]) else { return false }
        let temp = directory.appendingPathComponent(".keys-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        guard rename(temp.path, fileURL.path) == 0 else {
            try? fm.removeItem(at: temp)
            return false
        }
        return true
    }
}

/// Tells a reinstall from an update, so a fresh install starts with no saved
/// API keys while an update keeps them.
///
/// The identity of an install is its bundle folder's volume and inode. Moving
/// the app on the same disk keeps both; copying it from the disk image (a new
/// install, or a reinstall after it was trashed) makes a new folder. The
/// updater swaps in a new folder too, so it leaves `update-pending` just
/// before the swap. deploy.sh writes into the existing folder, so dev
/// installs look unchanged.
enum InstallIdentity {
    struct Identity: Codable, Equatable {
        let volume: String
        let inode: UInt64
    }

    enum Verdict: Equatable { case firstLaunch, unchanged, updated, reinstalled }

    static var stateURL: URL { APIKeys.directory.appendingPathComponent("install.json") }
    static var updateMarkerURL: URL { APIKeys.directory.appendingPathComponent("update-pending") }
    /// An older marker is a leftover from an update that never relaunched.
    static let markerLifetime: TimeInterval = 24 * 3600

    /// Pure: what this launch is.
    static func decide(stored: Identity?, current: Identity, markerAge: TimeInterval?) -> Verdict {
        guard let stored else { return .firstLaunch }
        if stored == current { return .unchanged }
        if let markerAge, markerAge >= 0, markerAge < markerLifetime { return .updated }
        return .reinstalled
    }

    static func identity(of bundle: URL) -> Identity? {
        var info = stat()
        guard stat(bundle.path, &info) == 0 else { return nil }
        let volume = (try? bundle.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString ?? "unknown"
        return Identity(volume: volume, inode: UInt64(info.st_ino))
    }

    /// First thing at launch, from an installed talkflow.app only.
    @discardableResult
    static func checkAtLaunch(bundle: URL = Bundle.main.bundleURL, now: Date = Date()) -> Verdict? {
        guard bundle.pathExtension == "app", let current = identity(of: bundle) else { return nil }
        let fm = FileManager.default
        let stored = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(Identity.self, from: $0) }
        let markerDate = (try? fm.attributesOfItem(atPath: updateMarkerURL.path))?[.modificationDate] as? Date
        let verdict = decide(stored: stored, current: current, markerAge: markerDate.map { now.timeIntervalSince($0) })
        try? fm.removeItem(at: updateMarkerURL)
        if verdict == .reinstalled {
            APIKeys.removeAll()
            print("talkflowd: this is a fresh install, so saved API keys were removed")
        }
        if verdict != .unchanged, (try? APIKeys.ensureDirectory()) != nil, let data = try? JSONEncoder().encode(current) {
            try? data.write(to: stateURL, options: .atomic)
        }
        return verdict
    }

    /// The updater, just before it swaps the bundle.
    static func markUpdatePending() {
        guard (try? APIKeys.ensureDirectory()) != nil else { return }
        FileManager.default.createFile(atPath: updateMarkerURL.path, contents: Data(), attributes: [.posixPermissions: 0o600])
    }

    /// The updater, when the swap failed.
    static func clearUpdatePending() {
        try? FileManager.default.removeItem(at: updateMarkerURL)
    }
}
