import CryptoKit
import Foundation

/// `talkflowd --synctest`: the opt-in encrypted sync, on two temporary note
/// stores (Mac A and Mac B) and one temporary sync folder. No network, and never
/// the real notes, keys folder or sync folder (main.swift points
/// TALKFLOW_KEYS_DIR at a temporary folder before anything reads it). Results in
/// $TMPDIR/talkflow-synctest.log, ending "ALL PASS"; exits 1 if any fail.
enum SyncSelfTest {
    private static let logURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("talkflow-synctest.log")

    static func run() -> Never {
        try? FileManager.default.removeItem(at: logURL)
        report("--- synctest ---")
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("talkflow-synctest-\(UUID().uuidString)")
        let keysDir = APIKeys.directory
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        let a = NoteStore(root: work.appendingPathComponent("mac-a"))
        let b = NoteStore(root: work.appendingPathComponent("mac-b"))
        let syncFolder = work.appendingPathComponent("cloud", isDirectory: true)
        try? fm.createDirectory(at: syncFolder, withIntermediateDirectories: true)
        let started = Date(timeIntervalSince1970: 1_780_000_000)

        /// Any setup step that cannot run is a failure, never a pass.
        func stop(_ message: String) -> Never {
            report("FAIL " + message)
            try? fm.removeItem(at: work)
            if keysDir.path.contains("talkflow-synctest-") { try? fm.removeItem(at: keysDir) }
            report("\(failures + 1) FAILURES")
            exit(1)
        }

        // MARK: Key

        let key = SyncKey.create()
        check("S01 create saves the key", SyncKey.load() != nil, "no key on disk")
        let keyBytes = SyncKey.bytes(of: key)
        check("S02 the key is 256 bits", keyBytes.count == 32, "\(keyBytes.count) bytes")
        let filePerms = (try? fm.attributesOfItem(atPath: SyncKey.fileURL.path))?[.posixPermissions] as? Int
        check("S03 the key file is 0600", filePerms == 0o600, filePerms.map { String($0, radix: 8) } ?? "none")
        let dirPerms = (try? fm.attributesOfItem(atPath: APIKeys.directory.path))?[.posixPermissions] as? Int
        check("S04 the keys folder is 0700", dirPerms == 0o700, dirPerms.map { String($0, radix: 8) } ?? "none")
        check("S05 the key saved reads back the same", SyncKey.load().map { SyncKey.bytes(of: $0) } == keyBytes)

        let code = SyncKey.recoveryCode(for: key)
        let groups = code.split(separator: "-")
        check("S06 the recovery code is 14 groups of 4", groups.count == 14 && groups.allSatisfy { $0.count == 4 }, code)
        check("S07 the code leaves out I, L, O and U", !code.contains(where: { "ILOU".contains($0) }), code)
        check("S08 the recovery code round-trips",
              SyncKey.fromRecoveryCode(code).map { SyncKey.bytes(of: $0) } == keyBytes, code)
        let loose = " " + code.lowercased().replacingOccurrences(of: "-", with: "") + "\n"
        check("S09 lowercase, spaces and no dashes are accepted",
              SyncKey.fromRecoveryCode(loose).map { SyncKey.bytes(of: $0) } == keyBytes)
        var typo = Array(code)
        typo[0] = typo[0] == "0" ? "2" : "0"
        check("S10 a one-character typo is rejected", SyncKey.fromRecoveryCode(String(typo)) == nil, String(typo))
        var checksumTypo = Array(code)
        checksumTypo[checksumTypo.count - 1] = checksumTypo.last == "0" ? "2" : "0"
        check("S11 a typo in the checksum is rejected", SyncKey.fromRecoveryCode(String(checksumTypo)) == nil)
        check("S12 a short code is rejected", SyncKey.fromRecoveryCode(String(code.dropLast(6))) == nil)

        // MARK: Sealing

        let otherKey = SymmetricKey(size: .bits256)
        let plain = Data("a meeting note".utf8)
        let sealed = (try? SyncBox.seal(plain, key: key, aad: "20261202-120000-1a2b/note.json")) ?? Data()
        check("S13 seal then open gives the bytes back",
              SyncBox.open(sealed, key: key, aad: "20261202-120000-1a2b/note.json") == plain)
        check("S14 the header is TFS1 and version 1",
              Array(sealed.prefix(4)) == Array("TFS1".utf8) && sealed[sealed.startIndex + 4] == 1, "\(sealed.prefix(5).map { $0 })")
        check("S15 another key cannot open it",
              SyncBox.open(sealed, key: otherKey, aad: "20261202-120000-1a2b/note.json") == nil)
        check("S16 swapped aad (another note) cannot open it",
              SyncBox.open(sealed, key: key, aad: "20261202-120000-1a2b/summary.json") == nil)
        check("S17 a file that is not ours is refused", SyncBox.open(Data("plain text".utf8), key: key, aad: "x") == nil)
        check("S18 a truncated file is refused", SyncBox.open(sealed.dropLast(4), key: key, aad: "20261202-120000-1a2b/note.json") == nil)
        check("S19 sealed bytes hold no plaintext", String(decoding: sealed, as: UTF8.self).contains("meeting") == false)

        // MARK: A writes

        guard let readyNote = made(a, title: "Zebra Qwux Project", started: started) else { stop("could not make note A") }
        try? a.save(Transcript(turns: [
            TranscriptTurn(speaker: "you", start: 0, end: 3, text: "Pineapple quilateral marigold."),
            TranscriptTurn(speaker: "s1", start: 3, end: 6, text: "Tangerine blueprint."),
        ]), for: readyNote.id)
        // The audio is not synced, so this marker must never show up in the sync folder.
        try? Data("AUDIOBYTES-keep-me-here".utf8)
            .write(to: a.audioFolder(for: readyNote.id).appendingPathComponent("mix.caf"))
        // Recording: must never be synced.
        guard let recording = try? a.create(title: "Still recording", started: started) else {
            stop("could not make the recording note")
        }

        let syncA = EncryptedSync(store: a, folder: syncFolder, key: key)
        let firstPush = syncA.push()
        check("S20 push sends the ready note only", firstPush.pushed == 1 && firstPush.failed == 0, "\(firstPush)")
        check("S21 a note that is recording is not synced",
              !fm.fileExists(atPath: syncA.root.appendingPathComponent(syncA.folderName(for: recording.id)).path))
        let noteDir = syncA.root.appendingPathComponent(syncA.folderName(for: readyNote.id))
        let contents = ((try? fm.contentsOfDirectory(atPath: noteDir.path)) ?? []).sorted()
        check("S22 the note folder holds the manifest and one file per note file",
              contents.count == 3 && contents.contains("manifest.tfs")
              && contents.filter { $0.hasSuffix(".tfs") && $0 != "manifest.tfs" }.count == 2, "\(contents)")
        check("S23 no temp files were left behind", contents.allSatisfy { !$0.hasSuffix(".tmp") }, "\(contents)")
        check("S24 the audio folder is not in the sync folder",
              !fm.fileExists(atPath: noteDir.appendingPathComponent("audio").path))

        // Nothing in the folder may say which note it is, or what was said in it.
        let raw = rawBytes(of: syncFolder, fm: fm)
        let text = String(decoding: raw, as: UTF8.self)
        let secrets = ["Zebra", "Qwux", "Pineapple", "quilateral", "marigold", "Tangerine", "blueprint",
                       "AUDIOBYTES", readyNote.id, recording.id, "note.json", "transcript.json"]
        let leaked = secrets.filter { text.contains($0) }
        check("S25 the sync folder holds no note id, title, transcript word, file name or audio", leaked.isEmpty,
              "\(leaked) at \(syncFolder.path)")
        check("S26 the sync folder names are the keyed hashes",
              fm.fileExists(atPath: syncA.root.appendingPathComponent(syncA.folderName(for: recording.id)).path) == false
              && syncA.folderName(for: readyNote.id).count == 32)

        // MARK: B reads

        let syncB = EncryptedSync(store: b, folder: syncFolder, key: key)
        let firstPull = syncB.pull()
        check("S27 B pulls the note", firstPull.pulled == 1 && firstPull.foreign == 0 && firstPull.failed == 0, "\(firstPull)")
        check("S28 B's note files are byte for byte A's", sameFiles(a, b, id: readyNote.id))
        check("S29 B reads a real note", b.meta(readyNote.id)?.title == "Zebra Qwux Project"
              && b.transcript(readyNote.id)?.turns.count == 2)
        check("S30 B has no audio for it", !b.hasAudio(readyNote.id))

        let secondPull = syncB.pull()
        check("S31 pulling again changes nothing", secondPull.pulled == 0 && secondPull.unchanged == 1, "\(secondPull)")

        // MARK: B changes it

        guard var edited = b.meta(readyNote.id) else { stop("B has no meta after the pull") }
        edited.title = "Rewritten By B"
        try? b.save(edited)
        let pushB = syncB.push()
        check("S32 B pushes the newer title", pushB.pushed == 1, "\(pushB)")
        let pullA = syncA.pull()
        check("S33 A takes the newer note", pullA.pulled == 1 && a.meta(readyNote.id)?.title == "Rewritten By B", "\(pullA)")
        check("S34 A's files now match B's", sameFiles(a, b, id: readyNote.id))
        let pullA2 = syncA.pull()
        check("S35 A has nothing left to take", pullA2.pulled == 0 && pullA2.unchanged >= 1, "\(pullA2)")

        // MARK: Rubbish in the folder

        // Sorts before the hex folder names, so it is met first.
        let garbage = syncA.root.appendingPathComponent("000-garbage", isDirectory: true)
        try? fm.createDirectory(at: garbage, withIntermediateDirectories: true)
        try? Data("not a manifest".utf8).write(to: garbage.appendingPathComponent("manifest.tfs"))
        guard let secondNote = made(a, title: "Second Note", started: started.addingTimeInterval(60)) else {
            stop("could not make note C")
        }
        let pushA2 = syncA.push()
        check("S36 A pushes the new note", pushA2.pushed == 1, "\(pushA2)")
        let pullB2 = syncB.pull()
        check("S37 a folder that is not a note counts as foreign", pullB2.foreign == 1, "\(pullB2)")
        check("S38 the notes after it still pull", pullB2.pulled == 1 && b.meta(secondNote.id) != nil, "\(pullB2)")
        check("S39 the rubbish is left exactly as it was",
              (try? Data(contentsOf: garbage.appendingPathComponent("manifest.tfs"))) == Data("not a manifest".utf8))

        // Another key's folder: readable by nobody here, and left alone.
        let c = NoteStore(root: work.appendingPathComponent("mac-c"))
        guard let otherNote = made(c, title: "Other Key Note", started: started) else { stop("could not make note D") }
        let syncC = EncryptedSync(store: c, folder: syncFolder, key: otherKey)
        _ = syncC.push()
        let pullB3 = syncB.pull()
        check("S40 another key's folder counts as foreign", pullB3.foreign == 2 && pullB3.failed == 0, "\(pullB3)")
        check("S41 another key's note is never pulled", b.meta(otherNote.id) == nil
              && pullB3.pulled == 0)
        check("S42 the other key can still read its own note",
              syncC.pull().pulled == 0 && syncC.pull().unchanged >= 1)

        // A validly sealed manifest whose note id talkflow would never make.
        let badID = "not-a-note"
        let badDir = syncA.root.appendingPathComponent(syncA.folderName(for: badID), isDirectory: true)
        try? fm.createDirectory(at: badDir, withIntermediateDirectories: true)
        let badManifest = EncryptedSync.Manifest(noteID: badID, updated: Date().timeIntervalSince1970,
                                                files: [.init(name: "note.json", sha256: String(repeating: "0", count: 64))])
        if let sealedBad = try? syncA.sealManifest(badManifest) {
            try? sealedBad.write(to: badDir.appendingPathComponent("manifest.tfs"))
        }
        let pullB4 = syncB.pull()
        check("S43 an id talkflow would never make is refused",
              pullB4.failed == 1 && !fm.fileExists(atPath: b.root.appendingPathComponent(badID).path), "\(pullB4)")
        check("S44 the refused folder is not deleted", fm.fileExists(atPath: badDir.path))

        // MARK: Forget

        syncA.forget(noteID: secondNote.id)
        check("S45 forget removes the note from the sync folder",
              !fm.fileExists(atPath: syncA.root.appendingPathComponent(syncA.folderName(for: secondNote.id)).path))
        syncA.forget(noteID: "../../etc")
        check("S46 forget refuses an id that is not a note",
              fm.fileExists(atPath: syncA.root.appendingPathComponent(syncA.folderName(for: readyNote.id)).path))

        // MARK: Done

        try? fm.removeItem(at: work)
        if keysDir.path.contains("talkflow-synctest-") { try? fm.removeItem(at: keysDir) }
        report(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Helpers

    /// A ready note with a title, in a store of this test's own.
    private static func made(_ store: NoteStore, title: String, started: Date) -> NoteMeta? {
        guard var meta = try? store.create(title: title, started: started) else { return nil }
        meta.state = .ready
        meta.duration = 6
        meta.speakers = [NoteSpeaker(key: "you", name: nil)]
        guard (try? store.save(meta)) != nil else { return nil }
        return meta
    }

    /// Every note file, on both, byte for byte (a file on neither counts as the same).
    private static func sameFiles(_ one: NoteStore, _ two: NoteStore, id: String) -> Bool {
        EncryptedSync.files.allSatisfy { name in
            let a = try? Data(contentsOf: one.folder(for: id).appendingPathComponent(name))
            let b = try? Data(contentsOf: two.folder(for: id).appendingPathComponent(name))
            return a == b
        }
    }

    /// Every byte of every file in the folder, so a check can look for text that
    /// must not be there.
    private static func rawBytes(of folder: URL, fm: FileManager) -> Data {
        var out = Data()
        for name in (try? fm.subpathsOfDirectory(atPath: folder.path)) ?? [] {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(name)) { out.append(data) }
        }
        return out
    }

    private static var failures = 0

    private static func check(_ label: String, _ ok: Bool, _ detail: String = "") {
        report((ok ? "ok   " : "FAIL ") + label + (ok || detail.isEmpty ? "" : " -> " + detail))
        if !ok { failures += 1 }
    }

    /// stdout goes to the app log; also written next to the other self-test
    /// results so the caller can read it directly.
    private static func report(_ line: String) {
        print("talkflowd: [synctest] \(line)")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}
