import CryptoKit
import Foundation

// Opt-in end-to-end encrypted sync of meeting notes, through a folder the user
// picks (an iCloud Drive, Dropbox or Google Drive folder, say).
//
// talkflow is private and on-device, and sync keeps that promise. A note is
// sealed with AES-GCM on this Mac and only the sealed bytes are written to that
// folder, so whatever cloud holds it sees nothing but ciphertext. The key never
// leaves the Mac (`SyncKey` keeps it beside `keys.json`), apart from the user
// carrying it to another Mac themselves as a recovery code. There is no
// talkflow server. The audio is never synced: the recording stays on the Mac it
// was made on.
//
// What the folder holds:
//   talkflow-sync/v1/<note>/manifest.tfs   the note's id, when it changed, the hash of each file
//   talkflow-sync/v1/<note>/<file>.tfs     one sealed copy of each note JSON file
// A folder's name is a hash of the key and the note id, and a file's name is a
// hash of the key, the note id and its own name, so nothing kept in the folder
// says which note or which file it is.

// MARK: - The key

/// The one secret sync rests on: a 256-bit key kept in this Mac's keys folder,
/// `sync-key` (0600, in the 0700 folder `APIKeys` makes), never in the Keychain
/// for the reason `APIKeys` gives: this app is signed with its own certificate,
/// so a Keychain item asks for the login password after every update.
///
/// A reinstall removes `keys.json` (`APIKeys.removeAll`) but leaves this file
/// alone, on purpose: the notes already in the sync folder stay readable here,
/// and the recovery code is how they come back on another Mac. `remove()` is the
/// deliberate way to forget the key.
enum SyncKey {
    /// Beside `keys.json`, in the same 0700 folder, 0600 and left out of backups.
    static var fileURL: URL { APIKeys.directory.appendingPathComponent("sync-key") }

    /// The saved key, or nil when there is none or the file is damaged.
    static func load() -> SymmetricKey? {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8),
              let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              raw.count == 32 else { return nil }
        return SymmetricKey(data: raw)
    }

    /// A new random key, saved. This is the key another Mac needs (as the
    /// recovery code) to read the notes this one writes.
    @discardableResult
    static func create() -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        if !save(key) { print("talkflowd: could not save the sync key to \(fileURL.path)") }
        return key
    }

    /// Forgets the key on this Mac. What is already in the sync folder stays,
    /// readable again only with the recovery code.
    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: Recovery code

    /// The key as a code the user can write down or carry to another Mac: the 32
    /// bytes in base32 (Crockford's alphabet, which leaves out I, L, O and U so
    /// the code cannot be misread), in groups of four with dashes, and one last
    /// group that is a checksum of those bytes, so a copied code is caught before
    /// it is used.
    static func recoveryCode(for key: SymmetricKey) -> String {
        let raw = bytes(of: key)
        let text = Array(base32(raw) + checksum(for: raw))
        var groups: [String] = []
        var index = 0
        while index < text.count {
            groups.append(String(text[index ..< min(index + 4, text.count)]))
            index += 4
        }
        return groups.joined(separator: "-")
    }

    /// The key a recovery code holds, or nil when the code is not one (a
    /// mistyped character, a wrong length, or a checksum that does not match).
    /// Lowercase, spaces and missing dashes are all accepted, because that is
    /// how a code arrives when someone reads it off a note.
    static func fromRecoveryCode(_ code: String) -> SymmetricKey? {
        let cleaned = code.filter { !$0.isWhitespace && $0 != "-" }.map(canonical)
        // 32 bytes are 52 base32 characters; the checksum is 4 more.
        guard cleaned.count == 56 else { return nil }
        let payload = String(cleaned[0 ..< 52])
        let given = String(cleaned[52 ..< 56])
        guard let raw = deBase32(payload), raw.count == 32, checksum(for: raw) == given else { return nil }
        return SymmetricKey(data: raw)
    }

    // MARK: Bytes

    static func bytes(of key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }

    /// Crockford's base32 alphabet: no I, L, O or U, so 1, 0 and the letters
    /// around them cannot be confused.
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    private static func base32(_ raw: Data) -> String {
        var out = ""
        var buffer = 0
        var bits = 0
        for byte in raw {
            buffer = ((buffer << 8) | Int(byte)) & 0xFFF
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[(buffer >> bits) & 0x1F])
            }
        }
        if bits > 0 { out.append(alphabet[(buffer << (5 - bits)) & 0x1F]) }
        return out
    }

    private static func deBase32(_ text: String) -> Data? {
        var out: [UInt8] = []
        var buffer = 0
        var bits = 0
        for character in text {
            guard let value = alphabet.firstIndex(of: canonical(character)) else { return nil }
            buffer = ((buffer << 5) | value) & 0xFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8((buffer >> bits) & 0xFF))
            }
        }
        // A code is 260 bits: 32 bytes and 4 padding bits that must be zero.
        guard bits < 5, (buffer & ((1 << bits) - 1)) == 0 else { return nil }
        return Data(out)
    }

    /// What a character reads as: O reads as 0, I and L as 1. Anything else
    /// keeps its uppercase form when that is still one character (so a letter
    /// that uppercases to two is left as it is, and the alphabet rejects it).
    private static func canonical(_ character: Character) -> Character {
        switch character {
        case "o", "O": return "0"
        case "i", "I", "l", "L": return "1"
        default:
            let upper = String(character).uppercased()
            return upper.count == 1 ? upper.first! : character
        }
    }

    /// Four characters from the first 20 bits of SHA256(key), so one wrong
    /// character in a code is caught before a single note is written.
    private static func checksum(for raw: Data) -> String {
        String(base32(Data(SHA256.hash(data: raw))).prefix(4))
    }

    /// Written to a 0600 temporary file and renamed over, so a crash never leaves
    /// half a key.
    @discardableResult
    static func save(_ key: SymmetricKey) -> Bool {
        let fm = FileManager.default
        guard (try? APIKeys.ensureDirectory()) != nil else { return false }
        let temp = APIKeys.directory.appendingPathComponent(".sync-key-\(UUID().uuidString).tmp")
        let text = Data(bytes(of: key).base64EncodedString().utf8)
        guard fm.createFile(atPath: temp.path, contents: text, attributes: [.posixPermissions: 0o600]) else { return false }
        guard rename(temp.path, fileURL.path) == 0 else {
            try? fm.removeItem(at: temp)
            return false
        }
        return true
    }
}

// MARK: - Sealing

/// One sealed file: AES-GCM, with a header so a file that is not talkflow's
/// sync data is refused before any decryption is tried.
///
///   "TFS1"    four magic bytes
///   1         the layout version (this one)
///   ...       AES.GCM's combined form: nonce, ciphertext, tag
///
/// The AAD binds a ciphertext to the note and file it belongs to, so a file
/// cannot be moved to another note (or renamed) without the check failing.
enum SyncBox {
    static let magic: [UInt8] = Array("TFS1".utf8)
    /// Bumped only if this layout changes; a newer file is refused by an older
    /// build (its version byte fails the check).
    static let version: UInt8 = 1

    static func seal(_ data: Data, key: SymmetricKey, aad: String) throws -> Data {
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(aad.utf8))
        guard let combined = box.combined else { throw SyncError(message: "This note could not be sealed.") }
        return Data(magic) + Data([version]) + combined
    }

    /// The plaintext, or nil when the bytes are not this key's sealed data for
    /// this note and file (another key, another note, a damaged file, or not one
    /// of ours at all).
    static func open(_ data: Data, key: SymmetricKey, aad: String) -> Data? {
        let start = data.startIndex
        guard data.count > magic.count, Array(data[start ..< start + magic.count]) == magic,
              data[start + magic.count] == version else { return nil }
        let body = Data(data.dropFirst(magic.count + 1))
        guard let box = try? AES.GCM.SealedBox(combined: body),
              let plain = try? AES.GCM.open(box, using: key, authenticating: Data(aad.utf8)) else { return nil }
        return plain
    }
}

struct SyncError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// What one push, pull or sync did, in notes. `foreign` counts folders that are
/// not this key's (another Mac's key, or something else in the folder), which
/// are always left exactly as they are; `failed` counts notes that could not be
/// read or written, which never stops the rest.
struct SyncReport: Equatable {
    var pushed = 0
    var pulled = 0
    var unchanged = 0
    var foreign = 0
    var failed = 0
}

// MARK: - Sync

/// Moving sealed notes through one folder, for the paths `push()`, `pull()` and
/// `sync()` describe.
///
/// Only a note that is `.ready` is ever written or taken: one still recording or
/// writing is this Mac's own unfinished work, and a failed one has nothing worth
/// carrying. Only the note JSON files are synced (never the audio folder), and a
/// note id is looked up on disk through `NoteStore.isValidID` before anything is
/// written, so a folder name can never be a path.
///
/// Deletions are not carried in this version: a note deleted on one Mac stays in
/// the sync folder (and on the other Mac) until `forget(noteID:)` removes it,
/// which the app calls when the user deletes a note while sync is on.
struct EncryptedSync {
    let store: NoteStore
    /// The folder the user picked.
    let folder: URL
    let key: SymmetricKey
    var fm: FileManager

    /// The note files that are synced: the JSON a ready note is made of, in the
    /// order a note writes them. `audio/` is deliberately not here.
    static let files = ["note.json", "transcript.json", "summary.json", "document.json", "questions.json"]

    /// The manifest's own name, in each note's folder.
    static let manifestName = "manifest.tfs"

    init(store: NoteStore, folder: URL, key: SymmetricKey, fm: FileManager = .default) {
        self.store = store
        self.folder = folder
        self.key = key
        self.fm = fm
    }

    /// `<folder>/talkflow-sync/v1/`: the app's own corner of the folder the user
    /// picked, so another app's things are never mistaken for notes.
    var root: URL { folder.appendingPathComponent("talkflow-sync/v1", isDirectory: true) }

    // MARK: Names

    /// The note's folder name: SHA256(key || note id), first 32 hex characters.
    /// Nothing in the folder then says which note it is, and two keys' folders
    /// never collide.
    func folderName(for id: String) -> String {
        String(Self.hex(SHA256.hash(data: SyncKey.bytes(of: key) + Data(id.utf8))).prefix(32))
    }

    /// A note file's name: SHA256(key || note id || "/" || file name), first 32
    /// hex characters, plus `.tfs`. Keyed, so the file names are unreadable too.
    func fileName(for name: String, noteID: String) -> String {
        String(Self.hex(SHA256.hash(data: SyncKey.bytes(of: key) + Data(fileAAD(noteID: noteID, name: name).utf8))).prefix(32)) + ".tfs"
    }

    /// What a note file's ciphertext is bound to: the note id and the file's own
    /// name, so a file cannot be swapped between notes, or renamed, undetected.
    func fileAAD(noteID: String, name: String) -> String { noteID + "/" + name }

    /// What the manifest's ciphertext is bound to: its folder's name. The note id
    /// is inside the manifest and cannot be known before it is opened, so the
    /// folder (itself a hash of the key and that id) takes its place; `pull`
    /// checks the decrypted id hashes back to this name.
    func manifestAAD(folderName: String) -> String { Self.manifestName + "/" + folderName }

    // MARK: The manifest

    /// One note folder's index, before sealing. `updated` is seconds since 1970
    /// rather than an ISO date, so a note changed just after another is not read
    /// as unchanged.
    ///
    /// Not private: `--synctest` builds one the app would never write (with an id
    /// talkflow could not make) to check that `pull` refuses it.
    struct Manifest: Codable, Equatable {
        struct Entry: Codable, Equatable {
            var name: String
            /// SHA256 of the plaintext, hex, so a file is only written when it
            /// really changed and only read back when it is intact.
            var sha256: String
        }

        var schemaVersion: Int = 1
        var noteID: String
        var updated: Double
        var files: [Entry]
    }

    /// The sealed manifest, so the test can write one itself.
    func sealManifest(_ manifest: Manifest) throws -> Data {
        let json = try Self.encoder.encode(manifest)
        return try SyncBox.seal(json, key: key, aad: manifestAAD(folderName: folderName(for: manifest.noteID)))
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder = JSONDecoder()

    // MARK: Push

    /// Sends every ready note whose plaintext differs from what the sync folder
    /// holds: the changed files first, then the manifest, so a reader never sees
    /// a manifest that lists a file not yet written.
    func push() -> SyncReport {
        var report = SyncReport()
        for note in store.list() {
            guard note.state == .ready else { continue }
            do {
                if try push(note) { report.pushed += 1 } else { report.unchanged += 1 }
            } catch {
                report.failed += 1
            }
        }
        return report
    }

    /// True when anything was written.
    private func push(_ note: NoteMeta) throws -> Bool {
        guard NoteStore.isValidID(note.id) else { throw SyncError(message: "Not a note.") }
        let text = plaintext(of: note.id)
        guard text.contains(where: { $0.name == "note.json" }) else {
            throw SyncError(message: "A ready note has no note.json.")
        }
        let name = folderName(for: note.id)
        let dir = root.appendingPathComponent(name, isDirectory: true)
        let remote = readManifest(in: dir, folderName: name)
        var entries: [Manifest.Entry] = []
        var wrote = false
        for file in text {
            let sum = Self.hex(SHA256.hash(data: file.data))
            entries.append(Manifest.Entry(name: file.name, sha256: sum))
            if remote?.files.first(where: { $0.name == file.name })?.sha256 == sum { continue }
            let sealed = try SyncBox.seal(file.data, key: key, aad: fileAAD(noteID: note.id, name: file.name))
            try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try Self.writeAtomically(sealed, to: dir.appendingPathComponent(fileName(for: file.name, noteID: note.id)),
                                     fm: fm)
            wrote = true
        }
        let updated = text.map { $0.modified }.max() ?? Date()
        let manifest = Manifest(noteID: note.id, updated: updated.timeIntervalSince1970, files: entries)
        // A lost or damaged manifest is rewritten even when every file was
        // already there; a file that is no longer local is dropped from the new
        // manifest (its sealed copy stays on disk, out of the way, and `pull`
        // never reads a file the manifest does not list).
        if wrote || remote == nil || remote?.files != manifest.files || remote?.noteID != manifest.noteID {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Self.writeAtomically(try sealManifest(manifest), to: dir.appendingPathComponent(Self.manifestName), fm: fm)
            wrote = true
        }
        return wrote
    }

    private func plaintext(of id: String) -> [(name: String, data: Data, modified: Date)] {
        var out: [(String, Data, Date)] = []
        for name in Self.files {
            let url = store.folder(for: id).appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else { continue }
            let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? Date()
            out.append((name, data, modified))
        }
        return out
    }

    private func readManifest(in dir: URL, folderName name: String) -> Manifest? {
        guard let sealed = try? Data(contentsOf: dir.appendingPathComponent(Self.manifestName)),
              let opened = SyncBox.open(sealed, key: key, aad: manifestAAD(folderName: name)) else { return nil }
        return try? Self.decoder.decode(Manifest.self, from: opened)
    }

    // MARK: Pull

    /// Takes in every note folder this key can open: a note that is not here yet
    /// is created, and one whose remote copy is newer than `note.json` here is
    /// overwritten. A folder this key cannot open (another key's, or not a note
    /// folder at all) is counted as `foreign` and left exactly as it is; one bad
    /// note never stops the rest.
    func pull() -> SyncReport {
        var report = SyncReport()
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names.sorted() {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isDir),
                  isDir.boolValue else { continue }
            do {
                switch try pull(folderName: name) {
                case .pulled: report.pulled += 1
                case .unchanged: report.unchanged += 1
                case .foreign: report.foreign += 1
                }
            } catch {
                report.failed += 1
            }
        }
        return report
    }

    private enum Outcome { case pulled, unchanged, foreign }

    private func pull(folderName name: String) throws -> Outcome {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        // Never deleted, never trusted: only a manifest this key sealed for this
        // folder is read.
        guard let sealed = try? Data(contentsOf: dir.appendingPathComponent(Self.manifestName)),
              let opened = SyncBox.open(sealed, key: key, aad: manifestAAD(folderName: name)),
              let manifest = try? Self.decoder.decode(Manifest.self, from: opened) else { return .foreign }
        guard manifest.schemaVersion == 1 else {
            throw SyncError(message: "A note in the sync folder uses an unsupported format.")
        }
        guard NoteStore.isValidID(manifest.noteID) else {
            throw SyncError(message: "A note in the sync folder has an id talkflow would never make.")
        }
        guard folderName(for: manifest.noteID) == name else {
            throw SyncError(message: "A note in the sync folder sits in another note's folder.")
        }
        var remote: [String: Data] = [:]
        for entry in manifest.files {
            // Only the known note files, by exact name: never a path.
            guard Self.files.contains(entry.name) else {
                throw SyncError(message: "A note in the sync folder names a file talkflow does not sync.")
            }
            guard let sealedFile = try? Data(contentsOf: dir.appendingPathComponent(fileName(for: entry.name, noteID: manifest.noteID))),
                  let plain = SyncBox.open(sealedFile, key: key, aad: fileAAD(noteID: manifest.noteID, name: entry.name)),
                  Self.hex(SHA256.hash(data: plain)) == entry.sha256 else {
                throw SyncError(message: "A note in the sync folder is damaged.")
            }
            remote[entry.name] = plain
        }
        guard remote["note.json"] != nil else { throw SyncError(message: "A note in the sync folder has no note.json.") }

        let local = store.folder(for: manifest.noteID)
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: local.path, isDirectory: &isDir) && isDir.boolValue
        // This Mac's own unfinished note wins over any remote copy.
        if let meta = exists ? store.meta(manifest.noteID) : nil {
            guard meta.state == .ready else { return .unchanged }
            let modified = (try? fm.attributesOfItem(atPath: local.appendingPathComponent("note.json").path))?[.modificationDate] as? Date
            if let modified, manifest.updated <= modified.timeIntervalSince1970 { return .unchanged }
        }
        if !exists {
            try create(noteID: manifest.noteID, files: remote)
            return .pulled
        }
        var changes: [String: Data] = [:]
        for (name, data) in remote where (try? Data(contentsOf: local.appendingPathComponent(name))) != data {
            changes[name] = data
        }
        guard !changes.isEmpty else { return .unchanged }
        // note.json last: if a write fails part way, the note still looks older
        // than the remote copy, so the next pull finishes the job.
        for name in Self.files.reversed() {
            guard let data = changes[name] else { continue }
            try Self.writeAtomically(data, to: local.appendingPathComponent(name), fm: fm)
        }
        return .pulled
    }

    /// A note that is not on this Mac yet. Written into a temporary folder and
    /// renamed into place, so a failure never leaves half a note in the list.
    private func create(noteID: String, files: [String: Data]) throws {
        try fm.createDirectory(at: store.root, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let temp = store.root.appendingPathComponent(".pulled-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            for name in Self.files.reversed() {
                guard let data = files[name] else { continue }
                try Self.writeAtomically(data, to: temp.appendingPathComponent(name), fm: fm)
            }
            guard rename(temp.path, store.folder(for: noteID).path) == 0 else {
                throw SyncError(message: "A pulled note could not be put in place.")
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    // MARK: Sync, forget

    /// Pull first, so a note the other Mac changed is taken in before this one's
    /// copy of it is sent back out.
    func sync() -> SyncReport {
        var report = pull()
        let sent = push()
        report.pushed += sent.pushed
        report.unchanged += sent.unchanged
        report.failed += sent.failed
        return report
    }

    /// Removes a note from the sync folder, for when the user deletes it here
    /// while sync is on. Also what makes a deletion the other Mac's to make.
    func forget(noteID: String) {
        guard NoteStore.isValidID(noteID) else { return }
        try? fm.removeItem(at: root.appendingPathComponent(folderName(for: noteID), isDirectory: true))
    }

    // MARK: Bytes

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Written to a 0600 temporary file and renamed over, so a crash (or a cloud
    /// folder syncing halfway through) never leaves half a file.
    static func writeAtomically(_ data: Data, to url: URL, fm: FileManager) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw SyncError(message: "Could not write to the sync folder.")
        }
        guard rename(temp.path, url.path) == 0 else {
            try? fm.removeItem(at: temp)
            throw SyncError(message: "Could not write to the sync folder.")
        }
    }
}
