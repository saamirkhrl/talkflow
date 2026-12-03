import AppKit
import Foundation

/// `talkflowd --connectionstest`: the pure parts of the opt-in connections, on plain values. Meeting links,
/// when a meeting is offered, Azure AI Foundry endpoints and where notes requests go, the recording bar's
/// place. Touches no settings, calendar or network. Results in $TMPDIR/talkflow-connectionstest.log.
enum ConnectionsSelfTest {
    private static var failures = 0
    private static let logURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("talkflow-connectionstest.log")

    static func run() -> Never {
        try? FileManager.default.removeItem(at: logURL)
        report("--- connectionstest ---")
        links()
        timing()
        azure()
        checkOpenRouter()
        widget()
        checkMeetingNotification()
        report(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    private static func links() {
        func find(_ notes: String?, url: String? = nil, location: String? = nil) -> MeetingLinks.Link? {
            MeetingLinks.find(url: url.flatMap(URL.init(string:)), location: location, notes: notes)
        }
        let meet = find("Join with Google Meet: https://meet.google.com/abc-defg-hij\nOr dial: +1 555")
        check(meet?.service == "Google Meet" && meet?.url.absoluteString == "https://meet.google.com/abc-defg-hij", "links: Google Meet in notes", "\(String(describing: meet))")
        let zoom = find(nil, location: "https://us02web.zoom.us/j/81234567890?pwd=AbC.1")
        check(zoom?.service == "Zoom" && zoom?.url.absoluteString == "https://us02web.zoom.us/j/81234567890?pwd=AbC.1", "links: Zoom in location keeps its password", "\(String(describing: zoom))")
        let teams = find("<https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d>")
        check(teams?.service == "Microsoft Teams" && teams?.url.absoluteString.hasSuffix("context=%7b%7d") == true, "links: Teams inside angle brackets", "\(String(describing: teams))")
        let sentence = find("Call is at https://meet.google.com/abc-defg-hij.")
        check(sentence?.url.absoluteString == "https://meet.google.com/abc-defg-hij", "links: a full stop after the link is dropped", "\(String(describing: sentence))")
        let first = find("Backup: https://zoom.us/j/111 primary https://meet.google.com/abc-defg-hij")
        check(first?.service == "Zoom", "links: the first link in the text wins", "\(String(describing: first))")
        let field = find("https://zoom.us/j/111", url: "https://meet.google.com/xyz-abcd-efg")
        check(field?.service == "Google Meet", "links: the event's own URL comes before its notes", "\(String(describing: field))")
        check(find("See https://docs.google.com/document/d/1 and the agenda") == nil, "links: a document link is not a call", "")
        check(find("http://meet.google.com/abc-defg-hij") == nil, "links: plain http is ignored", "")
        let amp = find("https://acme.webex.com/meet/j.php?MTID=1&amp;x=2")
        check(amp?.service == "Webex" && amp?.url.absoluteString.contains("&x=2") == true, "links: &amp; in HTML notes", "\(String(describing: amp))")
        check(find(nil) == nil && find("") == nil, "links: nothing in, nothing out", "")
    }

    private static func timing() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func meeting(_ id: String, startsIn: TimeInterval, minutes: Double = 30) -> UpcomingMeeting {
            UpcomingMeeting(id: id, title: id, start: now.addingTimeInterval(startsIn), end: now.addingTimeInterval(startsIn + minutes * 60), link: nil)
        }
        let all = [meeting("soon", startsIn: 50), meeting("later", startsIn: 300), meeting("started", startsIn: -200),
                   meeting("long ago", startsIn: -400), meeting("short and over", startsIn: -120, minutes: 1)]
        let due = CalendarLogic.due(all, now: now, offered: [])
        check(due.map(\.id) == ["started", "soon"], "timing: due within a minute, or started under five minutes ago, earliest first", "\(due.map(\.id))")
        check(CalendarLogic.due(all, now: now, offered: ["soon", "started"]).isEmpty, "timing: never offered twice", "")
        check(CalendarLogic.due([meeting("edge", startsIn: 60)], now: now, offered: []).count == 1, "timing: exactly a minute before counts", "")
        check(CalendarLogic.due([meeting("edge", startsIn: 61)], now: now, offered: []).isEmpty, "timing: 61 s before is too early", "")
        check(CalendarLogic.when(now.addingTimeInterval(55), now: now) == "Starts in 1 min", "timing: starts in 1 min", CalendarLogic.when(now.addingTimeInterval(55), now: now))
        check(CalendarLogic.when(now.addingTimeInterval(10), now: now) == "Starting now", "timing: starting now", "")
        check(CalendarLogic.when(now.addingTimeInterval(-185), now: now) == "Started 3 min ago", "timing: started 3 min ago", CalendarLogic.when(now.addingTimeInterval(-185), now: now))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let today = CalendarLogic.today([meeting("tomorrow", startsIn: 30 * 3600), meeting("later", startsIn: 300), meeting("now", startsIn: -60)], now: now, calendar: cal)
        check(today.map(\.id) == ["now", "later"], "timing: today's meetings not yet over, in order", "\(today.map(\.id))")
    }

    private static func azure() {
        let canonical = "https://my-res.services.ai.azure.com"
        for raw in ["https://my-res.services.ai.azure.com/", "https://my-res.cognitiveservices.azure.com/",
                    "https://MY-RES.openai.azure.com/openai/v1", "my-res",
                    "https://my-res.services.ai.azure.com/anthropic/v1/messages", " my-res.services.ai.azure.com \n"] {
            check(AzureFoundry.normalize(raw)?.absoluteString == canonical, "azure: \(raw.trimmingCharacters(in: .whitespacesAndNewlines)) -> canonical host",
                  AzureFoundry.normalize(raw)?.absoluteString ?? "nil")
        }
        check(AzureFoundry.normalize("http://my-res.services.ai.azure.com") == nil, "azure: plain http is refused, so a key never goes in the clear", "")
        check(AzureFoundry.normalize("") == nil && AzureFoundry.normalize("not a url at all") == nil, "azure: junk is refused", "")
        check(AzureFoundry.normalize("https://gateway.example.com/foundry")?.absoluteString == "https://gateway.example.com", "azure: a custom gateway keeps its host", "")
        check(AzureFoundry.config(endpoint: "my-res", family: "claude", deployment: "claude-opus-5-5", hasKey: false) == nil, "azure: no key, no config", "")
        check(AzureFoundry.config(endpoint: "my-res", family: "claude", deployment: "  ", hasKey: true) == nil, "azure: no deployment, no config", "")
        check(AzureFoundry.config(endpoint: "my-res", family: "gemini", deployment: "x", hasKey: true) == nil, "azure: unknown kind, no config", "")
        guard let claude = AzureFoundry.config(endpoint: "my-res", family: "claude", deployment: " claude-opus-5-5 ", hasKey: true),
              let openAI = AzureFoundry.config(endpoint: "my-res", family: "openai", deployment: "gpt-5.6-sol", hasKey: true) else {
            check(false, "azure: configs build", ""); return
        }
        check(claude.messagesURL.absoluteString == canonical + "/anthropic/v1/messages", "azure: Claude route", claude.messagesURL.absoluteString)
        check(openAI.responsesURL.absoluteString == canonical + "/openai/v1/responses", "azure: OpenAI route", openAI.responsesURL.absoluteString)
        // Measured on a real resource: the Claude route takes x-api-key (api-key answers 401), OpenAI takes api-key.
        check(claude.authHeaders("k")["x-api-key"] == "k" && claude.authHeaders("k")["api-key"] == nil, "azure: Claude sends x-api-key", "")
        check(openAI.authHeaders("k")["api-key"] == "k" && openAI.authHeaders("k")["Authorization"] == nil, "azure: OpenAI sends api-key", "")
        check(claude.deployment == "claude-opus-5-5" && claude.resourceName == "my-res", "azure: deployment trimmed, resource named", "")
        check(AzureFoundry.standIn(for: claude) == .claudeOpus && AzureFoundry.standIn(for: openAI) == .gptSol, "azure: stand-in models", "")

        let access = NotesAccess.azure(claude)
        check(access.provider == .anthropic && access.modelID == "claude-opus-5-5" && access.keyProvider == .azure, "azure: notes access uses the deployment and the Foundry key", "")
        check(access.destination == "Azure AI Foundry (my-res)" && access.confirmationKey == "azure:my-res.services.ai.azure.com", "azure: named honestly, confirmed on its own", access.destination)
        let req = NotesAI.askRequest(access, key: "secret", lines: ["[00:01] You: hello"], history: [], question: "What was said?")
        let body = (req.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        check(req.url == claude.messagesURL && req.value(forHTTPHeaderField: "x-api-key") == "secret", "azure: Ask goes to the resource with the key", req.url?.absoluteString ?? "nil")
        check(body["model"] as? String == "claude-opus-5-5", "azure: Ask sends the deployment as model", "\(body["model"] ?? "nil")")
        let oaReq = NotesAI.askRequest(NotesAccess.azure(openAI), key: "secret", lines: ["x"], history: [], question: "q")
        check(oaReq.url == openAI.responsesURL && oaReq.value(forHTTPHeaderField: "api-key") == "secret" && oaReq.value(forHTTPHeaderField: "Authorization") == nil,
              "azure: OpenAI Ask goes to the Responses route with api-key", oaReq.url?.absoluteString ?? "nil")
        let direct = NotesAccess.resolve(hasAnthropic: { true }, hasOpenAI: { false }, anthropicModel: nil, openAIModel: nil)!
        let directReq = NotesAI.askRequest(direct, key: "k", lines: ["x"], history: [], question: "q")
        check(directReq.url == NotesAI.anthropicURL && direct.azure == nil && direct.destination == "Anthropic" && direct.confirmationKey == "anthropic",
              "azure: a direct key still goes to Anthropic, unchanged", directReq.url?.absoluteString ?? "nil")
        check(AzureFoundry.testMessage(status: 200, deployment: "d") == nil, "azure: 200 tests fine", "")
        check(AzureFoundry.testMessage(status: 401, deployment: "d")?.contains("rejected") == true, "azure: 401 says the key", "")
        check(AzureFoundry.testMessage(status: 404, deployment: "d")?.contains("\"d\"") == true, "azure: 404 names the deployment", "")
    }

    private static func checkOpenRouter() {
        let model = OpenRouter.defaultModel
        check(OpenRouter.config(model: nil, hasKey: false) == nil, "openrouter: no key, no config", "")
        check(OpenRouter.config(model: "  ", hasKey: true)?.model == model, "openrouter: blank model means the default", OpenRouter.config(model: "  ", hasKey: true)?.model ?? "nil")
        check(OpenRouter.config(model: " openai/gpt-x ", hasKey: true)?.model == "openai/gpt-x", "openrouter: model is trimmed", "")
        check(OpenRouter.usableForClaude("anthropic/claude-haiku-5.5") && OpenRouter.usableForClaude("Anthropic/Claude-x")
              && !OpenRouter.usableForClaude("openai/gpt-x"), "openrouter: only anthropic/ models serve Claude features", "")
        check(OpenRouter.standIn(model: "anthropic/claude-haiku-5.5") == .claudeHaiku && OpenRouter.standIn(model: "anthropic/claude-opus-5.5") == .claudeOpus
              && OpenRouter.standIn(model: "openai/gpt-x") == .claudeSonnet, "openrouter: stand-in models", "")
        let access = NotesAccess.openRouter(OpenRouter.Config(model: "openai/gpt-x"))
        check(access.modelID == "openai/gpt-x" && access.keyProvider == .openRouter && access.provider == .anthropic,
              "openrouter: notes access uses the model and the OpenRouter key", "")
        check(access.destination == "OpenRouter (openai/gpt-x)", "openrouter: named honestly", access.destination)
        check(NotesAI.url(access) == OpenRouter.messagesURL, "openrouter: notes go to the Messages endpoint", NotesAI.url(access).absoluteString)
        check(NotesAI.headers(access, "k")["authorization"] == "Bearer k", "openrouter: bearer auth", "")
        check(OpenRouter.testMessage(status: 200, model: "m") == nil, "openrouter: 200 tests fine", "")
        check(OpenRouter.testMessage(status: 401, model: "m") == "OpenRouter rejected this key. Create one at openrouter.ai/keys.", "openrouter: 401", "")
        check(OpenRouter.testMessage(status: 402, model: "m") == "Your OpenRouter account is out of credits.", "openrouter: 402", "")
        check(OpenRouter.testMessage(status: 404, model: "m") == "OpenRouter has no model \"m\". Copy the id from openrouter.ai/models.", "openrouter: 404", "")
        check(OpenRouter.testMessage(status: 429, model: "m") == "OpenRouter says this model is busy. Try again in a minute.", "openrouter: 429", "")
        check(OpenRouter.testMessage(status: 500, model: "m") == "OpenRouter answered with error 500.", "openrouter: 500", "")
    }

    private static func widget() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let dockVisible = NSRect(x: 0, y: 80, width: 1512, height: 870)
        let p = MeetingWidgetController.defaultOrigin(size: NSSize(width: 280, height: 40), screen: screen, visible: dockVisible)
        check(p.x == 616 && p.y >= 122, "widget: centred, above the pill's place (y >= 122)", "\(p)")
        let tallDock = NSRect(x: 0, y: 140, width: 1512, height: 810)
        let q = MeetingWidgetController.defaultOrigin(size: NSSize(width: 280, height: 40), screen: screen, visible: tallDock)
        check(q.y >= 152, "widget: above a tall Dock", "\(q)")
        check(MeetingWidgetView.clock(65) == "1:05" && MeetingWidgetView.clock(3725) == "1:02:05" && MeetingWidgetView.clock(-3) == "0:00", "widget: clock", "")
    }

    private static func checkMeetingNotification() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let zoomURL = URL(string: "https://us02web.zoom.us/j/81234567890")!
        let link = MeetingLinks.Link(url: zoomURL, service: "Zoom")
        let withLink = UpcomingMeeting(id: "a@1", title: "Design review", start: now.addingTimeInterval(60), end: now.addingTimeInterval(1860), link: link)
        let c = MeetingNotifier.content(for: withLink, now: now)
        check(c.title == withLink.displayTitle && c.body == "Starts in 1 min \u{B7} Zoom" && c.category == "meeting.join" && c.userInfo["url"] == zoomURL.absoluteString,
              "notification: a call shows when and where, with Join", "\(c)")
        check(c.userInfo["id"] == "a@1" && c.userInfo["title"] == "Design review", "notification: carries the id and title", "\(c.userInfo)")
        let bare = UpcomingMeeting(id: "b@1", title: "Standup", start: now, end: now.addingTimeInterval(900), link: nil)
        let n = MeetingNotifier.content(for: bare, now: now)
        check(n.body == "Starting now" && n.category == "meeting.notes" && n.userInfo["url"] == nil, "notification: no link, notes only", "\(n)")
        let blank = UpcomingMeeting(id: "c@1", title: "  ", start: now, end: now.addingTimeInterval(900), link: nil)
        check(MeetingNotifier.content(for: blank, now: now).title == "Untitled meeting", "notification: blank title", "")
        check(!MeetingNotifier.available, "notification: unavailable outside an app bundle", "")
    }

    private static func check(_ ok: Bool, _ name: String, _ detail: String) {
        if !ok { failures += 1 }
        report("\(ok ? "ok  " : "FAIL") \(name)\(ok || detail.isEmpty ? "" : " -- \(detail)")")
    }

    private static func report(_ line: String) {
        print(line)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            try? handle.close()
        } else {
            try? (line + "\n").write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}
