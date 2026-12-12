import SwiftUI

/// One answer to pick from several, of which only one can be chosen: a ring that fills when
/// it's the chosen one, and its words, in a row that takes the whole tap.
struct ChoiceRow: View {
    let title: String
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Theme.Space.medium) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(isSelected ? Theme.teal : Theme.faint)
                Text(verbatim: title)
                    .font(Theme.openSans(16))
                    .foregroundStyle(isSelected ? Theme.planText : Theme.soft)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Space.large).padding(.vertical, 14)
            .background(isSelected ? Theme.accentWash : Theme.surface,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                .stroke(isSelected ? Theme.accent.opacity(0.5) : Theme.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
