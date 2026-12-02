import Foundation

/// `--keystest`: the API key file and the reinstall check, in a temporary
/// folder (TALKFLOW_KEYS_DIR, set by main.swift before anything reads it).
/// No Keychain, no network, never the real keys. Results in
/// $TMPDIR/talkflow-keystest.log, ending "ALL PASS"; exits 1 if any fail.
enum KeysSelfTest {
    private static let logURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("talkflow-keystest.log")

    private static func report(_ line: String) {
        print("talkflowd: [keystest] \(line)")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }

    static func run() -> Never {
        try? FileManager.default.removeItem(at: logURL)
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            report("\(ok ? "ok   " : "FAIL ") \(name)")
            if !ok { failures += 1 }
        }
        let fm = FileManager.default
        let dir = APIKeys.directory
        check("K00 runs in a temp folder", dir.path.hasPrefix(fm.temporaryDirectory.path) || dir.path.hasPrefix("/private/var") || dir.path.hasPrefix("/var"))

        // Key file
        check("K01 no key at first", !APIKeys.hasKey(.openAI) && !APIKeys.hasKey(.anthropic))
        check("K02 save trims and returns true", APIKeys.save("  sk-test-openai-123456  \n", for: .openAI))
        check("K03 key reads back", APIKeys.key(for: .openAI) == "sk-test-openai-123456")
        let perms = (try? fm.attributesOfItem(atPath: APIKeys.fileURL.path))?[.posixPermissions] as? Int
        check("K04 file is 0600", perms == 0o600)
        let dirPerms = (try? fm.attributesOfItem(atPath: dir.path))?[.posixPermissions] as? Int
        check("K05 folder is 0700", dirPerms == 0o700)
        let excluded = (try? dir.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup
        check("K06 folder left out of backups", excluded == true)
        APIKeys.save("sk-ant-test-654321", for: .anthropic)
        APIKeys.remove(.openAI)
        check("K07 removing one keeps the other", !APIKeys.hasKey(.openAI) && APIKeys.key(for: .anthropic) == "sk-ant-test-654321")
        let onDisk = (try? Data(contentsOf: APIKeys.fileURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
        check("K08 file holds only what is saved", onDisk == ["anthropic": "sk-ant-test-654321"])
        let leftovers = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".tmp") }
        check("K09 no temp files left", leftovers.isEmpty)

        // Pure verdicts
        let a = InstallIdentity.Identity(volume: "V", inode: 1)
        let b = InstallIdentity.Identity(volume: "V", inode: 2)
        check("K10 nothing stored: first launch", InstallIdentity.decide(stored: nil, current: a, markerAge: nil) == .firstLaunch)
        check("K11 same bundle: unchanged", InstallIdentity.decide(stored: a, current: a, markerAge: nil) == .unchanged)
        check("K12 same bundle with a stale marker: unchanged", InstallIdentity.decide(stored: a, current: a, markerAge: 10) == .unchanged)
        check("K13 new bundle, fresh marker: updated", InstallIdentity.decide(stored: a, current: b, markerAge: 30) == .updated)
        check("K14 new bundle, no marker: reinstalled", InstallIdentity.decide(stored: a, current: b, markerAge: nil) == .reinstalled)
        check("K15 new bundle, marker over a day old: reinstalled",
              InstallIdentity.decide(stored: a, current: b, markerAge: InstallIdentity.markerLifetime + 1) == .reinstalled)
        check("K16 marker from the future: reinstalled", InstallIdentity.decide(stored: a, current: b, markerAge: -5) == .reinstalled)
        check("K17 other volume: reinstalled",
              InstallIdentity.decide(stored: a, current: .init(volume: "W", inode: 1), markerAge: nil) == .reinstalled)

        // End to end on fake bundles
        let apps = fm.temporaryDirectory.appendingPathComponent("talkflow-keystest-apps-\(UUID().uuidString)")
        let app = apps.appendingPathComponent("talkflow.app")
        try? fm.createDirectory(at: app, withIntermediateDirectories: true)
        check("K20 a bare binary is skipped", InstallIdentity.checkAtLaunch(bundle: apps) == nil)
        check("K21 first launch records, keeps keys", InstallIdentity.checkAtLaunch(bundle: app) == .firstLaunch && APIKeys.hasKey(.anthropic))
        check("K22 relaunch: unchanged", InstallIdentity.checkAtLaunch(bundle: app) == .unchanged && APIKeys.hasKey(.anthropic))
        // deploy.sh-style: written into the same folder.
        fm.createFile(atPath: app.appendingPathComponent("Info.plist").path, contents: Data("x".utf8))
        check("K23 files changed inside the bundle: unchanged", InstallIdentity.checkAtLaunch(bundle: app) == .unchanged)
        // Moved on the same disk.
        let moved = apps.appendingPathComponent("moved/talkflow.app")
        try? fm.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.moveItem(at: app, to: moved)
        check("K24 moved on the same disk: unchanged", InstallIdentity.checkAtLaunch(bundle: moved) == .unchanged && APIKeys.hasKey(.anthropic))
        // Updater-style swap.
        let staged = apps.appendingPathComponent("staged.app")
        try? fm.createDirectory(at: staged, withIntermediateDirectories: true)
        InstallIdentity.markUpdatePending()
        _ = try? fm.replaceItemAt(moved, withItemAt: staged)
        check("K25 updater swap: updated, keys kept", InstallIdentity.checkAtLaunch(bundle: moved) == .updated && APIKeys.hasKey(.anthropic))
        check("K26 marker consumed", !fm.fileExists(atPath: InstallIdentity.updateMarkerURL.path))
        // Trashed and installed again.
        try? fm.removeItem(at: moved)
        let fresh = apps.appendingPathComponent("talkflow-copy")
        try? fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        // Hold an inode so the new folder can't reuse the old one's number.
        try? fm.moveItem(at: fresh, to: moved.deletingLastPathComponent().appendingPathComponent("talkflow.app"))
        let verdict = InstallIdentity.checkAtLaunch(bundle: moved)
        check("K27 reinstall: keys removed", verdict == .reinstalled && !APIKeys.hasKey(.anthropic) && !APIKeys.hasKey(.openAI)
              && !fm.fileExists(atPath: APIKeys.fileURL.path))
        check("K28 after a reinstall, the next launch is unchanged", InstallIdentity.checkAtLaunch(bundle: moved) == .unchanged)
        check("K29 save works again after", APIKeys.save("sk-again-000000000", for: .openAI) && APIKeys.hasKey(.openAI))
        // A failed swap clears its marker.
        InstallIdentity.markUpdatePending()
        InstallIdentity.clearUpdatePending()
        check("K30 failed update leaves no marker", !fm.fileExists(atPath: InstallIdentity.updateMarkerURL.path))

        try? fm.removeItem(at: apps)
        try? fm.removeItem(at: dir)
        report(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }
}
