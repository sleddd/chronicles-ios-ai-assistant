import SwiftUI
import SmithCore

extension View {
    /// Health's cards: the same surface as Home's widgets (WidgetPanel's faint light from above,
    /// its edge and soft shadow), with room inside.
    func chroniclesCard(padding: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: WidgetPanelMetrics.cornerRadius, style: .continuous)
        return self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background {
                shape
                    .fill(LinearGradient(stops: [
                        .init(color: .white.opacity(0.04), location: 0), .init(color: .white.opacity(0.018), location: 0.45),
                        .init(color: .white.opacity(0.006), location: 0.78), .init(color: .white.opacity(0.026), location: 1),
                    ], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
            }
            .overlay(shape.strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(0.09), location: 0), .init(color: .white.opacity(0.03), location: 0.4),
                .init(color: .white.opacity(0.015), location: 0.7), .init(color: .white.opacity(0.055), location: 1),
            ], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

/// Chronicles' outlined capsule button ("LOG A MEAL"): small tracked capitals in the accent.
struct OutlinePillButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(verbatim: title.uppercased()).font(Theme.openSans(12, weightValue: 600)).tracking(12 * 0.16)
                .foregroundStyle(EntryStyle.accent).padding(.horizontal, 24).frame(height: 40)
                .overlay(Capsule().strokeBorder(EntryStyle.accent, lineWidth: 1)).contentShape(Capsule())
        }
        .buttonStyle(.tap)
    }
}

/// Chronicles' day picker: ‹ the day ›, in a capsule.
struct DayNavigator: View {
    let label: String
    let canGoForward: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Button(action: onBack) {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.planText)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.tap).accessibilityLabel("Day before")
            Text(verbatim: label).font(Theme.openSans(16)).foregroundStyle(Theme.planText).frame(minWidth: 60)
            Button(action: onForward) {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium)).foregroundStyle(canGoForward ? Theme.planText : Theme.planSecondary.opacity(0.4))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.tap).disabled(!canGoForward).accessibilityLabel("Day after")
        }
        .padding(.horizontal, 6)
        .overlay(Capsule().strokeBorder(EntryStyle.borderCard, lineWidth: 1))
    }
}

/// Chronicles' header tabs: their names in a row, the chosen one marked with a line under it;
/// the row scrolls sideways when it's wider than the page.
struct UnderlineTabs<Tab: Hashable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    @Namespace private var mark

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 30) {
                ForEach(tabs, id: \.self) { tab in
                    let isChosen = selection == tab
                    Button { withAnimation(.easeInOut(duration: 0.2)) { selection = tab } } label: {
                        VStack(spacing: 10) {
                            Text(verbatim: title(tab)).font(Theme.openSans(17)).foregroundStyle(isChosen ? Theme.planText : Theme.planText.opacity(0.7)).fixedSize()
                            ZStack {
                                Capsule().fill(.clear).frame(height: 3)
                                if isChosen { Capsule().fill(Theme.planText.opacity(0.85)).frame(height: 3).matchedGeometryEffect(id: "mark", in: mark) }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }
}

/// Chronicles' joined segments (Schedule | Training | History): boxes side by side, the chosen one lit.
struct JoinedSegments<Choice: Hashable>: View {
    let choices: [Choice]
    @Binding var selection: Choice
    let title: (Choice) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(choices.enumerated()), id: \.offset) { index, choice in
                if index > 0 { Rectangle().fill(EntryStyle.borderCard).frame(width: 1) }
                Button { selection = choice } label: {
                    Text(verbatim: title(choice)).font(Theme.openSans(16)).foregroundStyle(selection == choice ? Theme.planText : Theme.planSecondary)
                        .padding(.horizontal, 20).frame(height: 44)
                        .background(selection == choice ? Color.white.opacity(0.07) : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == choice ? .isSelected : [])
            }
        }
        .fixedSize(horizontal: true, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(EntryStyle.borderCard, lineWidth: 1))
    }
}

/// One of the daily totals: its name, the day's amount over its goal, and a bar (lit when the goal's met).
struct NutrientTotalRow: View {
    let label: String
    let value: String
    let goal: String
    let fill: Double
    let met: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: label).font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                Spacer()
                Text(verbatim: value).font(Theme.workSans(32, .light)).foregroundStyle(met ? Theme.planAccent : Theme.planText)
                if !goal.isEmpty { Text(verbatim: goal).font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary) }
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(Theme.planAccent.opacity(met ? 1 : 0.8)).frame(width: max(fill > 0 ? 4 : 0, geometry.size.width * min(1, fill)))
                }
            }
            .frame(height: 5)
        }
        .padding(.vertical, 18)
    }
}

/// Protein, carbs and fat as a ring, each its share, with their grams beside it.
struct MacroDonut: View {
    let shares: [(key: String, label: String, grams: Double, percent: Int)]
    static let colors: [String: Color] = ["protein": Color(red: 0.49, green: 0.75, blue: 0.56), "carbs": Color(red: 0.45, green: 0.62, blue: 0.89),
                                          "fat": Color(red: 0.85, green: 0.69, blue: 0.43)]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            EntryLabel("Macro distribution")
            Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(shares, id: \.key) { share in
                    HStack(spacing: 10) {
                        Circle().fill(Self.colors[share.key] ?? .gray).frame(width: 12, height: 12)
                        Text(verbatim: share.label).font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                        Text(verbatim: "\(Int(share.grams.rounded())) g").font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
                    }
                }
            }
            ZStack {
                ForEach(Array(arcs.enumerated()), id: \.offset) { _, arc in
                    Circle().trim(from: arc.from, to: arc.to)
                        .stroke(Self.colors[arc.key] ?? .gray, style: StrokeStyle(lineWidth: 26, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 2) {
                    ForEach(shares, id: \.key) { share in
                        Text(verbatim: "\(share.label) \(share.percent)%").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
                    }
                }
            }
            .frame(width: 190, height: 190)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(shares.map { "\($0.label) \($0.percent) percent" }.joined(separator: ", "))
        }
    }

    private var arcs: [(key: String, from: CGFloat, to: CGFloat)] {
        var start: CGFloat = 0
        return shares.map { share in
            let end = start + CGFloat(share.percent) / 100
            defer { start = end }
            return (share.key, start, min(1, end))
        }
    }
}

/// A table as Chronicles draws one: a header row of quiet column names, rows with a line between
/// them; first column wide and left, the rest right-aligned. Scrolls sideways when wider than the page.
struct HealthTable: View {
    let columns: [String]
    let rows: [[TableCell]]
    var firstWidth: CGFloat = 260
    var columnWidth: CGFloat = 96
    var onRow: ((Int) -> Void)? = nil

    struct TableCell {
        var text: String
        var detail: String = ""
        var italic = false
        var faded = false
        var accent = false
        var bold = false
    }

    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                row(columns.map { TableCell(text: $0, faded: true) }, header: true)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                    Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
                    Button { onRow?(index) } label: { row(cells, header: false).contentShape(Rectangle()) }
                        .buttonStyle(.plain).disabled(onRow == nil)
                }
            }
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func row(_ cells: [TableCell], header: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                VStack(alignment: index == 0 ? .leading : .trailing, spacing: 4) {
                    Text(verbatim: cell.text)
                        .font(header ? Theme.openSans(15) : Theme.openSans(16, weightValue: cell.bold ? 600 : 400))
                        .italic(cell.italic)
                        .foregroundStyle(cell.accent ? Theme.planAccent : cell.faded || cell.italic ? Theme.planSecondary : Theme.planText)
                        .multilineTextAlignment(index == 0 ? .leading : .trailing)
                    if !cell.detail.isEmpty { Text(verbatim: cell.detail).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary) }
                }
                .frame(width: index == 0 ? firstWidth : columnWidth, alignment: index == 0 ? .leading : .trailing)
                .padding(.trailing, index == 0 ? 16 : 0)
            }
        }
        .padding(.vertical, header ? 12 : 16)
    }
}
