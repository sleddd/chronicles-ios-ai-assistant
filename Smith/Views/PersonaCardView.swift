import SwiftUI
import SmithCore

/// A readable profile for the character currently selected in Settings.
struct PersonaCardView: View {
    let persona: CompanionPersona
    @State private var expanded = false

    var body: some View {
        let card = persona.card
        DisclosureGroup("Expression profile", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 20) {
                Text(card.archetype)
                    .font(Theme.rounded(14)).foregroundStyle(Theme.dim)
                aspects("Core personality", card.corePersonality)
                aspects("Tone and conversational style", card.conversationalStyle)
                aspects("Acoustic voice characteristics", card.acousticVoice)
                Caption("Choose a matching Apple or ElevenLabs voice in the voice settings below.", size: 10, color: Theme.faint)
                if card.prompt.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Persona prompt").font(Theme.rounded(14, .semibold))
                        Caption("This selection omits the written character prompt.", size: 12, color: Theme.dim)
                    }
                } else {
                    PromptViewer(title: "Expression direction") { card.fullPrompt }
                }
            }
            .padding(.top, 12)
        }
        .tint(Theme.violet)
    }

    private func aspects(_ title: String, _ aspects: [PersonaCard.Aspect]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.rounded(14, .semibold)).accessibilityAddTraits(.isHeader)
            if aspects.allSatisfy({ $0.name.isEmpty }) {
                ForEach(aspects) { aspect in
                    Text(aspect.detail).font(Theme.rounded(12)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 10) {
                ForEach(aspects) { aspect in
                    GridRow(alignment: .top) {
                        Text(aspect.name)
                            .font(Theme.rounded(12, .medium))
                            .frame(maxWidth: 130, alignment: .leading)
                        Text(aspect.detail)
                            .font(Theme.rounded(12)).foregroundStyle(Theme.dim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
            }
        }
    }
}
