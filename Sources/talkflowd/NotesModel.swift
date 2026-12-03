import AppKit
import Foundation

/// The Notes section's state: the list, the one meeting being recorded or written, and the meeting open on
/// screen. Owned by AppDelegate (not the window), so a recording keeps going when the window closes. Used from
/// the main thread.
final class NotesModel: ObservableObject {
    @Published var route: NotesRoute = .list
    /// Finished, failed and the session's own note; NOT leftovers.
    @Published private(set) var notes: [NoteMeta] = []
    @Published private(set) var leftovers: [NoteMeta] = []
    @Published private(set) var session: NotesSession?
    /// The name typed on the Recording screen; saved to the note on Return and at Stop.
    @Published var sessionTitle = ""
    /// The session note's recorded seconds, for "Saved 42 minutes of audio".
    @Published private(set) var sessionDuration: Double = 0
    /// A plain-words problem for the current screen; cleared when the screen changes.
    @Published var problem: String?
    @Published var detailTab: NoteTab = .transcript {
        didSet { if oldValue == .summary && detailTab != .summary { assistant.flushDocument() } }
    }
    /// The meeting title is being edited on the meeting page, and what has been typed.
    @Published var editingTitle = false
    @Published var titleDraft = ""
    @Published private(set) var detailMeta: NoteMeta?
    @Published private(set) var detailTranscript: Transcript?
    /// The speaker being renamed on the meeting screen, and what has been typed.
    @Published var renamingKey: String?
    @Published var renameDraft = ""
    /// Shown as "Copied" on the Copy button for two seconds.
    @Published private(set) var justCopied = false
    /// Select mode on the Notes list (delete several at once) and the notes ticked in it.
    @Published var selecting = false
    @Published var selected: Set<String> = []
    /// False before macOS 14.2 (and settable by the snapshots).
    var supportsRecording: Bool
    var unsupportedMessage: String

    let store: NoteStore
    let capture: MeetingCapture
    let pipeline: NotesPipeline
    /// Summary and Ask (off until an Anthropic or OpenAI key is saved).
    let assistant: NoteAssistant
    /// true when a meeting starts recording, false when it stops (the menu bar icon).
    var onRecordingChange: ((Bool) -> Void)?
    /// A note was deleted (EncryptedSync forgets it), or one is newly ready (sync sends it). Set by AppDelegate.
    var onNoteDeleted: ((String) -> Void)?
    var onNoteReady: ((String) -> Void)?
    /// Opens Settings at API keys (key banner, Summary and Ask tabs). Set by AppWindowModel.
    var openKeySettings: (() -> Void)?
    /// Asks before deleting; replaced in tests. Default: NSAlert (see below).
    var confirmDelete: () -> Bool = NotesModel.askBeforeDeleting
    /// The same for deleting several notes at once (the count); replaced in tests.
    var confirmDeleteMany: (Int) -> Bool = NotesModel.askBeforeDeletingMany
    /// Fixes the headers of WAV files left by a crash, so "Finish notes" can read all the audio. Set by live();
    /// a no-op in previews and tests.
    var repairAudio: (URL) -> Void = { _ in }

    /// The optional first-use downloads (larger speech model, speaker models) offered on the Notes list.
    let downloads: NoteDownloads

    private var timer: Timer?
    /// The last step written to note.json, so the disk is written once per step, not ten times a second.
    private var lastStep: WritingStep = .saving

    init(store: NoteStore, capture: MeetingCapture, pipeline: NotesPipeline, assistant: NoteAssistant? = nil,
         downloads: NoteDownloads = NoteDownloads(environment: .inert),
         os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) {
        self.store = store
        self.capture = capture
        self.pipeline = pipeline
        // Without one, no key is ever looked up: only `live()` builds the assistant that reads the Keychain.
        self.assistant = assistant ?? NoteAssistant(store: store, access: { nil })
        self.downloads = downloads
        supportsRecording = NotesLogic.supportsRecording(os)
        unsupportedMessage = NotesLogic.unsupportedMessage(os)
        // The list shows each note's action item count.
        self.assistant.onSummarySaved = { [weak self] _ in self?.refresh() }
    }

    static func live() -> NotesModel {
        let store = NoteStore(root: NoteStore.defaultRoot)
        let model = NotesModel(store: store, capture: MeetingRecorder(), pipeline: LocalNotesPipeline(),
                           assistant: NoteAssistant(store: store),
                           downloads: NoteDownloads(environment: .live()))
        model.repairAudio = { folder in
            let fixed = WavRepair.repairAll(in: folder)
            Self.log("repaired \(fixed) leftover audio file(s)")
        }
        return model
    }

    static let previewRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("talkflow-preview-notes", isDirectory: true)

    /// Never the user's folder, whatever TALKFLOW_DATA_DIR says: previews seed made-up meetings and wipe them.
    /// Summary and Ask run on canned replies only (nothing is ever sent), with the confirmation kept in memory;
    /// `aiOn` (the window preview) shows them as if a key were saved.
    static func preview(aiOn: Bool = false) -> NotesModel {
        try? FileManager.default.removeItem(at: previewRoot)
        let store = NoteStore(root: previewRoot)
        let ids = SampleNotes.seed(into: store)
        NotesAISamples.seed(into: store, launchID: ids["launch"])
        var confirmed: String? = "anthropic"
        let assistant = NoteAssistant(
            store: store,
            client: NotesAIClient(transport: CannedNotesTransport.preview(), keyFor: { _ in "preview" }),
            access: aiOn ? { NotesAccess.resolve(hasAnthropic: { true }, hasOpenAI: { false },
                                                 anthropicModel: nil, openAIModel: nil) } : { nil },
            confirmedProvider: { confirmed }, setConfirmedProvider: { confirmed = $0 })
        let model = NotesModel(store: store, capture: FakeCapture(), pipeline: FakePipeline(), assistant: assistant)
        model.refresh()
        return model
    }

    // MARK: - Derived

    var isRecording: Bool {
        if case .recording? = session?.phase { return true }
        return false
    }

    var keyInUse: Bool { assistant.currentAccess != nil }

    var startBlockedReason: String? {
        if !supportsRecording { return unsupportedMessage }
        switch session?.phase {
        case .writing?: return "Notes for the last meeting are still being written."
        case .recording?: return "A meeting is already recording."
        case nil: break
        }
        return capture.unavailableReason
    }

    var canStart: Bool { startBlockedReason == nil }

    // MARK: - List

    func refresh() {
        downloads.refresh()
        var all = store.list()
        // A finished note must not keep its audio: if talkflow stopped between saving a transcript and deleting the
        // audio, the next look at the list finishes the job.
        for m in all where m.state == .ready && store.hasAudio(m.id) { store.deleteAudio(m.id) }
        // A note kept as "audio not deleted" gets another try each time the list is looked at.
        var settled = false
        for var m in all {
            guard case .failed(let f) = m.state, f.retry == .deleteAudio, store.deleteAudio(m.id) else { continue }
            m.state = .ready
            try? store.save(m)
            settled = true
        }
        if settled { all = store.list() }
        let found = store.leftovers(active: session?.noteID)
        if found.count != leftovers.count && !found.isEmpty { Self.log("\(found.count) interrupted recording(s) found") }
        leftovers = found
        notes = all.filter { !$0.state.isUnfinished || $0.id == session?.noteID }
        selected = selected.filter { id in notes.contains { $0.id == id } }
        if notes.isEmpty { endSelecting() }
        if case .detail(let id) = route {
            loadDetail(id)
            if detailMeta == nil { route = .list }
        }
    }

    private func loadDetail(_ id: String) {
        detailMeta = store.meta(id)
        detailTranscript = store.transcript(id)
        assistant.load(id)
    }

    // MARK: - Recording

    /// `title` is the calendar event's, when notes start from the meeting popup; empty otherwise.
    func start(title: String = "") {
        guard canStart else { problem = startBlockedReason; return }
        sessionTitle = title
        let meta: NoteMeta
        do {
            meta = try store.create(title: title, started: Date())
        } catch {
            problem = "talkflow couldn't make a folder for this meeting."
            Self.log("couldn't create a note folder (\(type(of: error)))")
            return
        }
        do {
            try capture.start(into: store.audioFolder(for: meta.id))
        } catch {
            try? store.delete(meta.id)
            problem = error.localizedDescription
            Self.log("recording could not start (\(type(of: error)))")
            return
        }
        session = NotesSession(noteID: meta.id, phase: .recording(capture.levels()))
        sessionDuration = 0
        problem = nil
        route = .session
        startTimer()
        onRecordingChange?(true)
        Self.log("recording started")
        refresh()
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard var s = session, case .recording = s.phase else { stopTimer(); return }
        let l = capture.levels()
        s.phase = .recording(l)
        session = s
        if l.stoppedByItself {
            // The capture already closed its files (disk nearly full); finish the meeting the normal way and keep
            // the reason on screen.
            stop()
            problem = l.problem
            Self.log("recording stopped by itself")
        }
    }

    func stop() {
        guard case .recording? = session?.phase, let id = session?.noteID else { return }
        stopTimer()
        let duration = capture.stop()
        onRecordingChange?(false)
        saveSessionTitle()
        sessionDuration = duration
        if var meta = store.meta(id) {
            meta.duration = duration
            try? store.save(meta)
        }
        Self.log("recording stopped after \(Int(duration)) s")
        runPipeline(id)
    }

    private func runPipeline(_ id: String) {
        guard var meta = store.meta(id) else { return }
        sessionDuration = meta.duration
        session = NotesSession(noteID: id, phase: .writing(WritingProgress(step: .saving, fraction: 1, secondsLeft: nil)))
        meta.state = .writing(.saving)
        try? store.save(meta)
        lastStep = .saving
        pipeline.run(audioFolder: store.audioFolder(for: id),
                     progress: { [weak self] in self?.progressed(id, $0) },
                     completion: { [weak self] in self?.finished(id, $0) })
        refresh()
    }

    private func progressed(_ id: String, _ p: WritingProgress) {
        guard var s = session, s.noteID == id else { return }
        s.phase = .writing(p)
        session = s
        if p.step != lastStep {
            if var meta = store.meta(id) {
                meta.state = .writing(p.step)
                try? store.save(meta)
            }
            lastStep = p.step
        }
    }

    private func finished(_ id: String, _ outcome: PipelineOutcome) {
        guard session?.noteID == id else { return }
        switch outcome {
        case .finished(let pieces, let duration):
            session = NotesSession(noteID: id, phase: .writing(WritingProgress(step: .finishing, fraction: 0, secondsLeft: nil)))
            let transcript = NotesLogic.transcript(from: pieces)
            guard var meta = store.meta(id) else {   // deleted meanwhile
                session = nil
                refresh()
                return
            }
            do {
                try store.save(transcript, for: id)
            } catch {
                fail(id, NoteFailure(step: .finishing, message: "talkflow couldn't save the transcript.", retry: .notes))
                return
            }
            // The audio goes the moment the transcript is safely saved; then the note is marked ready.
            let gone = store.deleteAudio(id)
            meta.duration = max(meta.duration, duration)
            meta.speakers = NotesLogic.speakers(for: transcript.turns, keeping: meta.speakers)
            // If the audio could not be deleted, say so instead of calling the note ready: it is still on this Mac.
            meta.state = gone ? .ready : .failed(NoteFailure(
                step: .finishing,
                message: "The transcript is saved, but talkflow couldn't delete this meeting's audio. It is still on this Mac.",
                retry: .deleteAudio))
            try? store.save(meta)
            Self.log("notes written: \(transcript.turns.count) turns, \(meta.speakers.count) speakers, audio deleted: \(gone ? "yes" : "NO")")
            assistant.transcriptSaved(id)
            if gone { onNoteReady?(id) }
            let wasWatching = route == .session
            session = nil
            refresh()
            if wasWatching { open(id) }
        case .failed(let failure):
            fail(id, failure)
        }
    }

    private func fail(_ id: String, _ failure: NoteFailure) {
        var f = failure
        if f.retry == .notes && !store.hasAudio(id) { f.retry = .none }
        if var meta = store.meta(id) {
            meta.state = .failed(f)
            try? store.save(meta)
        }
        Self.log("writing notes failed at \(f.step.rawValue), retry \(f.retry.rawValue)")
        let wasWatching = route == .session
        session = nil
        refresh()
        if wasWatching { open(id) }
    }

    // MARK: - Navigation

    func open(_ id: String) {
        if session?.noteID == id { showSession(); return }
        route = .detail(id)
        renamingKey = nil
        renameDraft = ""
        problem = nil
        justCopied = false
        loadDetail(id)
        if detailMeta == nil { route = .list; return }
        let hasTranscript = !(detailTranscript?.turns.isEmpty ?? true)
        detailTab = NotesDoc.defaultTab(hasTranscript: hasTranscript, hasSummary: assistant.summary != nil,
                                        keyInUse: keyInUse)
        editingTitle = false
        titleDraft = ""
    }

    func backToList() {
        route = .list
        assistant.load(nil)
        problem = nil
        renamingKey = nil
        editingTitle = false
        titleDraft = ""
        refresh()
    }

    func showSession() {
        guard session != nil else { return }
        route = .session
        problem = nil
    }

    func saveSessionTitle() {
        guard let id = session?.noteID, var meta = store.meta(id) else { return }
        let trimmed = sessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        meta.title = trimmed
        meta.titleSource = trimmed.isEmpty ? .placeholder : .user
        try? store.save(meta)
    }

    // MARK: - Speakers

    func beginRename(_ key: String) {
        guard key != NotesLogic.youKey else { return }
        renamingKey = key
        renameDraft = detailMeta?.speakers.first { $0.key == key }?.name ?? ""
    }

    func commitRename() {
        guard let key = renamingKey, var meta = detailMeta else { return }
        meta.speakers = NotesLogic.renaming(key, to: renameDraft, in: meta.speakers)
        try? store.save(meta)
        detailMeta = meta
        renamingKey = nil
        renameDraft = ""
        refresh()
        // No log: names are private.
    }

    func cancelRename() {
        renamingKey = nil
        renameDraft = ""
    }

    /// "Clear" in the rename editor of an auto-named speaker: back to "Speaker N", never suggested again.
    func clearSuggestedName(_ key: String) {
        guard var meta = detailMeta else { return }
        meta.speakers = NotesDoc.clearingName(key, in: meta.speakers)
        try? store.save(meta)
        detailMeta = meta
        renamingKey = nil
        renameDraft = ""
        refresh()
        // No log: names are private.
    }

    // MARK: - Title

    /// The meeting page's title editor.
    func beginTitleEdit() {
        guard let meta = detailMeta else { return }
        titleDraft = NotesDoc.titleSource(meta) == .placeholder ? "" : meta.title
        editingTitle = true
    }

    func commitTitle() {
        guard editingTitle, var meta = detailMeta else { return }
        meta = NotesDoc.retitled(meta, to: titleDraft)
        try? store.save(meta)
        detailMeta = meta
        editingTitle = false
        titleDraft = ""
        refresh()
    }

    func cancelTitleEdit() {
        editingTitle = false
        titleDraft = ""
    }

    // MARK: - Copy and delete

    func copy(_ id: String) {
        guard let meta = store.meta(id) else { return }
        let transcript = store.transcript(id) ?? Transcript(turns: [])
        let text = NotesLogic.copyText(meta: meta, transcript: transcript, calendar: .current)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        justCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.justCopied = false }
        Self.log("copied a transcript (\(transcript.turns.count) turns)")
    }

    /// Copy on the Summary tab: the document as plain text (NoteDocument.plainText).
    func copyNotes(_ id: String) {
        guard let meta = store.meta(id), let doc = assistant.document(for: meta) else { return }
        let text = NoteDocument.plainText(doc.blocks)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        justCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.justCopied = false }
        Self.log("copied notes (\(doc.blocks.count) blocks)")
    }

    static func askBeforeDeleting() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete this note?"
        alert.informativeText = "The transcript and everything saved with it are removed from this Mac. This can't be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func askBeforeDeletingMany(_ n: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = n == 1 ? "Delete this note?" : "Delete \(n) notes?"
        alert.informativeText = n == 1
            ? "The transcript and everything saved with it are removed from this Mac. This can't be undone."
            : "Their transcripts and everything saved with them are removed from this Mac. This can't be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The note being recorded or written cannot be deleted.
    func canDelete(_ id: String) -> Bool { session?.noteID != id }

    func beginSelecting(with id: String? = nil) {
        selecting = true
        selected = id.map { canDelete($0) ? [$0] : [] } ?? []
    }

    func endSelecting() {
        selecting = false
        selected = []
    }

    func toggleSelected(_ id: String) {
        if !canDelete(id) { return }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    func askAndDeleteSelected() {
        let ids = notes.map(\.id).filter { selected.contains($0) && canDelete($0) }
        if ids.isEmpty { return }
        if confirmDeleteMany(ids.count) { deleteMany(ids) }
    }

    func deleteMany(_ ids: [String]) {
        var ok = 0
        var failed = 0
        for id in ids {
            do {
                try store.delete(id)
                assistant.forget(id)
                onNoteDeleted?(id)
                ok += 1
            } catch {
                failed += 1
            }
        }
        if case .detail(let open) = route, ids.contains(open) { route = .list }
        refresh()
        endSelecting()
        if failed > 0 {
            problem = failed == 1 ? "talkflow couldn't delete 1 note." : "talkflow couldn't delete \(failed) notes."
        }
        Self.log("notes deleted: \(ok), failed: \(failed)")
    }

    func askAndDelete(_ id: String) {
        if confirmDelete() { delete(id) }
    }

    func delete(_ id: String) {
        guard session?.noteID != id else { problem = "Stop the recording before deleting it."; return }
        do {
            try store.delete(id)
        } catch {
            problem = "talkflow couldn't delete this note."
            Self.log("delete failed (\(type(of: error)))")
            return
        }
        Self.log("note deleted")
        assistant.forget(id)
        onNoteDeleted?(id)
        if route == .detail(id) { route = .list }
        refresh()
    }

    // MARK: - Retry and leftovers

    func retry(_ id: String) {
        if session == nil, var meta = store.meta(id), case .failed(let f) = meta.state, f.retry == .deleteAudio {
            if store.deleteAudio(id) {
                meta.state = .ready
                try? store.save(meta)
                problem = nil
                Self.log("audio deleted on retry")
            } else {
                problem = "talkflow still couldn't delete the audio. Try again, or delete the note."
                Self.log("audio still not deleted")
            }
            refresh()
            return
        }
        guard session == nil, let meta = store.meta(id), case .failed(let f) = meta.state, f.retry == .notes,
              store.hasAudio(id) else { return }
        runPipeline(id)
        route = .session
        problem = nil
        Self.log("retrying notes")
    }

    func finishLeftover(_ id: String) {
        guard session == nil, var meta = store.meta(id), meta.state.isUnfinished else { return }
        if let t = store.transcript(id) {
            // It quit after saving the transcript: only the audio and the state are left to settle.
            store.deleteAudio(id)
            meta.speakers = NotesLogic.speakers(for: t.turns, keeping: meta.speakers)
            meta.state = .ready
            try? store.save(meta)
            assistant.transcriptSaved(id)
            refresh()
            open(id)
            return
        }
        if store.hasAudio(id) {
            repairAudio(store.audioFolder(for: id))
            runPipeline(id)
            route = .session
            return
        }
        meta.state = .failed(NoteFailure(step: .saving, message: "No audio was saved for this meeting.", retry: .none))
        try? store.save(meta)
        refresh()
        open(id)
    }

    // MARK: - Quit

    func appWillTerminate() {
        // The helper's prepare is a child process and must not outlive the app.
        downloads.cancel()
        if isRecording, let id = session?.noteID {
            stopTimer()
            let d = capture.stop()
            // The state stays .recording, so the next launch offers "Finish notes".
            if var meta = store.meta(id) {
                meta.duration = d
                try? store.save(meta)
            }
        } else if case .writing? = session?.phase {
            // The state stays .writing, so the next launch offers "Finish notes".
            pipeline.cancel()
        }
    }

    // MARK: - Snapshots

    /// Snapshots only: puts the model in a state no timer is needed for.
    func stage(route: NotesRoute, session: NotesSession? = nil, title: String = "", duration: Double = 0) {
        self.route = route
        self.session = session
        sessionTitle = title
        sessionDuration = duration
        if case .detail(let id) = route { loadDetail(id) }
    }

    private static func log(_ s: String) {
        print("talkflowd: notes: \(s)")
    }
}
