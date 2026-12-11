import SwiftUI

/// Tabs as boxes in a row, each its icon then its name on one line; the chosen one lit in the accent
/// (the Journal's Entries, Media and Topics, and Letters').
struct SegmentTabs<Tab: Hashable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    let icon: (Tab) -> String
    /// Many tabs (Health's): each as wide as its name, the row scrolling sideways when they don't fit.
    var scrolls = false

    var body: some View {
        if scrolls {
            ScrollView(.horizontal) { row.fixedSize(horizontal: true, vertical: false) }
                .scrollIndicators(.hidden)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            row
                // A phone's width at most, at the start of the line on anything wider
                .frame(maxWidth: Self.widest)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var row: some View {
        HStack(spacing: 6) {
            ForEach(tabs, id: \.self) { tab in
                let isChosen = selection == tab
                Button { withAnimation(.easeInOut(duration: 0.2)) { selection = tab } } label: {
                    HStack(spacing: 8) {
                        // The icon the size of the words, on their line
                        Image(systemName: icon(tab)).font(.system(size: 15, weight: .regular)).imageScale(.medium)
                        Text(verbatim: title(tab)).font(Theme.openSans(15, weightValue: 500)).lineLimit(1)
                    }
                    .foregroundStyle(isChosen ? Theme.planText : Theme.planSecondary)
                    .padding(.horizontal, scrolls ? 16 : 0)
                    .frame(maxWidth: scrolls ? nil : .infinity).frame(height: 44)
                    .background(isChosen ? Theme.planAccent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isChosen ? Theme.planAccent.opacity(0.7) : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(6)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
    }

    /// The widest the tabs get: about a phone's width.
    static var widest: CGFloat { 430 }
}
