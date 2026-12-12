import SwiftUI
import SmithCore

/// Settings → Style, Tone, and Interests: the name and the full prompt, what the companion knows
/// about them, how it puts things into words, and the words it never uses. (Sound is under Voice.)
struct SettingsSmithCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let store = app.store
        let settings = store.settings
        GlassCard(title: settings.name) {
            // The name first: it is who the companion is. The field sits beside its label
            HStack(spacing: Theme.Space.medium) {
                Text("Name")
                Spacer(minLength: Theme.Space.medium)
                // Saved when they finish typing, not for each letter
                CommitField(value: settings.name, prompt: CompanionName.fallback) { newName in store.updateSettings { $0.name = newName } }
                    .textFieldStyle(.plain).accessibilityLabel("Name")
                    .fieldBox().frame(maxWidth: 260)
            }
            Caption("What your companion is called: how it thinks of itself, and how you can address it.", size: 10, color: Theme.faint)
            PromptViewer(title: "See the full chat prompt") { app.brain.chatSystemText() }
        }

        SettingsCompanionCard()

        SettingsVoiceStyleCard()

        GlassCard(title: "Words \(settings.name) never uses") {
            Text("Add any word or phrase you never want to hear from \(settings.name), in chat or in letters. It's added to the built-in list (things like \"I'm proud of you\" and \"haha\").")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            WordList(words: settings.customBannedPhrases, prompt: "Add a word or phrase",
                     add: { phrase in store.updateSettings { $0.customBannedPhrases.append(phrase) } },
                     remove: { phrase in store.updateSettings { storedSettings in storedSettings.customBannedPhrases.removeAll { $0 == phrase } } })
        }
    }
}
