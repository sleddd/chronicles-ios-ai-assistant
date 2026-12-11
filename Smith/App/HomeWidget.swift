import Foundation

/// The widgets Home can show, each of which can be switched off in Settings → Home widgets.
enum HomeWidget: String, CaseIterable, Identifiable {
    case plan, priorities, wellness, meds, wins, habits, exercise, menu, shopping, recent, quote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plan: "Today’s Plan"
        case .wellness: "Wellness Check-in"
        case .meds: "Meds"
        case .priorities: "Today’s Priorities"
        case .wins: "Wins"
        case .habits: "Habits"
        case .exercise: "Exercise"
        case .menu: "Menu"
        case .shopping: "Lists"
        case .recent: "Recent Entries"
        case .quote: "Daily thought"
        }
    }

    var icon: String {
        switch self {
        case .plan: "calendar"
        case .wellness: "heart.text.square"
        case .meds: "pills"
        case .priorities: "target"
        case .wins: "trophy"
        case .habits: "repeat"
        case .exercise: "figure.run"
        case .menu: "fork.knife"
        case .shopping: "checklist"
        case .recent: "doc.text"
        case .quote: "quote.opening"
        }
    }
}
