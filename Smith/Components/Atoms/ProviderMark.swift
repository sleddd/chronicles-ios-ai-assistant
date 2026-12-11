import SwiftUI
import SmithCore

/// A round mark for an AI provider: its initial in a ring (the companies' own logos are theirs).
struct ProviderMark: View {
    let initial: String
    var tint: Color = Theme.soft
    var size: CGFloat = 40

    var body: some View {
        Text(verbatim: initial)
            .font(Theme.openSans(size * 0.42, .medium)).foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(Theme.surfaceRaised, in: Circle())
            .accessibilityHidden(true)
    }
}

extension AIProvider {
    /// The letter on its mark.
    var markInitial: String {
        switch self { case .anthropic: "A"; case .openai: "O"; case .gemini: "G"; case .bedrock: "B" }
    }

    /// One line on what it is good at, as the provider rows show.
    var strengths: String {
        switch self {
        case .anthropic: "Deep analysis · long form · care"
        case .openai: "Conversation · creativity · iteration"
        case .gemini: "Research · fact-checking · writing"
        case .bedrock: "Through your Chronicles AI settings"
        }
    }
}
