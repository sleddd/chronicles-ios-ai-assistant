import SwiftUI

/// One row of the entry card, as Chronicles' card rows: a line across the top, the field's name
/// in a 200-wide column at the left and the field beside it (at most 600 wide). On a narrow card
/// the name sits above the field.
struct EntryFieldRow<Field: View>: View {
    let label: String
    /// How far down the name sits beside its field, so it reads on the field's first line.
    var labelTop: CGFloat = 9
    /// The line across the top (none for the writing's row, right under the topic).
    var showsLine = true
    @ViewBuilder var field: Field
    @Environment(\.entryRowsSideBySide) private var sideBySide

    var body: some View {
        Group {
            if sideBySide {
                HStack(alignment: .top, spacing: EntryStyle.columnGap) {
                    EntryLabel(label).padding(.top, labelTop)
                        .frame(width: EntryStyle.labelColumn, alignment: .leading)
                    field.frame(maxWidth: EntryStyle.fieldMax, alignment: .leading)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 20).padding(.horizontal, EntryStyle.cardSide)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    EntryLabel(label)
                    field
                }
                .padding(.vertical, 16).padding(.horizontal, EntryStyle.narrowSide)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { if showsLine { Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1) } }
    }
}
