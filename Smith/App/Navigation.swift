import SwiftUI

/// The five places along the bottom of the app.
enum AppTab: String, CaseIterable, Hashable {
    case home, journal, health, more

    var title: String {
        switch self { case .home: "Home"; case .journal: "Journal"; case .health: "Health"; case .more: "More" }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .journal: "book"
        case .health: "heart"
        case .more: "ellipsis"
        }
    }
}

/// Every screen that is opened from another one.
enum Route: Hashable {
    case goals, reminders, aboutMe
    case context
    case aiMemory(AIMemoryTab)
    case models
    case intelligence
    case settings
    case aiServices
    case privacy
    case letters
    case letterRules
    case conversationStyle
    /// Settings' four places, and the pages split out of what was Integrations.
    case settingsSam, settingsAI, settingsApp, settingsChronicles
    case voice, weatherAndDevices
    case notifications
    case allSettings
    case homeWidgets
}

/// The tabs on the AI Memory screen.
enum AIMemoryTab: String, CaseIterable, Hashable {
    case summary, tags, history

    var title: String {
        switch self { case .summary: "Summary"; case .tags: "Tags"; case .history: "History" }
    }
}
