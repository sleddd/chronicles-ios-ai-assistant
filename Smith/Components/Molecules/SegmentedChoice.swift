import SwiftUI

/// A row of connected choices; the chosen one is filled teal.
struct SegmentedChoice<Choice: Hashable>: View {
    let choices: [Choice]
    @Binding var selection: Choice
    let title: (Choice) -> String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(choices, id: \.self) { choice in
                Button { selection = choice } label: {
                    Text(verbatim: title(choice))
                        .font(Theme.openSans(15, .medium))
                        .foregroundStyle(selection == choice ? Color.white : Theme.soft)
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(selection == choice ? Theme.accentDeep : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == choice ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.surface, in: Capsule())
    }
}
