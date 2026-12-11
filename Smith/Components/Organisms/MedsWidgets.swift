import SwiftUI
import SmithCore

/// One dose for the Meds card and sheet.
struct DoseRowModel: Identifiable, Equatable {
    let id: String
    let medication: String
    let dosage: String
    /// "8:00 PM"
    let time: String
    let isTaken: Bool
}

/// A dose to tick: a round tick box, the medicine and its dosage (struck through once taken).
struct DoseRow: View {
    let dose: DoseRowModel
    var showsTime = false
    /// Smaller, for the half-width card on Home.
    var isCompact = false
    var isEnabled = true
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            // The tick sits on the name's first line
            HStack(alignment: .top, spacing: isCompact ? 10 : 16) {
                TickCircle(isDone: dose.isTaken, size: isCompact ? 16 : 18).frame(width: isCompact ? 22 : 28, height: isCompact ? 20 : 23)
                VStack(alignment: .leading, spacing: 2) {
                    // A long name shrinks a little rather than break in the middle of a word
                    Text(verbatim: dose.medication).font(Theme.openSans(isCompact ? 15 : 17))
                        .foregroundStyle(dose.isTaken ? Theme.planSecondary : Theme.planText)
                        .strikethrough(dose.isTaken, color: Theme.planSecondary)
                        .lineLimit(2).minimumScaleFactor(0.75)
                    let detail = [dose.dosage, showsTime ? dose.time : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !detail.isEmpty { Text(verbatim: detail).font(Theme.openSans(isCompact ? 13 : 15)).foregroundStyle(Theme.planSecondary).lineLimit(1).minimumScaleFactor(0.8) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .disabled(!isEnabled)
        .accessibilityLabel("\(dose.medication), \(dose.isTaken ? "taken" : "not taken")")
    }
}

/// Meds on Home: the doses still to come as a checklist, each with its time, up to five; past that
/// a link opens the whole day's doses in place (taken ones struck through), and folds them back.
struct MedsWidget: View {
    /// The doses still to come, first to last (with any ticked at the first of those times).
    let upcoming: [DoseRowModel]
    /// Every dose today, in time order.
    let allToday: [DoseRowModel]
    var canTick = true
    let onToggle: (String) -> Void
    @Environment(\.isCompactWidget) private var isCompact
    @State private var showsAll = false
    /// How many show before "See all".
    private let shown = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: "Meds") { widgetSymbol("pills") }
            let rows = showsAll ? allToday : Array(upcoming.prefix(shown))
            if allToday.isEmpty {
                SmithText("No doses today.", .widgetDetail).padding(.top, 16)
            } else if rows.isEmpty {
                SmithText("All of today’s doses are logged.", .widgetDetail).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
            } else {
                SmithText(showsAll ? "TODAY" : "UPCOMING", .timelineNow).padding(.top, 16)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(rows) { dose in DoseRow(dose: dose, showsTime: true, isCompact: isCompact, isEnabled: canTick) { onToggle(dose.id) } }
                }
                .padding(.top, 10)
            }
            if allToday.count > min(upcoming.count, shown) || showsAll {
                Button { withAnimation(.easeInOut(duration: 0.25)) { showsAll.toggle() } } label: {
                    SmithText(showsAll ? "Show fewer" : "See all \(allToday.count)", .timelineLink)
                }
                .buttonStyle(.tap)
                .padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension DoseRowModel {
    /// A dose from the day, as it shows on Home (ticked here or in Chronicles).
    @MainActor static func of(_ dose: DayOverview.Dose, app: AppModel) -> DoseRowModel {
        DoseRowModel(id: DayTicker.doseKey(dose), medication: dose.medication, dosage: dose.dosage,
                     time: DayPlan.clock(dose.time), isTaken: app.ticker.isTaken(dose))
    }
}
