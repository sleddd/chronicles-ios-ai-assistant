import SwiftUI
import SmithCore

/// Models: which AI answers, and a quick switch between the ones set up.
struct ModelsScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let settings = app.store.settings
        let active = APIKeys.provider(settings)
        let followsChronicles = APIKeys.followed != nil
        ScreenTemplate(title: "Models", showsBack: true) {
            SmithText("Active Model", .sectionTitle)
            HStack(spacing: Theme.Space.large) {
                ProviderMark(initial: active.markInitial, tint: Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    SmithText("\(active.name) · \(settings.modelName(for: active))", .rowTitle)
                    SmithText(active.company, .detail)
                }
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.system(size: 22))
            }
            .padding(Theme.Space.large).surface(glows: true)

            RowGroup(title: "Quick Switch", icon: "arrow.left.arrow.right") {
                ForEach(AIProvider.ownChoices, id: \.self) { provider in
                    ActionRow(title: provider.name, detail: "\(settings.modelName(for: provider)) · \(provider.strengths)",
                              accessory: .dotAndCheck(isOn: APIKeys.key(for: provider) != nil, isChosen: provider == active)) {
                        guard !followsChronicles else { return }
                        app.store.updateSettings { $0.aiProvider = provider }
                        app.brain.refreshHeadline()
                    } leading: { ProviderMark(initial: provider.markInitial) }
                    .disabled(followsChronicles)
                }
            }
            if followsChronicles {
                SmithText("Chronicles is choosing the AI (\(active.name)). Change it in Chronicles → In-App AI, or turn off “Use the AI chosen in Chronicles” in AI & Providers.", .caption)
            } else {
                SmithText("A teal dot means a key is saved for that provider. Keys and model names are set in AI & Providers.", .caption)
            }
            LinkRow(.aiServices, icon: "plus", title: "Keys & more providers", detail: "Manage keys and model names").surface()
        }
    }
}
