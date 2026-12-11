import SwiftUI

/// A moment to imagine, set out before replies to it: a plain sentence saying what has just
/// happened, then the person's own words, in a quiet bubble on the right as in a conversation.
struct SituationPrompt: View {
    /// "Imagine you've just told …": what the moment is, in plain words.
    let introduction: String
    /// What the person says.
    let spokenLine: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            Caption(introduction, size: 12, color: Theme.soft)
            HStack {
                Spacer(minLength: Theme.Space.huge)
                Text(verbatim: spokenLine)
                    .font(Theme.openSans(16)).foregroundStyle(Theme.planText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.Space.large).padding(.vertical, Theme.Space.medium)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    .accessibilityLabel("You say: \(spokenLine)")
            }
        }
    }
}
