import Foundation

/// `talkflowd --mcptest`: the MCP server's replies, on plain requests and notes in a temporary folder. Never
/// touches the real notes or any UserDefaults; both on and off are passed in, the way the pipe does.
/// Results in $TMPDIR/talkflow-mcptest.log.
enum MCPSelfTest {
    private static var failures = 0

    static func run() -> Never {
        // Start clean, so a passing run can't be read out of a previous one's leftovers.
        try? FileManager.default.removeItem(at: logURL)
        report("--- mcptest ---")

        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("talkflow-mcptest-\(UUID().uuidString)")
        let store = NoteStore(root: root)
        let fm = FileManager.default

        var older = try? store.create(title: "", started: date("2026-11-23 09:00"))
        var newer = try? store.create(title: "Design review", started: date("2026-11-23 14:00"))
        do {
            if var m = older {
                m.duration = 2520
                m.speakers = [NoteSpeaker(key: "you", name: nil), NoteSpeaker(key: "s1", name: "Maya")]
                m.state = .ready
                m.actionItemCount = 1
                m.subtitle = "Budget and next week's plan"
                try store.save(m)
                older = m
            }
            if let id = older?.id {
                try store.save(Transcript(turns: [
                    TranscriptTurn(speaker: "you", start: 4, end: 6, text: "Hello there."),
                    TranscriptTurn(speaker: "s1", start: 19, end: 22, text: "The budget is tight."),
                    TranscriptTurn(speaker: "s1", start: 24, end: 27, text: "Café next week?"),
                ]), for: id)
                let summary = NoteSummary(
                    summary: "We agreed on the budget.", summaryTimes: [19],
                    actionItems: [NoteSummary.ActionItem(owner: "s1", task: "Send the budget", time: 19, done: false)],
                    decisions: [NoteSummary.Point(text: "Ship on Friday", time: 19)],
                    openQuestions: [NoteSummary.Point(text: "When is the offsite?", time: 24)],
                    provider: "Anthropic", model: "test", written: date("2026-11-23 09:30"), parts: 1)
                try store.save(summary, for: id)
            }
            if var m = newer {
                m.duration = 600
                m.speakers = [NoteSpeaker(key: "you", name: nil), NoteSpeaker(key: "s1", name: nil)]
                m.state = .ready
                try store.save(m)
                newer = m
            }
            if let id = newer?.id {
                try store.save(Transcript(turns: [
                    TranscriptTurn(speaker: "you", start: 8, end: 10, text: "We discussed the icon."),
                    TranscriptTurn(speaker: "s1", start: 12, end: 14, text: "Two options, one is calmer."),
                ]), for: id)
            }
        } catch {
            // Only the error type: nothing from a note ever goes in a log.
            check(false, "M0 the temporary notes were built", "\(type(of: error))")
        }

        // MARK: Handshake

        let initReply = MCPServer.handle(
            request("initialize", params: ["protocolVersion": "2025-06-18",
                                           "capabilities": [String: Any](),
                                           "clientInfo": ["name": "t", "version": "1"]]),
            store: store, enabled: true)
        let initInfo = result(initReply)?["serverInfo"] as? [String: Any]
        check(initReply?["jsonrpc"] as? String == "2.0" && initReply?["id"] as? Int == 1
              && result(initReply)?["protocolVersion"] as? String == "2025-06-18"
              && initInfo?["name"] as? String == "talkflow"
              && (initInfo?["version"] as? String)?.isEmpty == false
              && (result(initReply)?["capabilities"] as? [String: Any])?["tools"] != nil,
              "M1 initialize reply shape")

        let asked = ["2025-03-26", "2024-11-05", "1999-01-01"]
        let negotiated = asked.map { v in
            result(MCPServer.handle(request("initialize", params: ["protocolVersion": v]), store: store,
                                    enabled: true))?["protocolVersion"] as? String
        }
        let noVersion = result(MCPServer.handle(request("initialize"), store: store, enabled: true))
        check(negotiated == ["2025-03-26", "2024-11-05", "2025-06-18"]
              && noVersion?["protocolVersion"] as? String == MCPServer.protocolVersion,
              "M2 a known version is echoed, anything else gets the current one", "\(negotiated)")

        let ping = result(MCPServer.handle(request("ping"), store: store, enabled: true))
        check(ping != nil && ping?.isEmpty == true, "M3 ping answers an empty result")

        let silence = MCPServer.handle(request("notifications/initialized", id: nil), store: store, enabled: true)
        check(silence == nil, "M4 a notification gets no reply")

        // MARK: Tools

        let listed = result(MCPServer.handle(request("tools/list"), store: store, enabled: true))?["tools"] as? [[String: Any]]
        let names = (listed ?? []).compactMap { $0["name"] as? String }
        let allReadOnly = (listed ?? []).allSatisfy {
            ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true
        }
        check(listed?.count == 3 && names == ["list_notes", "get_note", "search_notes"] && allReadOnly,
              "M5 tools/list has the three read-only tools", "\(names)")

        let offList = result(MCPServer.handle(request("tools/list"), store: store, enabled: false))?["tools"] as? [[String: Any]]
        check(offList?.isEmpty == true, "M6 with access off tools/list is empty", "\(offList?.count ?? -1)")

        let offInit = result(MCPServer.handle(request("initialize", params: ["protocolVersion": "2025-06-18"]),
                                              store: store, enabled: false))
        check(offInit?["protocolVersion"] as? String == "2025-06-18", "M7 with access off initialize still works")

        let offCall = call("list_notes", store: store, enabled: false)
        check(isError(offCall) && text(offCall) == MCPServer.offMessage,
              "M8 with access off tools/call says where to turn it on", text(offCall) ?? "nil")

        // MARK: list_notes

        let all = notes(call("list_notes", store: store))
        let first = all.first ?? [:]
        let second = all.count > 1 ? all[1] : [:]
        let started = first["started"] as? String ?? ""
        check(all.count == 2 && first["id"] as? String == newer?.id && second["id"] as? String == older?.id,
              "M9 list_notes is newest first", "\(all.compactMap { $0["id"] as? String })")
        check(first["title"] as? String == "Design review" && first["has_summary"] as? Bool == false
              && first["state"] as? String == "ready" && first["duration_minutes"] as? Int == 10
              && first["subtitle"] as? String == "" && started.hasSuffix("Z") && started.contains("T"),
              "M10 list_notes fields", "\(first)")
        check(second["title"] as? String == "Untitled meeting" && second["has_summary"] as? Bool == true
              && second["duration_minutes"] as? Int == 42
              && second["subtitle"] as? String == "Budget and next week's plan",
              "M11 an empty title reads Untitled meeting, and a summary is flagged", "\(second)")

        let one = notes(call("list_notes", ["limit": 1], store: store))
        check(one.count == 1 && one.first?["id"] as? String == newer?.id, "M12 list_notes honours limit", "\(one.count)")

        // MARK: get_note

        let full = text(call("get_note", ["id": older?.id ?? ""], store: store)) ?? ""
        check(full.contains("# Untitled meeting") && full.contains("Started: ")
              && full.contains("Speakers: You, Maya"),
              "M13 get_note header", full.prefix(120).description)
        check(full.contains("[0:04] You: Hello there.") && full.contains("[0:19] Maya: The budget is tight.")
              && full.contains("[0:24] Maya: Café next week?"),
              "M14 get_note transcript lines with timestamps and names")
        check(full.contains("We agreed on the budget.") && full.contains("Ship on Friday")
              && full.contains("Send the budget") && full.contains("When is the offsite?"),
              "M15 get_note summary, decisions and action items")

        let noSummary = text(call("get_note", ["id": newer?.id ?? ""], store: store)) ?? ""
        check(noSummary.contains("No summary yet.") && noSummary.contains("[0:08] You: We discussed the icon."),
              "M16 get_note without a summary says so")

        let missing = call("get_note", ["id": "20261123-090000-ffff"], store: store)
        check(isError(missing) && !(text(missing) ?? "").isEmpty, "M17 an unknown note id is an error",
              text(missing) ?? "nil")

        let bad = call("get_note", ["id": "../x"], store: store)
        check(isError(bad), "M18 an id that is not a note is an error, not a crash", text(bad) ?? "nil")

        // MARK: search_notes

        let search = notes(call("search_notes", ["query": "TIGHT"], store: store))
        let snippetTurn = ((search.first?["snippets"] as? [[String: Any]]) ?? []).first
        check(search.count == 1 && search.first?["id"] as? String == older?.id
              && search.first?["title"] as? String == "Untitled meeting"
              && snippetTurn?["time"] as? String == "0:19" && snippetTurn?["speaker"] as? String == "Maya",
              "M19 search finds a transcript turn, ignoring case", "\(search)")

        let accented = notes(call("search_notes", ["query": "cafe"], store: store))
        let accentedText = (((accented.first?["snippets"] as? [[String: Any]]) ?? []).first)?["text"] as? String ?? ""
        check(accented.count == 1 && accentedText.contains("Café"),
              "M20 search ignores accents", accentedText)

        let byTitle = notes(call("search_notes", ["query": "design", "limit": 1], store: store))
        check(byTitle.count == 1 && byTitle.first?["id"] as? String == newer?.id,
              "M21 search finds a title", "\(byTitle.compactMap { $0["title"] as? String })")

        let none = text(call("search_notes", ["query": "haddock"], store: store)) ?? ""
        check(none == "No notes match that.", "M22 search with no match says so", none)

        // MARK: Protocol errors

        let unknownMethod = MCPServer.handle(request("tools/write"), store: store, enabled: true)
        check(errorCode(unknownMethod) == -32601, "M23 an unknown method is -32601", "\(errorCode(unknownMethod) ?? 0)")

        let noName = MCPServer.handle(request("tools/call", params: ["arguments": [:]]), store: store, enabled: true)
        check(errorCode(noName) == -32602, "M24 tools/call without a name is -32602", "\(errorCode(noName) ?? 0)")

        let noID = MCPServer.handle(request("tools/call", params: ["name": "get_note"]), store: store, enabled: true)
        check(errorCode(noID) == -32602, "M25 get_note without an id is -32602", "\(errorCode(noID) ?? 0)")

        let zeroLimit = MCPServer.handle(request("tools/call", params: ["name": "list_notes", "arguments": ["limit": 0]]),
                                         store: store, enabled: true)
        check(errorCode(zeroLimit) == -32602, "M26 a limit of 0 is -32602", "\(errorCode(zeroLimit) ?? 0)")

        let unknownTool = MCPServer.handle(request("tools/call", params: ["name": "delete_note", "arguments": [String: Any]()]),
                                           store: store, enabled: true)
        check(errorCode(unknownTool) == -32602, "M27 an unknown tool is -32602, and there is no tool that writes",
              "\(errorCode(unknownTool) ?? 0)")

        // MARK: Claude setup (pure parts only; no real config or CLI is touched)

        claudeSetupChecks()

        // MARK: Cleanup

        try? fm.removeItem(at: root)
        check(!fm.fileExists(atPath: root.path), "M28 cleanup leaves no folder behind")

        report(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Claude setup

    private static func claudeSetupChecks() {
        func merged(_ existing: String?, _ command: String = "/A/t") -> NSDictionary? {
            guard let data = try? ClaudeSetup.mergedDesktopConfig(existing: existing.map { Data($0.utf8) }, command: command),
                  let object = try? JSONSerialization.jsonObject(with: data) as? NSDictionary else { return nil }
            return object
        }
        func throwsUnreadable(_ existing: String) -> Bool {
            do { _ = try ClaudeSetup.mergedDesktopConfig(existing: Data(existing.utf8), command: "/A/t"); return false }
            catch { return true }
        }
        let talkflow: NSDictionary = ["command": "/A/t", "args": ["--mcp"]]
        check(merged(nil) == ["mcpServers": ["talkflow": talkflow]] as NSDictionary, "C1 no file -> only talkflow")
        check(merged("  \n") == ["mcpServers": ["talkflow": talkflow]] as NSDictionary, "C1b a blank file counts as no file")
        let keep = merged("{\"mcpServers\":{\"other\":{\"command\":\"x\"}},\"theme\":\"dark\"}")
        check(keep == ["mcpServers": ["other": ["command": "x"], "talkflow": talkflow], "theme": "dark"] as NSDictionary,
              "C2 other servers and settings are kept", "\(String(describing: keep))")
        let replaced = merged("{\"mcpServers\":{\"talkflow\":{\"command\":\"/old\",\"args\":[\"--mcp\"]}}}")
        check(replaced == ["mcpServers": ["talkflow": talkflow]] as NSDictionary, "C3 an old talkflow entry is replaced",
              "\(String(describing: replaced))")
        check(throwsUnreadable("not json"), "C4 not JSON throws")
        check(throwsUnreadable("[1,2]"), "C5 a top-level array throws")
        check(throwsUnreadable("{\"mcpServers\":5}"), "C6 mcpServers that is not an object throws")
        let out = try? ClaudeSetup.mergedDesktopConfig(existing: nil, command: "/A/t")
        check(out.flatMap { String(data: $0, encoding: .utf8) }?.contains("\\/") == false, "C7 slashes are not escaped")
        check(ClaudeSetup.desktopHasTalkflow(out, command: "/A/t"), "C8 has talkflow with the same command")
        check(!ClaudeSetup.desktopHasTalkflow(out, command: "/B/t"), "C9 a different command is not set up")
        check(!ClaudeSetup.desktopHasTalkflow(nil, command: "/A/t"), "C10 no file is not set up")
        check(ClaudeSetup.claudeCodeArguments(command: "/A/t") == ["mcp", "add", "--scope", "user", "talkflow", "--", "/A/t", "--mcp"],
              "C11 Claude Code arguments")
    }

    // MARK: - Helpers

    private static func date(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s) ?? Date(timeIntervalSince1970: 0)
    }

    private static func request(_ method: String, id: Int? = 1, params: [String: Any]? = nil) -> [String: Any] {
        var r: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let id { r["id"] = id }
        if let params { r["params"] = params }
        return r
    }

    private static func call(_ tool: String, _ arguments: [String: Any] = [:], store: NoteStore,
                             enabled: Bool = true) -> [String: Any]? {
        MCPServer.handle(request("tools/call", params: ["name": tool, "arguments": arguments]),
                         store: store, enabled: enabled)
    }

    private static func result(_ reply: [String: Any]?) -> [String: Any]? {
        reply?["result"] as? [String: Any]
    }

    private static func errorCode(_ reply: [String: Any]?) -> Int? {
        (reply?["error"] as? [String: Any])?["code"] as? Int
    }

    private static func isError(_ reply: [String: Any]?) -> Bool {
        result(reply)?["isError"] as? Bool ?? false
    }

    private static func text(_ reply: [String: Any]?) -> String? {
        guard let content = result(reply)?["content"] as? [[String: Any]] else { return nil }
        return content.first?["text"] as? String
    }

    /// The JSON a list or search tool answered with, as objects.
    private static func notes(_ reply: [String: Any]?) -> [[String: Any]] {
        guard let text = text(reply), let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        return object as? [[String: Any]] ?? []
    }

    private static func check(_ condition: Bool, _ label: String, _ detail: String = "") {
        report((condition ? "ok   " : "FAIL ") + label + (condition || detail.isEmpty ? "" : " -> " + detail))
        if !condition { failures += 1 }
    }

    private static let logURL = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("talkflow-mcptest.log")

    /// stdout goes to the app log; also written next to the other self-test
    /// results so the caller can read it directly.
    private static func report(_ line: String) {
        print("talkflowd: [mcptest] \(line)")
        let url = logURL
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
