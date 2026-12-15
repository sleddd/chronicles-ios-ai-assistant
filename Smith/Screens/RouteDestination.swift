import SwiftUI

/// The screen for each route, so every tab opens the same ones.
struct RouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case .planning: PlanningScreen()
        case .finance: FinanceScreen()
        case .goals: PlanningScreen(initialTab: .goals)
        case .reminders: LegacyPage(title: "Reminders") { RemindersView() }
        case .aboutMe: LegacyPage(title: "Memory") { AboutYouView() }
        case .context: ContextScreen()
        case .aiMemory(let tab): AIMemoryScreen(initialTab: tab)
        case .fullSummary: FullSummaryScreen()
        case .memorySection(let section): MemorySectionScreen(section: section)
        case .models: ModelsScreen()
        case .intelligence: IntelligenceScreen()
        case .settings: SettingsScreen()
        case .aiServices: AIServicesScreen()
        case .privacy: PrivacyScreen()
        case .letters: LettersScreen()
        case .letterRules:
            LegacyPage(title: "Letter rules") { ScrollView { LetterRulesEditor().frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, Theme.Space.huge) }.scrollIndicators(.hidden) }
        case .conversationStyle:
            LegacyPage(title: "Style, Tone, and Interests") { ScrollView { SettingsSmithCard().padding(.bottom, Theme.Space.huge) }.scrollIndicators(.hidden) }
        case .looks: LooksScreen()
        case .settingsSam: SamSettingsScreen()
        case .settingsAI: AISettingsScreen()
        case .settingsApp: AppSettingsScreen()
        case .settingsChronicles: ChroniclesSettingsScreen()
        case .voice:
            LegacyPage(title: "Voice") {
                ScrollView {
                    VStack(spacing: Theme.Space.large) { SettingsSpeechCard(); SettingsElevenLabsCard() }.padding(.bottom, Theme.Space.huge)
                }.scrollIndicators(.hidden)
            }
        case .weatherAndDevices:
            LegacyPage(title: "Weather & devices") {
                ScrollView {
                    VStack(spacing: Theme.Space.large) { SettingsWeatherCard(); SettingsDevicesCard() }.padding(.bottom, Theme.Space.huge)
                }.scrollIndicators(.hidden)
            }
        case .notifications: NotificationsScreen()
        case .allSettings: LegacyPage(title: "All settings") { SettingsView() }
        case .homeWidgets: HomeWidgetsScreen()
        }
    }
}

extension View {
    /// Lets a tab's screens open any of the routes.
    func routes() -> some View {
        navigationDestination(for: Route.self) { RouteDestination(route: $0) }
    }
}
