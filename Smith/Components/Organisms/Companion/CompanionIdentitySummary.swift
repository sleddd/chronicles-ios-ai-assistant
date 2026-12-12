import SwiftUI
import SmithCore

/// A short, readable picture of a companion's identity: the interests it shares with the person,
/// the ones it brings to them, and its own; its tastes and what it values; a few things it is
/// curious about; and one line in its voice. The voice's library name stays internal: its reply
/// to a moment of frustration shows how it speaks instead.
struct CompanionIdentitySummary: View {
    let identity: CompanionIdentity
    let companionName: String
    /// When given, the interests it brings and its own get a × ("not this"), with the interest's name.
    var notThis: ((String) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            tagSection("Interests you share", identity.sharedInterests, kind: .interest, highlighted: true)
            tagSection("Interests \(companionName) brings", identity.complementaryInterests, kind: .interest, removable: true)
            tagSection("Interests all its own", identity.independentInterests, kind: .interest, removable: true)
            tagSection("Its tastes", identity.aestheticTastes, kind: .taste)
            tagSection("What it values", identity.values, kind: .value)
            if let voiceLine {
                section("How it speaks") {
                    VStack(alignment: .leading, spacing: Theme.Space.small) {
                        Caption("If something went wrong at work, \(companionName) might say:", size: 12, color: Theme.dim)
                        Text(verbatim: "“\(voiceLine)”")
                            .font(Theme.rounded(15)).italic().foregroundStyle(Theme.soft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// The generated voice's reply to the frustration moment, if it has a voice and one is written.
    private var voiceLine: String? {
        guard let profileID = identity.linguisticProfileID,
              let profile = LinguisticLibrary.bundled?.profile(id: profileID) else { return nil }
        return profile.example(for: VoiceSampleSituation.frustration.rawValue)?.response
    }

    @ViewBuilder private func tagSection(_ title: String, _ items: [String], kind: CompanionIdentityWording.Kind,
                                         highlighted: Bool = false, removable: Bool = false) -> some View {
        if !items.isEmpty {
            section(title) {
                FlowLayout(spacing: Theme.Space.small) {
                    ForEach(items, id: \.self) { item in
                        let label = CompanionIdentityWording.label(for: item, kind: kind)
                        TagChip(title: label, isHighlighted: highlighted,
                                remove: removable ? notThis.map { notThis in { notThis(label) } } : nil)
                    }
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
}

/// Words for what an identity holds: its entries are ids in the identity library (interests,
/// tastes, values), read here as the library's own words with a capital first letter. An entry the
/// library doesn't have (an interest in the person's own words) is shown as written.
enum CompanionIdentityWording {
    enum Kind { case interest, taste, value }

    static func label(for entry: String, kind: Kind) -> String {
        let words: String = switch kind {
        case .interest: IdentityTaxonomy.interest(id: entry)?.name ?? entry
        case .taste: IdentityTaxonomy.taste(id: entry)?.phrase ?? entry
        case .value: IdentityTaxonomy.valuePhrases[entry] ?? entry
        }
        let spaced = words.replacingOccurrences(of: "_", with: " ")
        guard let firstLetter = spaced.first else { return spaced }
        return firstLetter.uppercased() + spaced.dropFirst()
    }
}
