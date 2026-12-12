import SwiftUI
import SmithCore

/// What the companion knows about them from getting to know them: their interests, what they'd
/// rather not talk about, what they like and dislike. (How it speaks has its own place in Settings.)
struct CompanionIdentitySummary: View {
    let identity: CompanionIdentity
    let companionName: String

    var body: some View {
        let about = identity.aboutThem
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            tagSection("Your interests", about.interests, highlighted: true)
            tagSection("Rather not talk about", about.ratherNotTalkAbout)
            tagSection("You like", about.likes)
            tagSection("You dislike", about.dislikes)
            if about.isEmpty {
                Caption("Nothing yet. Retake it to tell \(companionName) about yourself.", size: 12, color: Theme.dim)
            }
        }
    }

    @ViewBuilder private func tagSection(_ title: String, _ items: [String], highlighted: Bool = false) -> some View {
        if !items.isEmpty {
            section(title) {
                FlowLayout(spacing: Theme.Space.small) {
                    ForEach(items, id: \.self) { item in TagChip(title: Self.capitalized(item), isHighlighted: highlighted) }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small + 2) {
            SmithText(title, .rowTitle, color: Theme.planSecondary).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func capitalized(_ words: String) -> String {
        guard let firstLetter = words.first else { return words }
        return firstLetter.uppercased() + words.dropFirst()
    }
}
