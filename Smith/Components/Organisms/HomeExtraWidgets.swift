import SwiftUI
import SmithCore

/// One routine session today, for the Exercise widget.
struct ExerciseRowModel: Identifiable, Equatable {
    let id: String
    let name: String
    /// "7:00 AM · 30 min"
    let detail: String
    let isDone: Bool
}

/// Exercise on Home: today's routine sessions, each to tick off as done (logged in Chronicles).
/// After the first four, a link opens the rest in place, as on Today's Plan.
struct ExerciseWidget: View {
    let sessions: [ExerciseRowModel]
    var canTick = true
    let onToggle: (String) -> Void
    let onOpen: () -> Void
    @State private var showsAll = false
    /// How many show before "See all".
    private let shown = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: "Exercise") { widgetSymbol("figure.run") } trailing: {
                WidgetHeaderNote(text: "\(sessions.filter(\.isDone).count)/\(sessions.count)", chevron: "chevron.right", action: onOpen)
            }
            if sessions.isEmpty { SmithText("Nothing planned today.", .widgetDetail).padding(.top, 18) }
            DividedRows(rowPadding: 12) {
                ForEach(showsAll ? sessions : Array(sessions.prefix(shown))) { session in
                    Button { onToggle(session.id) } label: {
                        HStack(alignment: .top, spacing: 24) {
                            TickCircle(isDone: session.isDone).frame(width: 32, height: 23)
                            VStack(alignment: .leading, spacing: 2) {
                                SmithText(session.name, .focusTitle, color: session.isDone ? Theme.planSecondary : Theme.planText)
                                    .strikethrough(session.isDone, color: Theme.planSecondary).lineLimit(2)
                                SmithText(session.detail, .widgetDetail)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.tap).disabled(!canTick)
                }
            }
            .padding(.top, 4)
            if sessions.count > shown {
                Button { withAnimation(.easeInOut(duration: 0.25)) { showsAll.toggle() } } label: {
                    SmithText(showsAll ? "Show fewer" : "See all \(sessions.count)", .timelineLink)
                }
                .buttonStyle(.tap)
                .padding(.top, 14)
            }
        }
    }
}

/// Menu on Home: the meals planned in the weekly menu for today, else the next day that has any.
struct MenuWidget: View {
    /// "Today", "Tomorrow" or "Fri, Dec 12"; nil when nothing is planned.
    let dayTitle: String?
    let meals: [PlannedMeal]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: "Menu") { widgetSymbol("fork.knife") } trailing: {
                if let dayTitle { SmithText(dayTitle, .widgetNote).lineLimit(1).fixedSize() }
            }
            if meals.isEmpty { SmithText("No meals planned this week.", .widgetDetail).padding(.top, 18) }
            DividedRows(rowPadding: 12) {
                ForEach(Array(meals.enumerated()), id: \.offset) { _, meal in
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        SmithText(meal.slotTitle.uppercased(), .timelineNow).frame(width: 92, alignment: .leading)
                        SmithText(meal.name, .focusTitle).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.top, 4)
        }
    }
}

/// A widget header's lavender line icon.
func widgetSymbol(_ name: String) -> some View {
    Image(systemName: name).font(.system(size: 26, weight: .light)).foregroundStyle(Theme.planAccent).accessibilityHidden(true)
}

/// The quote of the day on Home, as Chronicles' daily quote widget: the quote in thin italic type,
/// a step back from full white, "~ Author" in grey under it, and ‹ › in the bottom-right corner to
/// step to the quotes before and after.
struct QuoteWidget: View {
    let quote: DailyThought.Quote
    let onStep: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "“\(quote.text)”")
                .font(Theme.workSans(20, .light)).foregroundStyle(Theme.planText.opacity(0.72))
                .lineSpacing(20 * 0.3)
                .fixedSize(horizontal: false, vertical: true)
                .slanted()
            HStack(alignment: .top, spacing: 16) {
                if !quote.author.isEmpty {
                    Text(verbatim: "~ \(quote.author)").font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
                        .padding(.top, 10)
                }
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    arrow("chevron.left", label: "Previous quote") { onStep(-1) }
                    arrow("chevron.right", label: "Next quote") { onStep(1) }
                }
                .padding(.top, 30).padding(.trailing, -10).padding(.bottom, -8)
            }
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Daily quote")
    }

    private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.planSecondary)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityLabel(label)
    }
}
