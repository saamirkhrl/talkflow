import AppKit
import SwiftUI

// Settings > Connections and the Azure AI Foundry card on Settings > API keys. Everything here that reaches
// outside talkflow is off until the user turns it on, and each switch says what turning it on sends where.

/// One Settings row in the page's own layout: title and lines on the left, the control on the right.
struct SettingsRow<Lines: View, Control: View>: View {
    let title: String
    @ViewBuilder var lines: () -> Lines
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(AppFont.bodyMedium).foregroundColor(Palette.ink)
                lines()
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, AppMetrics.rowH)
        .padding(.vertical, AppMetrics.rowV)
    }
}

struct SettingsNote: View {
    let text: String
    var warn = false
    init(_ text: String, warn: Bool = false) { self.text = text; self.warn = warn }
    var body: some View {
        Text(text).font(AppFont.caption).foregroundColor(warn ? Palette.warn : Palette.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// A command or snippet to paste somewhere else, with Copy beside it.
struct CopyableCode: View {
    let label: String
    let code: String
    /// A class under @StateObject rather than @State, which is a macro in this SDK (see PointerCursor).
    private final class Copied: ObservableObject { @Published var on = false }
    @StateObject private var copied = Copied()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(AppFont.small).foregroundColor(Palette.muted)
            HStack(alignment: .top, spacing: 8) {
                Text(code)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Palette.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.field))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge, lineWidth: 1))
                Button(copied.on ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied.on = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [copied] in copied.on = false }
                }
                .buttonStyle(AppSecondaryButtonStyle())
                .accessibilityLabel("Copy \(label)")
            }
        }
    }
}

// MARK: - Connections

final class ConnectionsModel: ObservableObject {
    @Published var calendarEnabled = Preferences.calendarEnabled {
        didSet {
            guard Preferences.calendarEnabled != calendarEnabled else { return }
            Preferences.calendarEnabled = calendarEnabled
            CalendarWatcher.shared.apply()
        }
    }
    @Published var meetingWidget = Preferences.meetingWidget {
        didSet {
            Preferences.meetingWidget = meetingWidget
            NotificationCenter.default.post(name: .meetingWidgetChanged, object: nil)
        }
    }
    @Published var mcpEnabled = Preferences.mcpEnabled {
        didSet { Preferences.mcpEnabled = mcpEnabled; Preferences.defaults.synchronize() }
    }
    @Published var recoveryDraft = ""
    @Published var syncError: String?
    @Published var showRecovery = false
    @Published var joining = false
    /// Claude Desktop's settings file already has talkflow with this app's command.
    @Published var desktopAdded = false
    @Published var addingCode = false
    @Published var claudeStatus: (ok: Bool, text: String)?

    /// The binary Claude starts: this app's own, wherever it is installed.
    var mcpCommand: String { Bundle.main.executablePath ?? "/Applications/talkflow.app/Contents/MacOS/talkflowd" }

    var claudeCodeCommand: String { "claude mcp add talkflow -- \"\(mcpCommand)\" --mcp" }

    var claudeDesktopConfig: String {
        """
        "talkflow": {
          "command": "\(mcpCommand)",
          "args": ["--mcp"]
        }
        """
    }

    func refreshDesktop() { desktopAdded = ClaudeSetup.desktopIsSetUp(command: mcpCommand) }

    func addToDesktop() {
        let result = ClaudeSetup.addToDesktop(command: mcpCommand)
        claudeStatus = (result.ok, result.message)
        refreshDesktop()
    }

    func addToCode() {
        addingCode = true
        claudeStatus = nil
        ClaudeSetup.addToClaudeCode(command: mcpCommand) { [weak self] ok, message in
            self?.addingCode = false
            self?.claudeStatus = (ok, message)
        }
    }

    func turnOnSync() {
        syncError = nil
        guard let folder = SyncService.chooseFolder() else { return }
        syncError = SyncService.shared.enable(folder: folder, recoveryCode: joining ? recoveryDraft : nil)
        if syncError == nil { recoveryDraft = ""; joining = false }
    }
}

struct ConnectionsSettings: View {
    @ObservedObject var model: ConnectionsModel
    @ObservedObject var calendar = CalendarWatcher.shared
    @ObservedObject var sync = SyncService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            AppCard {
                calendarRow
                RowDivider()
                SettingsRow(title: "Recording bar", lines: {
                    SettingsNote("Shows a small bar with the time and Stop at the bottom of the screen while a meeting records. Drag it anywhere.")
                }, control: {
                    Toggle("Recording bar", isOn: $model.meetingWidget).toggleStyle(AppToggleStyle())
                })
            }
            AppCard { mcpSection }
            AppCard { syncSection }
        }
    }

    // MARK: Calendar

    private var calendarRow: some View {
        SettingsRow(title: "Meeting reminders", lines: {
            SettingsNote("A minute before a meeting in your calendar, offers to join the call and take notes. Reads the calendars in the Calendar app, including Google ones, on this Mac only. talkflow also sends a notification a minute before, so it shows in Notification Center and follows Focus. macOS asks once.")
            if model.calendarEnabled {
                switch calendar.access {
                case .granted:
                    SettingsNote(calendar.today.isEmpty ? "No more meetings today." : "\(calendar.today.count) more meeting\(calendar.today.count == 1 ? "" : "s") today.")
                case .denied:
                    Button("Calendar access is off. Open Privacy settings") { CalendarWatcher.openPrivacySettings() }
                        .buttonStyle(AppLinkButtonStyle())
                case .notAsked:
                    SettingsNote("Waiting for calendar access.")
                }
                Button("No Google calendar? Add your account in Calendar") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
                }
                .buttonStyle(AppLinkButtonStyle())
                .help("In Calendar, choose Calendar > Add Account > Google. talkflow sees it right after.")
            }
        }, control: {
            Toggle("Meeting reminders", isOn: $model.calendarEnabled).toggleStyle(AppToggleStyle())
        })
    }

    // MARK: MCP

    private var mcpSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: "Let Claude read your notes (MCP)", lines: {
                SettingsNote("Claude and other MCP apps can list, search and read your meeting notes. Read-only, and served by talkflow on this Mac: no account, no server. The app you connect decides what it does with what it reads.")
            }, control: {
                Toggle("Let Claude read your notes", isOn: $model.mcpEnabled).toggleStyle(AppToggleStyle())
            })
            if model.mcpEnabled {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Button(model.desktopAdded ? "Added to Claude Desktop" : "Add to Claude Desktop") { model.addToDesktop() }
                            .buttonStyle(AppPrimaryButtonStyle())
                            .disabled(model.desktopAdded)
                        Button(model.addingCode ? "Adding..." : "Add to Claude Code") { model.addToCode() }
                            .buttonStyle(AppSecondaryButtonStyle())
                            .disabled(model.addingCode)
                    }
                    if let status = model.claudeStatus { SettingsNote(status.text, warn: !status.ok) }
                    DisclosureGroup("Set up by hand") {
                        VStack(alignment: .leading, spacing: 12) {
                            CopyableCode(label: "Claude Code: run this once in Terminal", code: model.claudeCodeCommand)
                            CopyableCode(label: "Claude Desktop: add this under \"mcpServers\" in claude_desktop_config.json", code: model.claudeDesktopConfig)
                        }
                        .padding(.top, 8)
                    }
                    .font(AppFont.caption)
                    SettingsNote("Then ask Claude things like \"What did we decide in yesterday's standup?\"")
                }
                .padding(.horizontal, AppMetrics.rowH)
                .padding(.bottom, AppMetrics.rowV)
                .onAppear { model.refreshDesktop() }
            }
        }
    }

    // MARK: Sync

    private var syncSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: "Encrypted sync", lines: {
                SettingsNote("Keeps your notes in step across your Macs through a folder you choose, such as one in iCloud Drive. Notes are locked on this Mac with a key only your Macs hold, so the cloud only ever sees scrambled files. Audio is never synced.")
            }, control: {
                if sync.enabled {
                    Button("Turn off") { SyncService.shared.disable() }.buttonStyle(AppSecondaryButtonStyle())
                } else {
                    Button("Choose folder...") { model.turnOnSync() }
                        .buttonStyle(AppSecondaryButtonStyle())
                        .disabled(model.joining && model.recoveryDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            })
            VStack(alignment: .leading, spacing: 10) {
                if sync.enabled {
                    syncStatus
                } else {
                    Toggle("I already sync from another Mac", isOn: $model.joining)
                        .toggleStyle(.checkbox)
                        .font(AppFont.caption)
                    if model.joining {
                        TextField("Recovery code from your other Mac", text: $model.recoveryDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 10)
                            .frame(height: AppMetrics.controlHeight)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.field))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.ink.opacity(0.28), lineWidth: 1))
                            .accessibilityLabel("Recovery code")
                    }
                }
                if let error = model.syncError { SettingsNote(error, warn: true) }
            }
            .padding(.horizontal, AppMetrics.rowH)
            .padding(.bottom, AppMetrics.rowV)
        }
    }

    @ViewBuilder
    private var syncStatus: some View {
        HStack(spacing: 8) {
            SettingsNote(statusLine)
            Spacer(minLength: 8)
            Button(sync.running ? "Syncing..." : "Sync now") { SyncService.shared.syncNow() }
                .buttonStyle(AppSecondaryButtonStyle())
                .disabled(sync.running)
        }
        if let problem = sync.problem { SettingsNote(problem, warn: true) }
        if model.showRecovery, let code = SyncService.shared.recoveryCode {
            CopyableCode(label: "Recovery code. Enter it on your other Mac. Anyone with it and the folder can read your notes, so keep it private.", code: code)
            Button("Hide recovery code") { model.showRecovery = false }.buttonStyle(AppLinkButtonStyle())
        } else {
            Button("Show recovery code") { model.showRecovery = true }.buttonStyle(AppLinkButtonStyle())
        }
    }

    private var statusLine: String {
        let place = sync.folder?.lastPathComponent ?? "your folder"
        guard let last = sync.lastSync, let report = sync.lastReport else { return "Syncing with \(place)." }
        let time = last.formatted(date: .omitted, time: .shortened)
        var parts = ["Synced with \(place) at \(time)"]
        if report.pulled > 0 { parts.append("\(report.pulled) received") }
        if report.pushed > 0 { parts.append("\(report.pushed) sent") }
        return parts.joined(separator: ", ") + "."
    }
}

// MARK: - Azure AI Foundry

final class AzureFoundryModel: ObservableObject {
    @Published var endpoint = Preferences.azureEndpoint ?? ""
    @Published var family = AzureFoundry.Family(rawValue: Preferences.azureFamily ?? "") ?? .claude
    @Published var deployment = Preferences.azureDeployment ?? ""
    @Published var keyDraft = ""
    @Published var editing = false
    @Published var testing = false
    @Published var status: (error: Bool, text: String)?
    @Published private(set) var connected = AzureFoundry.current

    var canSave: Bool {
        AzureFoundry.normalize(endpoint) != nil && !deployment.trimmingCharacters(in: .whitespaces).isEmpty
            && (!keyDraft.trimmingCharacters(in: .whitespaces).isEmpty || APIKeys.hasKey(.azure))
    }

    func begin() {
        endpoint = Preferences.azureEndpoint ?? ""
        deployment = Preferences.azureDeployment ?? ""
        keyDraft = ""
        status = nil
        editing = true
    }

    /// Tests the endpoint, key and deployment with a tiny request, and saves them only if it answers.
    func save() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (APIKeys.key(for: .azure) ?? "") : keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let config = AzureFoundry.config(endpoint: endpoint, family: family.rawValue, deployment: deployment, hasKey: !key.isEmpty) else {
            status = (true, AzureFoundry.normalize(endpoint) == nil ? "That endpoint isn't an https address." : "Fill in the deployment and key.")
            return
        }
        testing = true
        status = nil
        AzureFoundry.test(config, key: key) { [weak self] error in
            guard let self else { return }
            self.testing = false
            if let error { self.status = (true, error); return }
            guard APIKeys.save(key, for: .azure) else { self.status = (true, "Could not save the key."); return }
            Preferences.azureEndpoint = self.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            Preferences.azureFamily = self.family.rawValue
            Preferences.azureDeployment = self.deployment.trimmingCharacters(in: .whitespacesAndNewlines)
            self.keyDraft = ""
            self.editing = false
            self.connected = AzureFoundry.current
            self.status = (false, "Connected. \(self.family.title) on \(config.resourceName) answered.")
            NotificationCenter.default.post(name: NotesAccess.changed, object: nil)
        }
    }

    func remove() {
        APIKeys.remove(.azure)
        Preferences.azureEndpoint = nil
        Preferences.azureFamily = nil
        Preferences.azureDeployment = nil
        connected = nil
        editing = false
        status = (false, "Disconnected.")
        NotificationCenter.default.post(name: NotesAccess.changed, object: nil)
    }
}

struct AzureFoundryCard: View {
    @ObservedObject var model: AzureFoundryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Azure AI Foundry").font(AppFont.bodyMedium).foregroundColor(Palette.ink)
                    if let c = model.connected {
                        Text("\(c.deployment) on \(c.resourceName)").font(AppFont.caption).foregroundColor(Palette.ink)
                    } else {
                        Text("Not connected").font(AppFont.caption).foregroundColor(Palette.muted)
                    }
                    SettingsNote(model.connected?.family == .openAI
                                 ? "Used for meeting notes in place of your other keys."
                                 : "Use a Claude or OpenAI model deployed in your own Foundry resource. A Claude deployment is used for meeting notes, Claude punctuation and corrections in place of your other keys.")
                }
                Spacer(minLength: 12)
                if !model.editing {
                    if model.connected != nil {
                        HStack(spacing: 8) {
                            Button("Edit") { model.begin() }.buttonStyle(AppSecondaryButtonStyle())
                            Button("Disconnect") { model.remove() }.buttonStyle(AppSecondaryButtonStyle())
                        }
                    } else {
                        Button("Connect") { model.begin() }.buttonStyle(AppSecondaryButtonStyle())
                    }
                }
            }
            if model.editing {
                VStack(alignment: .leading, spacing: 8) {
                    field("Endpoint", "https://my-resource.services.ai.azure.com", text: $model.endpoint,
                          help: "The resource's endpoint or a deployment's Target URI, from the Foundry portal.")
                    HStack(spacing: 8) {
                        AppSegmented(label: "Model kind", options: AzureFoundry.Family.allCases, title: { $0.title }, selection: $model.family)
                            .fixedSize()
                        field("Deployment", model.family == .claude ? "claude-sonnet-5-5" : "gpt-6-luna", text: $model.deployment,
                              help: "The deployment's name, as it appears under Models + endpoints.")
                    }
                    HStack(spacing: 8) {
                        SecureField(APIKeys.hasKey(.azure) ? "Key saved. Paste a new one to replace it" : "Key", text: $model.keyDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .padding(.horizontal, 10)
                            .frame(height: AppMetrics.controlHeight)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.field))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.ink.opacity(0.28), lineWidth: 1))
                            .onSubmit { model.save() }
                            .help("Key 1 from the resource. Stored only on this Mac.")
                            .accessibilityLabel("Azure AI Foundry key")
                        Button(model.testing ? "Testing..." : "Test and save") { model.save() }
                            .buttonStyle(AppSecondaryButtonStyle())
                            .disabled(model.testing || !model.canSave)
                        Button("Cancel") { model.editing = false; model.status = nil }
                            .buttonStyle(AppSecondaryButtonStyle())
                            .disabled(model.testing)
                    }
                    SettingsNote("Testing sends one tiny request, billed to your Azure resource.")
                }
            }
            if let status = model.status {
                Text(status.text).font(AppFont.small).foregroundColor(status.error ? Palette.warn : Palette.muted)
            }
        }
        .padding(.horizontal, AppMetrics.rowH)
        .padding(.vertical, AppMetrics.rowV)
    }

    private func field(_ label: String, _ placeholder: String, text: Binding<String>, help: String) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(height: AppMetrics.controlHeight)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.field))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.ink.opacity(0.28), lineWidth: 1))
            .help(help)
            .accessibilityLabel(label)
    }
}
