import Foundation

/// talkflow as a local MCP server: `talkflowd --mcp` speaks JSON-RPC 2.0 on stdin and stdout, one JSON object
/// per line, so Claude Desktop or Claude Code can read the user's meeting notes. Read-only and opt-in: it never
/// writes a note, never opens a socket, and answers `tools/list` with nothing while access is off in Settings.
/// The protocol work is `handle`, which takes plain values so --mcptest can check it without a pipe.
enum MCPServer {
    /// What this server speaks when the client asks for a version it does not know.
    static let protocolVersion = "2025-06-18"
    /// The versions a client may ask for and get back as asked.
    static let supportedVersions: Set<String> = ["2025-06-18", "2025-03-26", "2024-11-05"]

    static let serverName = "talkflow"

    /// Said instead of any tool's answer while access is off, so Claude can tell the user what to do.
    static let offMessage = "talkflow's MCP access is off. Turn it on in talkflow > Settings > Connections."

    /// The app's own version, or "dev" for a bare build with no bundle around it.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    // MARK: - Protocol

    /// The reply to one request, or nil for a notification (JSON-RPC has no `id` to answer).
    static func handle(_ request: [String: Any], store: NoteStore, enabled: Bool) -> [String: Any]? {
        guard let id = request["id"] else { return nil }
        guard let method = request["method"] as? String else {
            return errorReply(id, -32602, "That request has no method.")
        }
        switch method {
        case "initialize":
            return resultReply(id, initialize(request["params"] as? [String: Any] ?? [:]))
        case "notifications/initialized":
            return nil
        case "ping":
            return resultReply(id, [:])
        case "tools/list":
            return resultReply(id, ["tools": enabled ? tools : []])
        case "tools/call":
            return call(id: id, request: request, store: store, enabled: enabled)
        default:
            return errorReply(id, -32601, "talkflow has no method called \(method).")
        }
    }

    /// Any version the client asks for that this server knows is echoed back; anything else gets the current one.
    private static func initialize(_ params: [String: Any]) -> [String: Any] {
        let asked = params["protocolVersion"] as? String
        let version = (asked.flatMap { supportedVersions.contains($0) ? $0 : nil }) ?? protocolVersion
        let capabilities: [String: Any] = ["tools": [String: Any]()]
        return [
            "protocolVersion": version,
            "capabilities": capabilities,
            "serverInfo": ["name": serverName, "version": appVersion],
        ]
    }

    /// The three read-only tools, in the order Claude shows them.
    private static var tools: [[String: Any]] {
        let readOnly = ["readOnlyHint": true]
        let limitSchema: [String: Any] = [
            "type": "integer",
            "description": "How many notes to return. 20 unless given, at most 200.",
            "minimum": 1,
            "maximum": 200,
        ]
        return [
            [
                "name": "list_notes",
                "description": "List the user's meeting notes, newest first, with the id to pass to get_note. "
                    + "Read-only: the notes stay on this Mac.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["limit": limitSchema],
                ],
                "annotations": readOnly,
            ],
            [
                "name": "get_note",
                "description": "Read one meeting note: its title, when it started, the speakers, the summary and "
                    + "the full transcript. Read-only.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": [
                            "type": "string",
                            "description": "The note id from list_notes or search_notes.",
                        ],
                    ],
                    "required": ["id"],
                ],
                "annotations": readOnly,
            ],
            [
                "name": "search_notes",
                "description": "Find a word or phrase in the user's meeting notes: their titles, descriptions and "
                    + "transcripts, ignoring case and accents. Read-only.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": [
                            "type": "string",
                            "description": "The word or phrase to look for.",
                        ],
                        "limit": limitSchema,
                    ],
                    "required": ["query"],
                ],
                "annotations": readOnly,
            ],
        ]
    }

    private static func call(id: Any, request: [String: Any], store: NoteStore, enabled: Bool) -> [String: Any] {
        guard let params = request["params"] as? [String: Any],
              let name = params["name"] as? String else {
            return errorReply(id, -32602, "tools/call needs a tool name.")
        }
        if let raw = params["arguments"], !(raw is [String: Any]) {
            return errorReply(id, -32602, "tools/call arguments must be an object.")
        }
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        // While access is off no tool runs, and an unknown tool is not told apart from a known one.
        guard enabled else { return resultReply(id, toolText(offMessage, isError: true)) }
        switch name {
        case "list_notes":
            return listNotes(id: id, arguments: arguments, store: store)
        case "get_note":
            return getNote(id: id, arguments: arguments, store: store)
        case "search_notes":
            return searchNotes(id: id, arguments: arguments, store: store)
        default:
            return errorReply(id, -32602, "talkflow has no tool called \(name).")
        }
    }

    // MARK: - Tools

    private static func listNotes(id: Any, arguments: [String: Any], store: NoteStore) -> [String: Any] {
        guard let limit = intArgument(arguments, "limit", fallback: 20) else {
            return errorReply(id, -32602, "limit must be a whole number of 1 or more.")
        }
        let notes: [[String: Any]] = store.list().prefix(limit).map { meta in
            [
                "id": meta.id,
                "title": NotesLogic.displayTitle(meta),
                "started": iso(meta.started),
                "duration_minutes": Int((meta.duration / 60).rounded()),
                "subtitle": meta.subtitle ?? "",
                "state": stateText(meta.state),
                "has_summary": store.summary(meta.id) != nil,
            ]
        }
        return resultReply(id, toolText(notes.isEmpty ? "No notes yet." : json(notes)))
    }

    private static func getNote(id: Any, arguments: [String: Any], store: NoteStore) -> [String: Any] {
        guard let noteID = arguments["id"] as? String else {
            return errorReply(id, -32602, "get_note needs a note id.")
        }
        guard NoteStore.isValidID(noteID) else {
            return resultReply(id, toolText("That is not a talkflow note id.", isError: true))
        }
        guard let meta = store.meta(noteID) else {
            return resultReply(id, toolText("No note with that id. Use list_notes to find one.", isError: true))
        }

        var lines = ["# " + NotesLogic.displayTitle(meta), ""]
        lines.append("Started: " + iso(meta.started))
        if !meta.speakers.isEmpty {
            let names = meta.speakers.map { NotesLogic.displayName($0.key, in: meta.speakers) }
            lines.append("Speakers: " + names.joined(separator: ", "))
        }
        lines.append("")
        lines.append("## Summary")
        lines.append("")
        if let summary = store.summary(meta.id) {
            lines.append(summaryMarkdown(meta: meta, summary: summary))
        } else {
            lines.append("No summary yet.")
        }
        lines.append("")
        lines.append("## Transcript")
        lines.append("")
        if let transcript = store.transcript(meta.id), !transcript.turns.isEmpty {
            for turn in transcript.turns {
                let speaker = NotesLogic.displayName(turn.speaker, in: meta.speakers)
                lines.append("[" + NotesLogic.timestamp(turn.start) + "] " + speaker + ": " + turn.text)
            }
        } else {
            lines.append("No transcript yet.")
        }
        return resultReply(id, toolText(lines.joined(separator: "\n")))
    }

    /// The summary as the app's own Copy writes it (NotesDoc.markdown), minus its first block: get_note already
    /// has a heading, and its title, date and attendees would repeat it.
    private static func summaryMarkdown(meta: NoteMeta, summary: NoteSummary) -> String {
        let full = NotesDoc.markdown(meta: meta, summary: summary, calendar: .current)
        return full.components(separatedBy: "\n\n").dropFirst().joined(separator: "\n\n")
    }

    private static func searchNotes(id: Any, arguments: [String: Any], store: NoteStore) -> [String: Any] {
        let rawQuery = (arguments["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawQuery.isEmpty else {
            return errorReply(id, -32602, "search_notes needs a word to look for.")
        }
        let query = rawQuery
        guard let limit = intArgument(arguments, "limit", fallback: 20) else {
            return errorReply(id, -32602, "limit must be a whole number of 1 or more.")
        }

        var results: [[String: Any]] = []
        for meta in store.list() {
            var snippets: [[String: Any]] = []
            var found = matches(NotesLogic.displayTitle(meta), query) || matches(meta.subtitle ?? "", query)
            for turn in store.transcript(meta.id)?.turns ?? [] where matches(turn.text, query) {
                found = true
                guard snippets.count < 3 else { continue }
                snippets.append([
                    "time": NotesLogic.timestamp(turn.start),
                    "speaker": NotesLogic.displayName(turn.speaker, in: meta.speakers),
                    "text": snippet(turn.text),
                ])
            }
            guard found else { continue }
            results.append([
                "id": meta.id,
                "title": NotesLogic.displayTitle(meta),
                "started": iso(meta.started),
                "snippets": snippets,
            ])
            if results.count == limit { break }
        }
        return resultReply(id, toolText(results.isEmpty ? "No notes match that." : json(results)))
    }

    // MARK: - Values

    /// A word match that ignores case and accents, so "cafe" finds "Café".
    private static func matches(_ text: String, _ query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// One turn in a search result: whitespace runs become single spaces, and a long turn is cut at 240
    /// characters so three of them stay readable.
    private static func snippet(_ text: String) -> String {
        let one = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return one.count <= 240 ? one : String(one.prefix(240)) + "\u{2026}"
    }

    /// A plain limit, 1 to 200. Nil when it is the wrong type or below 1; 20 when it is absent.
    private static func intArgument(_ arguments: [String: Any], _ key: String, fallback: Int) -> Int? {
        guard let raw = arguments[key] else { return fallback }
        guard let n = raw as? Int, n >= 1 else { return nil }
        return min(n, 200)
    }

    /// The app's short state word for a note.
    private static func stateText(_ state: NoteState) -> String {
        switch state {
        case .ready: return "ready"
        case .recording: return "recording"
        case .writing: return "writing"
        case .failed: return "failed"
        }
    }

    /// ISO 8601 in UTC, so a client reads the start time the same on any Mac.
    private static func iso(_ date: Date) -> String {
        isoFormatter.string(from: date)
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    // MARK: - Replies

    private static func resultReply(_ id: Any, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func errorReply(_ id: Any, _ code: Int, _ message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    /// A tool's answer: one text block, and whether it is a failure the model should read.
    private static func toolText(_ text: String, isError: Bool = false) -> [String: Any] {
        let content: [[String: Any]] = [["type": "text", "text": text]]
        return ["content": content, "isError": isError]
    }

    private static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    // MARK: - Running

    /// Reads one request per line of stdin and writes each reply as one line of compact JSON. Ends at end of
    /// input with exit 0. Nothing but protocol messages goes to stdout: the daemon's log redirection is skipped
    /// for this mode in main.swift, so stdout is still the pipe the client reads.
    static func run() -> Never {
        let store = NoteStore(root: NoteStore.defaultRoot)
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard let data = trimmed.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let request = object as? [String: Any] else {
                write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error."]])
                continue
            }
            // Read fresh for every request, so turning access off in the app stops this server too: Claude keeps
            // one process for the whole session. synchronize() is what makes another process's write visible here.
            _ = Preferences.defaults.synchronize()
            let enabled = Preferences.mcpEnabled
            if let reply = handle(request, store: store, enabled: enabled) {
                write(reply)
            }
        }
        exit(0)
    }

    private static func write(_ reply: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: reply,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        FileHandle.standardOutput.write(Data(line.utf8))
    }
}
