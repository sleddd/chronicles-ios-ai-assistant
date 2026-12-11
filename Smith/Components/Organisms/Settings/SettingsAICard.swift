import SwiftUI
import SmithCore

/// Settings → AI: which AI answers, its key and model, and the request log.
struct SettingsAICard: View {
    @Environment(AppModel.self) private var app
    /// A key being typed. A saved key is never loaded back into the field.
    @State private var anthropicKey = ""
    @State private var hasAnthropicKey = false
    @State private var anthropicStatus: String?
    @State private var otherKey = ""
    @State private var hasOtherKey = false
    @State private var models: [String] = []
    @State private var modelStatus: String?
    @State private var loadingModels = false
    @State private var showRequestLog = false

    var body: some View {
        let store = app.store
        let settings = store.settings
        GlassCard(title: "AI") {
            Toggle("Use the AI chosen in Chronicles", isOn: Binding(get: { settings.useChroniclesAIKey }, set: { followsChronicles in
                store.updateLocalSettings { $0.useChroniclesAIKey = followsChronicles }; app.applyVoiceSettings(); app.brain.refreshHeadline() }))
            let provider = APIKeys.provider(settings)
            if let chroniclesAI = APIKeys.followed {
                Caption("Chronicles is set to \(chroniclesAI.aiProvider.name)" + (chroniclesAI.model.isEmpty || chroniclesAI.provider == .anthropic ? "" : " (\(chroniclesAI.model))")
                     + ". \(settings.name) uses the same, with its keys, held in memory only while \(settings.name) is unlocked. Change it in Chronicles → In-App AI.",
                     size: 10, color: Theme.dim)
            } else {
                Caption(settings.useChroniclesAIKey
                     ? "Chronicles has no AI set up (or \(settings.name) is locked), so \(settings.name) uses its own choice below."
                     : "\(settings.name) uses its own choice below.",
                     size: 10, color: Theme.dim)
                SettingRow("Provider") { Picker("Provider", selection: Binding(get: { settings.aiProvider }, set: { chosenProvider in
                    store.updateSettings { $0.aiProvider = chosenProvider }
                    otherKey = ""; models = []; modelStatus = nil
                    app.brain.refreshHeadline()
                })) { ForEach(AIProvider.ownChoices, id: \.self) { Text($0.name).tag($0) } }.labelsHidden() }
            }
            // What leaves the device, and to whom: plain to read
            Caption("What you say to \(settings.name), and what \(settings.name) sends with it, goes to \(provider.company) under its own terms."
                 + (provider.hasWebSearch ? "" : " Web search is only available with Claude and OpenAI."),
                 size: 10, color: Theme.dim)
            if provider == .anthropic { claudeSettings }
            else if APIKeys.followed == nil { otherProviderSettings }
            if provider == .openai {
                Toggle("Attuned replies (experimental)", isOn: Binding(get: { settings.attunedReplies }, set: { isOn in
                    store.updateSettings { $0.attunedReplies = isOn } }))
                if settings.attunedReplies {
                    // Saved when they finish typing; empty means the default
                    CommitField(title: "Judgment model", value: settings.judgmentModel, prompt: Attunement.defaultJudgmentModel) { name in
                        store.updateSettings { $0.judgmentModel = name.trimmingCharacters(in: .whitespacesAndNewlines) } }
                        .textFieldStyle(.plain).fieldBox()
                }
                Caption("A second model (\(Attunement.judgmentModel(settings.judgmentModel))) reads each moment beside the reply, and when \(settings.name) is missing a cue (a joke that isn't landing, a subject that has run its course, you being tired), the reply is written again with a direction. It sees the last few exchanges only. Each reply's Timing shows where the time went.",
                        size: 10, color: Theme.dim)
            }
            Button(RequestLogStore.isOn ? "Request log (recording)" : "Request log") { showRequestLog = true }
                .buttonStyle(.tap).foregroundStyle(Theme.planAccent)
            Caption("What \(settings.name) sent to \(provider.name) and what came back, checked for your watch words.", size: 10, color: Theme.faint)
        }
        .sheet(isPresented: $showRequestLog) { RequestLogView().environment(\.pageClose, nil) }
        .onAppear(perform: checkSavedKeys)
        .onChange(of: settings.aiProvider) { checkSavedKeys() }
    }

    /// Whether a key is saved for each (the keys themselves are not kept here).
    private func checkSavedKeys() {
        hasAnthropicKey = Keychain.apiKey != nil
        hasOtherKey = APIKeys.key(for: app.store.settings.aiProvider) != nil
    }

    /// Claude: the key from Chronicles or Smith's own, and Opus or Sonnet.
    @ViewBuilder private var claudeSettings: some View {
        if APIKeys.usingChronicles {
            Caption("Using your Anthropic key from Chronicles. A key saved here is tried if that one is turned down.", size: 10, color: Theme.faint)
        }
        let keyFieldLabel = APIKeys.usingChronicles ? "Fallback API key (optional)" : "Anthropic API key"
        SecureField("", text: $anthropicKey, prompt: Text(hasAnthropicKey ? "Key saved ✓ — paste a new one to replace it" : keyFieldLabel).foregroundStyle(Theme.faint))
            .textFieldStyle(.plain).onSubmit(saveAnthropicKey).accessibilityLabel(keyFieldLabel).fieldBox()
        HStack(spacing: 16) {
            Button("Save key", action: saveAnthropicKey).buttonStyle(.tap).foregroundStyle(Theme.planAccent)
                .disabled(anthropicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if hasAnthropicKey {
                Button("Remove key") {
                    Keychain.apiKey = nil
                    hasAnthropicKey = Keychain.apiKey != nil
                    anthropicStatus = hasAnthropicKey ? "The key couldn’t be removed from this device." : "Key removed."
                    app.brain.refreshHeadline()
                }
                .buttonStyle(.tap).foregroundStyle(Theme.dim)
            }
        }
        if let anthropicStatus { Caption(anthropicStatus, size: 10, color: Theme.dim) }
        Caption("\(Keychain.storageDescription). Never synced.", size: 10, color: Theme.faint)
        SettingRow("Model") { Picker("Model", selection: app.store.setting(\.model)) { ForEach(ClaudeModel.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden() }
    }

    private func saveAnthropicKey() {
        let key = anthropicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Keychain.apiKey = key
        anthropicKey = ""
        // Read back, so "saved" is only said when it was
        hasAnthropicKey = Keychain.apiKey == key
        anthropicStatus = hasAnthropicKey ? "Key saved." : "That key couldn’t be saved on this device."
        app.brain.refreshHeadline()
    }

    /// OpenAI or Gemini: their key, saved on this device, and a model chosen from the ones it can use.
    @ViewBuilder private var otherProviderSettings: some View {
        let provider = app.store.settings.aiProvider
        SecureField("", text: $otherKey, prompt: Text(hasOtherKey ? "\(provider.company) API key (saved)" : "\(provider.company) API key")
            .foregroundStyle(Theme.faint)).textFieldStyle(.plain)
            .onSubmit { saveOtherKey(provider) }.accessibilityLabel("\(provider.company) API key").fieldBox()
        HStack(spacing: 16) {
            Button("Save key") { saveOtherKey(provider) }.buttonStyle(.tap).foregroundStyle(Theme.planAccent)
                .disabled(otherKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if hasOtherKey {
                Button("Remove key") { setOtherKey(nil, provider); models = []; modelStatus = "Key removed." }
                    .buttonStyle(.tap).foregroundStyle(Theme.dim)
            }
        }
        Caption("\(Keychain.storageDescription). Never synced.", size: 10, color: Theme.faint)
        // Saved when they finish typing: a half-typed model name is never used for a request
        CommitField(title: "Model", value: provider == .openai ? app.store.settings.openAIModel : app.store.settings.geminiModel,
                    prompt: "Model name") { name in setModel(name.trimmingCharacters(in: .whitespacesAndNewlines), provider) }
            .textFieldStyle(.plain).fieldBox()
        HStack(spacing: 16) {
            Button(loadingModels ? "Loading…" : "Choose from my models") { loadModels(provider) }
                .buttonStyle(.tap).foregroundStyle(Theme.planAccent).disabled(!hasOtherKey || loadingModels)
            if !models.isEmpty {
                Menu("\(models.count) models") {
                    ForEach(models, id: \.self) { modelName in Button(modelName) { setModel(modelName, provider) } }
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
        }
        if let modelStatus { Caption(modelStatus, size: 10, color: Theme.dim) }
    }

    private func setModel(_ name: String, _ provider: AIProvider) {
        app.store.updateSettings { settings in if provider == .openai { settings.openAIModel = name } else { settings.geminiModel = name } }
    }

    private func setOtherKey(_ key: String?, _ provider: AIProvider) {
        switch provider {
        case .openai: Keychain.openAIKey = key
        case .gemini: Keychain.geminiKey = key
        case .anthropic, .bedrock: break
        }
        hasOtherKey = APIKeys.key(for: provider) != nil
        app.brain.refreshHeadline()
    }

    private func saveOtherKey(_ provider: AIProvider) {
        let key = otherKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        setOtherKey(key, provider)
        otherKey = ""
        guard hasOtherKey else { modelStatus = "That key couldn’t be saved on this device."; return }
        modelStatus = "Key saved."
        loadModels(provider)
    }

    private func loadModels(_ provider: AIProvider) {
        guard !loadingModels, let key = APIKeys.key(for: provider) else { return }
        loadingModels = true
        Task {
            defer { loadingModels = false }
            do {
                let list = try await AIModelList.fetch(provider, key: key)
                // Another provider was chosen while this was loading: these aren't its models
                guard app.store.settings.aiProvider == provider else { return }
                models = list
                modelStatus = list.isEmpty ? "No chat models came back for this key." : "Pick a model from the list, or type its name."
            } catch {
                guard app.store.settings.aiProvider == provider else { return }
                modelStatus = error.localizedDescription
            }
        }
    }
}
