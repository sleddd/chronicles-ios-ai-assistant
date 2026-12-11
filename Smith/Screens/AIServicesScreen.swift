import SwiftUI
import SmithCore

/// AI Services: which provider answers, how they behave, and what they can do.
struct AIServicesScreen: View {
    @Environment(AppModel.self) private var app
    enum Tab: String, CaseIterable { case providers, behavior, tools
        var title: String { rawValue.capitalized }
    }
    @State private var tab = Tab.providers

    var body: some View {
        ScreenTemplate(title: "AI Services", showsBack: true) {
            TabStrip(tabs: Tab.allCases, selection: $tab) { $0.title }
        } content: {
            switch tab {
            case .providers: providers
            case .behavior: behavior
            case .tools: tools
            }
        }
    }

    // MARK: providers

    @ViewBuilder private var providers: some View {
        let settings = app.store.settings
        let active = APIKeys.provider(settings)
        let followsChronicles = APIKeys.followed != nil
        HeroCard(title: "Choose & Configure", subtitle: "Use the AI providers you prefer. Switch between them whenever you like.") {
            Image(systemName: "slider.horizontal.3").font(.system(size: 30, weight: .ultraLight)).foregroundStyle(Theme.accent).frame(width: 48)
        }
        RowGroup {
            ForEach(AIProvider.ownChoices, id: \.self) { provider in
                ActionRow(title: provider.name, detail: provider.strengths,
                          accessory: .dotAndCheck(isOn: APIKeys.key(for: provider) != nil, isChosen: provider == active)) {
                    guard !followsChronicles else { return }
                    app.store.updateSettings { $0.aiProvider = provider }
                    app.brain.refreshHeadline()
                } leading: { ProviderMark(initial: provider.markInitial) }
                .disabled(followsChronicles)
            }
        }
        SmithText("A teal dot means a key is saved for that provider. Keys never leave this device.", .caption)
        LinkRow(.models, icon: "cpu", title: "Models", detail: "\(active.name) · \(settings.modelName(for: active))").surface()
        SmithText("Keys and model names", .sectionTitle).padding(.top, Theme.Space.small)
        // The key and model fields, as they have always worked
        SettingsAICard()
    }

    // MARK: behavior

    @ViewBuilder private var behavior: some View {
        let store = app.store
        let settings = store.settings
        let companion = CompanionName.resolved(settings.name)
        RowGroup(title: "Behavior", icon: "slider.horizontal.3") {
            ToggleRow(title: "Use the AI chosen in Chronicles", detail: "Follow Chronicles’ provider, model and key",
                      isOn: Binding(get: { settings.useChroniclesAIKey }, set: { follows in
                          store.updateLocalSettings { $0.useChroniclesAIKey = follows }; app.applyVoiceSettings(); app.brain.refreshHeadline() }))
            ToggleRow(title: "Speak replies to typed messages", isOn: store.setting(\.speakTypedReplies))
            ToggleRow(title: "Mute \(companion) (text only)", isOn: Binding(get: { settings.muted }, set: { app.setMuted($0) }))
        }
        RowGroup(title: "Gentle mentions", icon: "bubble.left") {
            ForEach(Concern.Area.allCases, id: \.self) { area in
                ToggleRow(title: area.label, isOn: Binding(get: { !settings.concerns.disabledAreas.contains(area) },
                    set: { isOn in store.updateSettings { stored in if isOn { stored.concerns.disabledAreas.remove(area) } else { stored.concerns.disabledAreas.insert(area) } } }))
            }
        }
        SmithText("\(companion) may mention a concern at most once a week. Safety warnings can’t be turned off.", .caption)
    }

    // MARK: tools

    @ViewBuilder private var tools: some View {
        let settings = app.store.settings
        let provider = APIKeys.provider(settings)
        let connected = app.chronicles.isUnlocked
        RowGroup(title: "What it can do", icon: "wrench.and.screwdriver") {
            ListRow(icon: "globe", title: "Web search", detail: provider.hasWebSearch ? "Available with \(provider.name)" : "Only with Claude and OpenAI", accessory: .dot(isOn: provider.hasWebSearch))
            ListRow(icon: "book", title: "Read your Chronicles", detail: connected ? "Your day, entries and plans" : "Unlock Smith to connect", accessory: .dot(isOn: connected))
            ListRow(icon: "square.and.pencil", title: "Add and change entries", detail: connected ? "Only when you ask, with Undo" : "Unlock Smith to connect", accessory: .dot(isOn: connected))
            ListRow(icon: "brain.head.profile", title: "Memory", detail: "Remember and recall what matters", accessory: .dot(isOn: settings.memoryEnabled))
            ListRow(icon: "waveform", title: "ElevenLabs voice", detail: "A voice of your choosing", accessory: .dot(isOn: settings.useElevenLabs && ElevenLabs.apiKey != nil))
            ListRow(icon: "cloud.sun", title: "Weather", detail: app.weather.report == nil ? "Not available yet" : "For your day", accessory: .dot(isOn: app.weather.report != nil))
        }
    }
}
