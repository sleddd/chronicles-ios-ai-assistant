import SwiftUI
import SmithCore

// The pieces Finance's tabs share, in Chronicles' layout: a panel with its heading and an action
// across from it, a row of figure boxes (four across on a wide screen, two on a phone), a money
// field with its "$", a row's "…" menu, and a thin bar for how far something has got.

/// What a finance figure is: plain, good (the accent), or a warning (red).
enum FinanceTone { case plain, good, warning
    var color: Color {
        switch self { case .plain: Theme.planText; case .good: Theme.planAccent; case .warning: PlanColors.late }
    }
}

/// A panel: its heading, an action across from it, and what's in it.
struct FinancePanel<Content: View>: View {
    let title: String
    var trailing: AnyView? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title).font(Theme.workSans(20)).foregroundStyle(Theme.planText).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                Spacer(minLength: Theme.Space.medium)
                trailing
            }
            .padding(.bottom, Theme.Space.small)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider).frame(height: 0.5) }
            content
        }
        .padding(Theme.Space.extraLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline))
    }
}

/// A word-like button across from a heading ("Update", "Set income").
struct FinanceTextAction: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action).buttonStyle(.tap).font(Theme.openSans(14, .medium)).foregroundStyle(Theme.planAccent)
    }
}

/// One figure: its label, the amount big and thin, and a line under it.
struct FinanceStat: Identifiable {
    let label: String
    let cents: Int
    var sub: String = ""
    var tone = FinanceTone.plain
    var id: String { label }
}

/// Figures in boxes: four across on a wide screen, two on a phone.
struct FinanceStatRow: View {
    let stats: [FinanceStat]
    let isWide: Bool

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Space.medium, alignment: .topLeading), count: isWide ? max(1, stats.count) : 2)
        LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.medium) {
            ForEach(stats) { stat in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: stat.label.uppercased()).font(Theme.openSans(11, .semibold)).tracking(0.6).foregroundStyle(Theme.planSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(verbatim: Finance.money(stat.cents)).font(Theme.workSans(isWide ? 30 : 24, .light)).foregroundStyle(stat.tone.color)
                        .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
                    if !stat.sub.isEmpty {
                        Text(verbatim: stat.sub).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(Theme.Space.large)
                .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A money field: "$" and the figure, as many places as typed.
struct MoneyField: View {
    let label: String
    @Binding var text: String
    var prompt = "0.00"

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: "$").font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary)
            TextField(label, text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Theme.dim))
                .textFieldStyle(.plain).font(Theme.openSans(16)).focusEffectDisabled().monospacedDigit()
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .accessibilityLabel(label)
        }
        .fieldSurface()
    }
}

/// A plain text field in a field's box.
struct FinanceTextField: View {
    let label: String
    @Binding var text: String
    var prompt = ""

    var body: some View {
        TextField(label, text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Theme.dim))
            .textFieldStyle(.plain).font(Theme.openSans(16)).focusEffectDisabled()
            .accessibilityLabel(label)
            .fieldSurface()
    }
}

/// A row's "…": its other actions.
struct FinanceRowMenu<Items: View>: View {
    let label: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.planSecondary)
                .frame(width: 34, height: 34).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(label)
    }
}

/// A small outlined button in a row ("Mark paid").
struct FinanceRowButton: View {
    let title: String
    var isFilled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(Theme.openSans(13, .semibold)).lineLimit(1)
                .foregroundStyle(isFilled ? Theme.planButtonText : Theme.planAccent)
                .padding(.horizontal, 12).frame(height: 30)
                .background(isFilled ? Theme.planAccent : .clear, in: Capsule())
                .overlay(Capsule().stroke(Theme.planAccent.opacity(isFilled ? 0 : 0.6)))
                .contentShape(Capsule())
        }
        .buttonStyle(.tap)
        .fixedSize()
    }
}

/// How far something has got: a thin bar, in the accent (or green once it's there).
struct FinanceBar: View {
    let fraction: Double
    var isDone = false
    var isOver = false

    var body: some View {
        ProgressRule(fraction: fraction, tint: isOver ? PlanColors.late : isDone ? Color(red: 0.45, green: 0.8, blue: 0.55) : Theme.planAccent)
    }
}

/// A big total over a tab ("Saved in all"), and its New button across from it.
struct FinanceTotalHead: View {
    let label: String
    let cents: Int
    let newTitle: String
    let onNew: () -> Void

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: label.uppercased()).font(Theme.openSans(11, .semibold)).tracking(0.8).foregroundStyle(Theme.planSecondary)
                Text(verbatim: Finance.money(cents)).font(Theme.workSans(40, .thin)).foregroundStyle(Theme.planText).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            Spacer()
            PlanNewPill(title: newTitle, action: onNew)
        }
    }
}

/// A line in a fund's or debt's list: what it was, its day and note, the amount, and Remove.
struct FinanceEntryRow: View {
    let title: String
    let detail: String
    let amount: String
    var isMuted = false
    let onRemove: () -> Void
    @State private var confirms = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.medium) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(Theme.openSans(14)).foregroundStyle(Theme.planText)
                Text(verbatim: detail).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
            }
            Spacer()
            Text(verbatim: amount).font(Theme.openSans(14, .semibold)).foregroundStyle(isMuted ? Theme.planSecondary : Theme.planText).monospacedDigit()
            Button { confirms = true } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.planSecondary)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.tap)
            .accessibilityLabel("Remove \(title) \(amount)")
            .confirmationDialog("Remove this line?", isPresented: $confirms) {
                Button("Remove", role: .destructive, action: onRemove)
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider.opacity(0.6)).frame(height: 0.5) }
    }
}

/// A note when there's nothing yet, or a word of help.
struct FinanceNote: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
    }
}
