import SwiftUI

/// Tabs under a screen's title: the chosen one in teal with a line under it.
struct TabStrip<Tab: Hashable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    @Namespace private var underline

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    Button { withAnimation(.easeInOut(duration: 0.2)) { selection = tab } } label: {
                        VStack(spacing: 10) {
                            Text(verbatim: title(tab))
                                .font(Theme.openSans(15, .medium))
                                .foregroundStyle(selection == tab ? Theme.text : Theme.dim)
                                .lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity).padding(.top, 8)
                            ZStack {
                                Capsule().fill(.clear).frame(height: 2)
                                if selection == tab { Capsule().fill(Theme.accent).frame(height: 2).matchedGeometryEffect(id: "underline", in: underline) }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == tab ? .isSelected : [])
                }
            }
            Hairline()
        }
    }
}
