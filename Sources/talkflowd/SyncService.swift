import AppKit
import CryptoKit
import Foundation

/// Runs `EncryptedSync` for the app: when the user turns it on (Settings > Connections), at launch, every few
/// minutes, after a meeting's notes are written, and when a note is deleted. All of it off the main thread;
/// the Settings page shows the last result. Opt-in and off by default.
final class SyncService: ObservableObject {
    static let shared = SyncService()

    @Published private(set) var enabled = Preferences.syncEnabled
    @Published private(set) var folder: URL? = Preferences.syncFolderPath.map { URL(fileURLWithPath: $0) }
    @Published private(set) var running = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastReport: SyncReport?
    /// A sentence for Settings when the last sync could not run at all.
    @Published private(set) var problem: String?

    /// Notes changed on disk (a pull brought some in). Set by AppDelegate to refresh the Notes list.
    var onPulled: (() -> Void)?

    private let queue = DispatchQueue(label: "talkflow.sync", qos: .utility)
    private var timer: Timer?
    private let store = NoteStore(root: NoteStore.defaultRoot)
    static let interval: TimeInterval = 5 * 60

    /// The code that unlocks these notes on another Mac, while sync has a key.
    var recoveryCode: String? { SyncKey.load().map(SyncKey.recoveryCode(for:)) }

    private init() {}

    /// At launch: starts the timer and syncs once when sync is on.
    func apply() {
        timer?.invalidate()
        timer = nil
        guard enabled, folder != nil else { return }
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.syncNow() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        syncNow()
    }

    /// Turns sync on with the folder the user picked. A key is made the first time; `recoveryCode`, when
    /// given, is another Mac's code, so both Macs share one key and read each other's notes.
    @discardableResult
    func enable(folder: URL, recoveryCode: String? = nil) -> String? {
        if let code = recoveryCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
            guard let key = SyncKey.fromRecoveryCode(code) else {
                return "That recovery code isn't right. Check it against the one on your other Mac."
            }
            guard SyncKey.save(key) else { return "talkflow couldn't save the key on this Mac." }
        } else if SyncKey.load() == nil {
            SyncKey.create()
        }
        guard SyncKey.load() != nil else { return "talkflow couldn't save the key on this Mac." }
        Preferences.syncFolderPath = folder.path
        Preferences.syncEnabled = true
        self.folder = folder
        enabled = true
        problem = nil
        print("talkflowd: encrypted sync turned on")
        apply()
        return nil
    }

    /// Stops syncing. The key stays, so turning it back on keeps reading the same notes; what is already in
    /// the folder stays there, sealed.
    func disable() {
        Preferences.syncEnabled = false
        enabled = false
        timer?.invalidate()
        timer = nil
        print("talkflowd: encrypted sync turned off")
    }

    func syncNow() {
        guard enabled, let folder, !running else { return }
        guard let key = SyncKey.load() else {
            problem = "The sync key is missing on this Mac. Turn sync off and on with your recovery code."
            return
        }
        running = true
        let store = self.store
        queue.async { [weak self] in
            let report: SyncReport?
            let reachable = FileManager.default.fileExists(atPath: folder.path)
            report = reachable ? EncryptedSync(store: store, folder: folder, key: key).sync() : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.running = false
                if let report {
                    self.lastReport = report
                    self.lastSync = Date()
                    self.problem = report.failed > 0 ? "\(report.failed) note(s) couldn't sync. talkflow will try again." : nil
                    print("talkflowd: sync: pulled \(report.pulled), pushed \(report.pushed), unchanged \(report.unchanged), other keys \(report.foreign), failed \(report.failed)")
                    if report.pulled > 0 { self.onPulled?() }
                } else {
                    self.problem = "The sync folder isn't there. Is the drive connected?"
                }
            }
        }
    }

    /// A deleted note leaves the sync folder too, so the other Mac's copy is the only one left.
    func noteDeleted(_ id: String) {
        guard enabled, let folder, let key = SyncKey.load() else { return }
        let store = self.store
        queue.async { EncryptedSync(store: store, folder: folder, key: key).forget(noteID: id) }
    }

    /// Lets the user pick the folder: iCloud Drive, Dropbox, Google Drive or any folder.
    static func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Sync here"
        panel.message = "Pick a folder your cloud drive syncs, such as one in iCloud Drive. Only sealed files go in it."
        let icloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if FileManager.default.fileExists(atPath: icloud.path) { panel.directoryURL = icloud }
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }
}
