import SwiftUI
import SmithCore

/// Settings: everything to set up, in four places. Sam (the companion: how they talk, their voice,
/// what they remember and know, letters), AI (providers, models, what it can do), the app (Home,
/// notifications, weather and devices, privacy, every option), and Chronicles (the account).
/// It is More's own screen, and opens from the list of every screen.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var app
    /// Opened from somewhere else (it shows a back arrow), or More's own screen.
    var showsBack = true

    var body: some View {
        let companion = CompanionName.resolved(app.store.settings.name)
        ScreenTemplate(title: "Settings", showsBack: showsBack) {
            RowGroup {
                LinkRow(.settingsSam, icon: "sparkles", title: companion,
                        detail: app.hasAI ? "Conversation style · Voice · Memory · Letter rules" : "Set up an AI to talk with a companion")
                LinkRow(.settingsAI, icon: "cpu", title: "AI", detail: "Providers · Models · Capabilities")
                LinkRow(.settingsApp, icon: "slider.horizontal.3", title: "App", detail: "Home · Notifications · Weather · Privacy")
                LinkRow(.settingsChronicles, icon: "book.closed", title: "Chronicles", detail: chroniclesLine)
            }
        }
    }

    private var chroniclesLine: String {
        app.chronicles.isUnlocked ? "Connected · \(app.chronicles.syncStatus)" : "Not connected"
    }
}

/// Settings › Sam: the companion, and how they talk, sound, remember and write.
struct SamSettingsScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let companion = CompanionName.resolved(app.store.settings.name)
        ScreenTemplate(title: companion, showsBack: true) {
            if app.hasAI {
                SmithText("Your companion, coordinator, and thinking partner.", .body, color: Theme.text.opacity(0.9))
                RowGroup {
                    LinkRow(.looks, icon: "face.smiling", title: "How \(companion) looks", detail: "Choose an avatar")
                    LinkRow(.conversationStyle, icon: "bubble.left", title: "Style, Tone, and Interests", detail: "Name · What \(companion) knows about you · How \(companion) speaks")
                    LinkRow(.voice, icon: "waveform", title: "Voice", detail: "Computer voice · Speed · Mute · ElevenLabs")
                    LinkRow(.context, icon: "brain.head.profile", title: "AI Memory", detail: "Summary · Open threads · Key moments")
                    LinkRow(.aboutMe, icon: "person.text.rectangle", title: "What \(companion) knows", detail: "About you")
                }
            } else {
                LinkRow(.aiServices, icon: "sparkles", title: "Set up an AI", detail: "Add a key to talk with a companion").surface(glows: true)
            }
            RowGroup {
                LinkRow(.letterRules, icon: "text.badge.checkmark", title: "Letter rules", detail: "What letters may and may not say")
            }
        }
    }
}

/// Settings › AI: who answers, with which model, and what it can do.
struct AISettingsScreen: View {
    var body: some View {
        ScreenTemplate(title: "AI", showsBack: true) {
            RowGroup {
                LinkRow(.aiServices, icon: "sparkles", title: "AI & Providers", detail: "Keys and which provider answers")
                LinkRow(.models, icon: "cpu", title: "Models", detail: "Which AI answers")
                LinkRow(.intelligence, icon: "slider.horizontal.3", title: "Capabilities", detail: "Tools · Integrations · Providers")
            }
        }
    }
}

/// Settings › App: how Smith itself works on this device.
struct AppSettingsScreen: View {
    var body: some View {
        ScreenTemplate(title: "App", showsBack: true) {
            RowGroup {
                LinkRow(.homeWidgets, icon: "square.grid.2x2", title: "Home widgets", detail: "What Home shows")
                LinkRow(.notifications, icon: "bell", title: "Notifications", detail: "Reminders, daily summary, and alerts")
                LinkRow(.weatherAndDevices, icon: "cloud.sun", title: "Weather & devices", detail: "Where the weather is for, and this device")
                LinkRow(.privacy, icon: "checkmark.shield", title: "Privacy & Control", detail: "Your data · Your keys · Your choices")
                LinkRow(.allSettings, icon: "list.bullet", title: "All settings", detail: "Every option in one list")
            }
        }
    }
}

/// Settings › Chronicles: the account Smith reads your day from.
struct ChroniclesSettingsScreen: View {
    var body: some View {
        LegacyPage(title: "Chronicles") {
            ScrollView { SettingsChroniclesCards().padding(.bottom, Theme.Space.huge) }.scrollIndicators(.hidden)
        }
    }
}
