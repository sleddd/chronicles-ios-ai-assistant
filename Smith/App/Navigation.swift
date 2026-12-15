import SwiftUI
import SmithCore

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
        case .health: "spa"
        case .more: "ellipsis"
        }
    }
}

/// Every screen that is opened from another one.
enum Route: Hashable {
    /// Planning (Chronicles' vision, goals, milestones, roadmap, tasks and planner); goals opens it on Goals.
    case planning
    case finance
    case goals, reminders, aboutMe
    case context
    case aiMemory(AIMemoryTab)
    /// The whole written summary, to read.
    case fullSummary
    /// The memories behind one part of the memory summary, to review, change or delete.
    case memorySection(MemorySummary.Section)
    case models
    case intelligence
    case settings
    case aiServices
    case privacy
    case letters
    case letterRules
    case conversationStyle
    /// How the companion looks: its avatar.
    case looks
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
