import SwiftUI
import SmithCore

/// Settings › Sam › How Sam looks: the avatar, on a page of its own.
struct LooksScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        LegacyPage(title: "How \(CompanionName.resolved(app.store.settings.name)) looks") {
            ScrollView { SettingsAvatarCard().padding(.bottom, Theme.Space.huge) }.scrollIndicators(.hidden)
        }
    }
}
