import SwiftUI
import SmithCore

/// How the companion has developed since it was formed: how many of its interests have come up in
/// conversation, and what it found out, came to think, or took up, newest first, each with when and
/// why. History: taking the questionnaire again keeps it.
struct CompanionDevelopmentList: View {
    let journal: IdentityJournal
    let companionName: String
    /// How many developments are shown before "Show all".
    var developmentsShownAtFirst = 5
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small + 2) {
            SmithText("How \(companionName) has developed", .rowTitle, color: Theme.planSecondary).accessibilityAddTraits(.isHeader)
            Caption(interestsLine, size: 12, color: Theme.dim)
            if newestFirst.isEmpty {
                Caption("Nothing yet. As you talk, what \(companionName) finds out and comes to think is kept here.", size: 12, color: Theme.dim)
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.medium) {
                    ForEach(shownDevelopments) { development in
                        developmentRow(development)
                    }
                }
                if newestFirst.count > developmentsShownAtFirst {
                    QuietButton(title: showsAll ? "Show fewer" : "Show all \(newestFirst.count)") { showsAll.toggle() }
                }
            }
            Caption("Taking the questionnaire again keeps this history: \(companionName) goes on developing from here.",
                    size: 10, color: Theme.faint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var newestFirst: [IdentityDevelopment] {
        journal.developments.sorted { earlier, later in earlier.date > later.date }
    }

    private var shownDevelopments: [IdentityDevelopment] {
        showsAll ? newestFirst : Array(newestFirst.prefix(developmentsShownAtFirst))
    }

    /// How many different interests of its own have come up in conversation.
    private var interestsLine: String {
        let interestCount = Set(journal.encounters.map(\.interestID)).count
        switch interestCount {
        case 0: return "None of its interests has come up in conversation yet."
        case 1: return "1 of its interests has come up in conversation."
        default: return "\(interestCount) of its interests have come up in conversation."
        }
    }

    private func developmentRow(_ development: IdentityDevelopment) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.tiny) {
            HStack(spacing: Theme.Space.small) {
                TagChip(title: Self.kindLabel(development.kind), isHighlighted: development.kind != .discovery && development.kind != .view)
                SmithText(Self.dayFormatter.string(from: development.date), .caption, color: Theme.faint)
            }
            SmithText(development.text, .body, color: Theme.planText).fixedSize(horizontal: false, vertical: true)
            if !development.evidence.isEmpty {
                Caption(Self.sentenceCase(development.evidence), size: 10, color: Theme.dim)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func kindLabel(_ kind: IdentityDevelopment.Kind) -> String {
        switch kind {
        case .discovery: "Found out"
        case .view: "Came to think"
        case .newInterest: "New interest"
        case .newPursuit: "New question"
        case .newTaste: "New taste"
        }
    }

    private static func sentenceCase(_ text: String) -> String {
        guard let firstLetter = text.first else { return text }
        return firstLetter.uppercased() + text.dropFirst()
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}
