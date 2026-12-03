import SwiftUI

// MARK: - OpenRouter

final class OpenRouterModel: ObservableObject {
    @Published var model = Preferences.openRouterModel ?? ""
    @Published var keyDraft = ""
    @Published var editing = false
    @Published var testing = false
    @Published var status: (error: Bool, text: String)?
    @Published private(set) var connected = OpenRouter.current

    var canSave: Bool {
        !keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || APIKeys.hasKey(.openRouter)
    }

    func begin() {
        model = Preferences.openRouterModel ?? ""
        keyDraft = ""
        status = nil
        editing = true
    }

    /// Tests the key and model with a tiny request, and saves them only if it answers.
    func save() {
        let draft = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = draft.isEmpty ? (APIKeys.key(for: .openRouter) ?? "") : draft
        guard let config = OpenRouter.config(model: model, hasKey: !key.isEmpty) else {
            status = (true, "Paste your OpenRouter key.")
            return
        }
        testing = true
        status = nil
        OpenRouter.test(model: config.model, key: key) { [weak self] error in
            guard let self else { return }
            self.testing = false
            if let error { self.status = (true, error); return }
            guard APIKeys.save(key, for: .openRouter) else { self.status = (true, "Could not save the key."); return }
            Preferences.openRouterModel = self.model.trimmingCharacters(in: .whitespacesAndNewlines)
            self.keyDraft = ""
            self.editing = false
            self.connected = OpenRouter.current
            self.status = (false, "Connected. \(config.model) answered.")
            NotificationCenter.default.post(name: NotesAccess.changed, object: nil)
        }
    }

    func remove() {
        APIKeys.remove(.openRouter)
        Preferences.openRouterModel = nil
        connected = nil
        editing = false
        status = (false, "Removed.")
        NotificationCenter.default.post(name: NotesAccess.changed, object: nil)
    }
}

struct OpenRouterCard: View {
    @ObservedObject var model: OpenRouterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("OpenRouter").font(AppFont.bodyMedium).foregroundColor(Palette.ink)
                    if let c = model.connected {
                        Text("Connected: \(c.model)").font(AppFont.caption).foregroundColor(Palette.ink)
                    } else {
                        Text("Not connected").font(AppFont.caption).foregroundColor(Palette.muted)
                    }
                    SettingsNote(model.connected == nil
                                 ? "Use any model on OpenRouter with your own key, for meeting notes. A Claude model is also used for punctuation and corrections."
                                 : "Used for meeting notes in place of your Anthropic and OpenAI keys. A Claude model is also used for punctuation and corrections.")
                    if AzureFoundry.current != nil {
                        SettingsNote("Azure AI Foundry is set up too and is used first.")
                    }
                }
                Spacer(minLength: 12)
                if !model.editing {
                    if model.connected != nil {
                        HStack(spacing: 8) {
                            Button("Edit") { model.begin() }.buttonStyle(AppSecondaryButtonStyle())
                            Button("Remove") { model.remove() }.buttonStyle(AppSecondaryButtonStyle())
                        }
                    } else {
                        Button("Connect") { model.begin() }.buttonStyle(AppSecondaryButtonStyle())
                    }
                }
            }
            if model.editing {
                VStack(alignment: .leading, spacing: 8) {
                    field("Model", OpenRouter.defaultModel, text: $model.model,
                          help: "Any model id from openrouter.ai/models. A Claude model (anthropic/...) also handles Claude punctuation and corrections.")
                    HStack(spacing: 8) {
                        SecureField(APIKeys.hasKey(.openRouter) ? "Key saved. Paste a new one to replace it" : "Key", text: $model.keyDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .padding(.horizontal, 10)
                            .frame(height: AppMetrics.controlHeight)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.field))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.ink.opacity(0.28), lineWidth: 1))
                            .onSubmit { model.save() }
                            .help("Create a key at openrouter.ai/keys. Stored only on this Mac.")
                            .accessibilityLabel("OpenRouter key")
                        Button(model.testing ? "Testing..." : "Test and save") { model.save() }
                            .buttonStyle(AppSecondaryButtonStyle())
                            .disabled(model.testing || !model.canSave)
                        Button("Cancel") { model.editing = false; model.status = nil }
                            .buttonStyle(AppSecondaryButtonStyle())
                            .disabled(model.testing)
                    }
                    SettingsNote("Testing sends one tiny request, billed to your OpenRouter account.")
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
