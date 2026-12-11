import SwiftUI

/// Tabs under a screen's title, the chosen one in the accent. Usually a line under them, the
/// chosen one marked on it; with `markOnTop` (the Journal's, Letters') the line is above the
/// tabs instead, the chosen one marked on it, and none below.
struct TabStrip<Tab: Hashable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    var markOnTop = false
    /// Each tab's icon before its name (none: the names alone).
    var icon: ((Tab) -> String)? = nil
    @Namespace private var mark

    var body: some View {
        VStack(spacing: 0) {
            if markOnTop { Hairline() }
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    Button { withAnimation(.easeInOut(duration: 0.2)) { selection = tab } } label: {
                        VStack(spacing: markOnTop ? 16 : 10) {
                            if markOnTop { marker(tab) }
                            HStack(spacing: 10) {
                                if let icon { Image(systemName: icon(tab)).font(.system(size: 18, weight: .light)) }
                                Text(verbatim: title(tab)).font(Theme.openSans(17, .medium)).lineLimit(1).minimumScaleFactor(0.75)
                            }
                            .foregroundStyle(selection == tab ? Theme.text : Theme.dim)
                            .frame(maxWidth: .infinity)
                                .padding(.top, markOnTop ? 0 : 8)
                            if !markOnTop { marker(tab) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == tab ? .isSelected : [])
                }
            }
            // Laid over the line above, so the mark sits on it
            .padding(.top, markOnTop ? -2 : 0)
            if !markOnTop { Hairline() }
        }
    }

    /// The chosen tab's mark, sliding from tab to tab.
    private func marker(_ tab: Tab) -> some View {
        ZStack {
            Capsule().fill(.clear).frame(height: 3)
            if selection == tab { Capsule().fill(Theme.accent).frame(height: 3).matchedGeometryEffect(id: "mark", in: mark) }
        }
    }
}
