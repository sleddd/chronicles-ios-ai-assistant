import SwiftUI
import SmithCore

/// A readable profile for the character currently selected in Settings.
struct PersonaCardView: View {
    let persona: CompanionPersona
    /// Closed at first: a full card is long, and would push the rest of Settings out of sight
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(SmithContext.personaSent || SmithContext.personaCardSent ? "Persona card" : "Persona card (not sent right now)", isExpanded: $expanded) {
            if !SmithContext.personaSent && !SmithContext.personaCardSent {
                // The card is kept, but while the prompt is rebuilt it isn't part of what goes to the AI
                Text("This card isn't sent to the AI right now: the prompt is being rebuilt without personas. \"See the full chat prompt\" shows what is sent.")
                    .font(Theme.rounded(12)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
            PersonaMarkdownView(markdown: persona.card.markdown)
                .padding(.top, 12)
        }
        .tint(Theme.planAccent)
    }
}

/// Renders the sections, pipe tables, lists, and fenced prompt in supplied persona cards.
private struct PersonaMarkdownView: View {
    let markdown: String

    var body: some View {
        let segments = markdown.components(separatedBy: "```")
        VStack(alignment: .leading, spacing: 14) {
            ForEach(segments.indices, id: \.self) { index in
                if index.isMultiple(of: 2) {
                    let blocks = segments[index].components(separatedBy: "\n\n")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty && !$0.hasPrefix("## ") }
                    ForEach(blocks.indices, id: \.self) { blockIndex in
                        section(blocks[blockIndex])
                    }
                } else {
                    let body = segments[index].split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    if body.count == 2 {
                        Text(verbatim: String(body[1]).trimmingCharacters(in: .newlines))
                            .font(Theme.mono(11))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .foregroundStyle(Theme.soft)
        .textSelection(.enabled)
    }

    @ViewBuilder private func section(_ block: String) -> some View {
        if block.hasPrefix("##") {
            let title = String(block.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
            Text(verbatim: title)
                .font(Theme.rounded(block.hasPrefix("###") ? 14 : 16, .semibold))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
        } else if block == "---" {
            Divider()
        } else if block.hasPrefix("|") {
            let rows = block.split(separator: "\n").map { line in
                line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 10) {
                ForEach(rows.indices.filter { $0 != 1 }, id: \.self) { index in
                    GridRow(alignment: .top) {
                        ForEach(rows[index].indices, id: \.self) { column in
                            Text(verbatim: rows[index][column])
                                .font(Theme.rounded(12, index == 0 ? .semibold : .regular))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else if block.hasPrefix("- ") {
            let items = block.split(separator: "\n")
            ForEach(items.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").accessibilityHidden(true)
                    Text(verbatim: String(items[index].dropFirst(2)))
                }
                .font(Theme.rounded(12))
            }
        } else {
            Text(verbatim: block)
                .font(Theme.rounded(12))
        }
    }
}
