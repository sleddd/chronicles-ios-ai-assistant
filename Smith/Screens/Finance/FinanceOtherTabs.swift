import SwiftUI
import SmithCore

// Finance's other four views, as Chronicles has them: Reports (bill payments searched by name,
// type, category and period), Goals (a target and how far it has got), Savings (funds, with what
// was added and taken out) and Debts (what's owed, payments logged, and the plan to pay it off).

// MARK: Reports

struct FinanceReportsTab: View {
    let model: FinanceModel
    let isWide: Bool
    @State private var query = ""
    @State private var kind = "all"
    @State private var categoryID = "all"
    @State private var period = Finance.ReportPeriod.thisYear
    @State private var customFrom = PlanDates.date("\(Day.key().prefix(4))-01-01") ?? Date()
    @State private var customTo = Date()

    var body: some View {
        let today = Day.key()
        let range = period == .custom
            ? (min(PlanDates.day(customFrom), PlanDates.day(customTo)), max(PlanDates.day(customFrom), PlanDates.day(customTo)))
            : Finance.periodRange(period, today: today)
        let records = Finance.paymentRecords(model.book.bills)
        let matches = Finance.filter(records, Finance.ReportFilter(query: query, kind: kind == "all" ? nil : FinanceBill.Kind(rawValue: kind),
                                                                   categoryID: categoryID == "all" ? nil : categoryID, start: range.0, end: range.1))
        let summary = Finance.reportSummary(matches, start: range.0, end: range.1)
        let average = Finance.averagePerMonth(summary.byMonth, today: today)
        let subscriptions = matches.filter { $0.kind == .subscription }
        let subscriptionCount = Set(subscriptions.map(\.billID)).count
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            filters
            FinanceStatRow(stats: [
                FinanceStat(label: "Total paid", cents: summary.totalCents, sub: "\(Finance.longDay(range.0)) – \(Finance.longDay(range.1))"),
                FinanceStat(label: "Average a month", cents: average.averageCents,
                            sub: average.months > 0 ? "Over \(average.months) month\(average.months == 1 ? "" : "s") so far" : "No payments yet"),
                FinanceStat(label: "Biggest bill", cents: summary.byBill.first?.totalCents ?? 0, sub: summary.byBill.first?.name ?? "—"),
                FinanceStat(label: "On subscriptions", cents: subscriptions.reduce(0) { $0 + $1.amountCents },
                            sub: "\(subscriptionCount) subscription\(subscriptionCount == 1 ? "" : "s")"),
            ], isWide: isWide)
            if records.isEmpty {
                FinanceNote(text: "Nothing paid yet. Use Mark paid on Budget, and your payments show up here.")
            } else {
                byBill(summary, today: today)
                byMonth(summary)
                everyPayment(matches)
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.planSecondary)
                TextField("Search bills", text: $query, prompt: Text("Search bills, like rent").foregroundStyle(Theme.dim))
                    .textFieldStyle(.plain).font(Theme.openSans(15)).focusEffectDisabled()
            }
            .padding(.horizontal, 14).frame(height: 38)
            .background(Color.white.opacity(0.05), in: Capsule()).overlay(Capsule().stroke(Theme.hairline))
            PlanControls {
                PlanMenuPill(label: "Type", choices: ["all", "bill", "subscription"], selection: $kind) {
                    $0 == "all" ? "All types" : $0 == "bill" ? "Bills" : "Subscriptions"
                }
                PlanMenuPill(label: "Category", choices: ["all"] + model.book.sortedCategories.map(\.id) + [Finance.uncategorized], selection: $categoryID) { id in
                    id == "all" ? "All" : id == Finance.uncategorized ? "No category" : model.book.categoryName(id) ?? "—"
                }
                PlanMenuPill(label: "Period", choices: Finance.ReportPeriod.allCases, selection: $period) { $0.label }
            }
            if period == .custom {
                HStack {
                    DatePicker("From", selection: $customFrom, displayedComponents: .date).datePickerStyle(.compact).fixedSize()
                    DatePicker("To", selection: $customTo, displayedComponents: .date).datePickerStyle(.compact).fixedSize()
                }
                .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
            }
        }
    }

    private func byBill(_ summary: Finance.ReportSummary, today: String) -> some View {
        FinancePanel(title: "By bill") {
            if summary.byBill.isEmpty { FinanceNote(text: "No payments match these filters.") }
            VStack(spacing: 0) {
                ForEach(summary.byBill) { total in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.medium) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: total.name).foregroundStyle(Theme.planText)
                            Text(verbatim: [total.kind == .subscription ? "Subscription" : "Bill", isWide ? nil : model.book.categoryName(total.categoryID)]
                                .compactMap { $0 }.joined(separator: " · ")).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if isWide {
                            Text(verbatim: model.book.categoryName(total.categoryID) ?? "—").foregroundStyle(Theme.planSecondary).frame(width: 140, alignment: .leading)
                            Text(verbatim: "\(total.count)").foregroundStyle(Theme.planSecondary).frame(width: 60, alignment: .leading)
                            Text(verbatim: Finance.shortDay(total.lastPaid, today: today)).foregroundStyle(Theme.planSecondary).frame(width: 110, alignment: .leading)
                        }
                        Text(verbatim: Finance.money(total.totalCents)).font(Theme.openSans(14, .semibold)).foregroundStyle(Theme.planText)
                    }
                    .font(Theme.openSans(14)).monospacedDigit()
                    .padding(.vertical, 9)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider.opacity(0.6)).frame(height: 0.5) }
                }
            }
        }
    }

    private func byMonth(_ summary: Finance.ReportSummary) -> some View {
        let biggest = max(1, summary.byMonth.map(\.totalCents).max() ?? 1)
        return FinancePanel(title: "By month") {
            VStack(spacing: 0) {
                ForEach(summary.byMonth) { month in
                    HStack(spacing: Theme.Space.medium) {
                        Text(verbatim: Finance.monthName(month.month)).frame(width: isWide ? 150 : 110, alignment: .leading)
                            .foregroundStyle(month.count == 0 ? Theme.planSecondary : Theme.planText)
                        GeometryReader { proxy in
                            Capsule().fill(Theme.planAccent.opacity(0.75))
                                .frame(width: max(month.count > 0 ? 3 : 0, proxy.size.width * Double(month.totalCents) / Double(biggest)), height: 6)
                                .frame(maxHeight: .infinity, alignment: .center)
                        }
                        .frame(height: 16)
                        if isWide {
                            Text(verbatim: month.count > 0 ? "\(month.count) payment\(month.count == 1 ? "" : "s")" : "—").foregroundStyle(Theme.planSecondary)
                                .frame(width: 100, alignment: .leading)
                        }
                        Text(verbatim: month.count > 0 ? Finance.money(month.totalCents) : "—").frame(width: 100, alignment: .trailing)
                            .foregroundStyle(month.count == 0 ? Theme.planSecondary : Theme.planText)
                    }
                    .font(Theme.openSans(13)).monospacedDigit()
                    .padding(.vertical, 7)
                }
                HStack {
                    Text("Total").font(Theme.openSans(13, .semibold)).foregroundStyle(Theme.planText)
                    Spacer()
                    Text(verbatim: "\(summary.count) payment\(summary.count == 1 ? "" : "s")").font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
                    Text(verbatim: Finance.money(summary.totalCents)).font(Theme.openSans(14, .semibold)).foregroundStyle(Theme.planText).monospacedDigit()
                }
                .padding(.top, 10)
                .overlay(alignment: .top) { Rectangle().fill(Theme.planDivider).frame(height: 0.5) }
            }
        }
    }

    private func everyPayment(_ matches: [Finance.PaymentRecord]) -> some View {
        let byDay = Dictionary(grouping: matches, by: \.date).sorted { $0.key > $1.key }
        return FinancePanel(title: "Every payment") {
            if byDay.isEmpty { FinanceNote(text: "No payments match these filters.") }
            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                ForEach(byDay, id: \.key) { day, records in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: Finance.longDay(day).uppercased()).font(Theme.openSans(11, .semibold)).tracking(0.6).foregroundStyle(Theme.planSecondary)
                        ForEach(records) { record in
                            HStack {
                                Text(verbatim: record.name).foregroundStyle(Theme.planText)
                                Spacer()
                                Text(verbatim: model.book.categoryName(record.categoryID) ?? "—").foregroundStyle(Theme.planSecondary)
                                Text(verbatim: Finance.money(record.amountCents)).foregroundStyle(Theme.planText).frame(minWidth: 80, alignment: .trailing)
                            }
                            .font(Theme.openSans(14)).monospacedDigit()
                        }
                    }
                }
            }
        }
    }
}

// MARK: Goals

struct FinanceGoalsTab: View {
    let model: FinanceModel
    let isWide: Bool
    let open: (FinanceEditorItem) -> Void
    @State private var deleting: FinanceGoal?

    var body: some View {
        let rank: [FinanceGoal.Status: Int] = [.active: 0, .paused: 1, .achieved: 2]
        let goals = model.book.goals.sorted { (rank[$0.status] ?? 0, $0.targetDate ?? "9999") < (rank[$1.status] ?? 0, $1.targetDate ?? "9999") }
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            HStack { Spacer(); PlanNewPill(title: "New finance goal") { open(.goal(nil)) } }
            if goals.isEmpty {
                FinanceNote(text: "Set a target, like an emergency fund, paying off a card or a trip, and watch your progress. Link a savings fund to track it automatically.")
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Space.large, alignment: .top), count: isWide ? 2 : 1)
            LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.large) {
                ForEach(goals) { card($0) }
            }
        }
        .confirmationDialog("Delete \(deleting?.name ?? "this goal")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { Task { await model.deleteGoal(deleting.id) } }; deleting = nil }
        } message: { Text("Chronicles keeps a copy you can put back from its list of the AI app's changes.") }
    }

    private func card(_ goal: FinanceGoal) -> some View {
        let progress = Finance.goalProgress(goal, model.book)
        let percent = Int((progress.fraction * 100).rounded())
        let pot = goal.savingsPotID.flatMap { id in model.book.pots.first { $0.id == id } }
        let sub = [Finance.goalDueNote(goal.targetDate, today: Day.key()),
                   pot.map { "Tracking \($0.name)" } ?? (goal.savingsPotID != nil ? "Linked fund was deleted" : nil), goal.notes]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(verbatim: goal.name).font(Theme.workSans(18)).foregroundStyle(goal.status == .achieved ? Theme.planSecondary : Theme.planText)
                        if goal.status == .paused { tag("Paused") }
                        if goal.status == .achieved { tag("Achieved") }
                        if goal.status == .active && progress.reached { tag("Reached") }
                    }
                    if !sub.isEmpty { Text(verbatim: sub).font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary) }
                }
                Spacer()
                if goal.status != .achieved {
                    FinanceRowButton(title: "Mark achieved") { Task { await model.updateGoal(goal.id) { $0.status = .achieved } } }
                }
                FinanceRowMenu(label: "More actions for \(goal.name)") {
                    Button("Edit", systemImage: "pencil") { open(.goal(goal.id)) }
                    if goal.status == .active { Button("Pause") { Task { await model.updateGoal(goal.id) { $0.status = .paused } } } }
                    else { Button("Make active") { Task { await model.updateGoal(goal.id) { $0.status = .active } } } }
                    Button("Delete goal", systemImage: "trash", role: .destructive) { deleting = goal }
                }
            }
            FinanceBar(fraction: progress.fraction, isDone: progress.reached || goal.status == .achieved)
            HStack {
                (Text(verbatim: Finance.money(progress.currentCents)).font(Theme.openSans(14, .semibold)).foregroundStyle(Theme.planText)
                 + Text(verbatim: " of \(Finance.money(progress.targetCents))").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary))
                Spacer()
                Text(verbatim: "\(percent)%").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
            }
            .monospacedDigit()
        }
        .padding(Theme.Space.extraLarge)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline))
        .contentShape(Rectangle())
        .onTapGesture { open(.goal(goal.id)) }
    }

    private func tag(_ text: String) -> some View {
        Text(verbatim: text).font(Theme.openSans(10, .semibold)).foregroundStyle(Theme.planSecondary)
            .padding(.horizontal, 6).padding(.vertical, 2).background(Color.white.opacity(0.06), in: Capsule())
    }
}

// MARK: Savings and Debts

struct FinanceSavingsTab: View {
    let model: FinanceModel
    let isWide: Bool
    let open: (FinanceEditorItem) -> Void

    var body: some View {
        let funds = model.book.funds
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            FinanceTotalHead(label: "Saved in all", cents: funds.reduce(0) { $0 + Finance.balance($1) }, newTitle: "New fund") { open(.fund(nil)) }
            if funds.isEmpty {
                FinanceNote(text: "Make a fund for each thing you're saving for, then log what you add or take out. Goals can track a fund's balance.")
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Space.large, alignment: .top), count: isWide ? 2 : 1)
            LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.large) {
                ForEach(funds) { PotCard(model: model, pot: $0, open: open) }
            }
        }
    }
}

struct FinanceDebtsTab: View {
    let model: FinanceModel
    let isWide: Bool
    let open: (FinanceEditorItem) -> Void

    var body: some View {
        let debts = model.book.debts
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            FinanceTotalHead(label: "Owed in all", cents: debts.reduce(0) { $0 + Finance.debtOwed($1) }, newTitle: "New debt") { open(.debt(nil)) }
            if debts.isEmpty {
                FinanceNote(text: "Add each debt with what you owe on it, its interest rate and its payment, then log each payment you make toward it.")
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Space.large, alignment: .top), count: isWide ? 2 : 1)
            LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.large) {
                ForEach(debts) { PotCard(model: model, pot: $0, open: open) }
            }
        }
    }
}

/// A savings fund's card (its balance, target, what was added and taken out) or a debt's (what's
/// still owed, its plan, payments logged).
private struct PotCard: View {
    let model: FinanceModel
    let pot: SavingsPot
    let open: (FinanceEditorItem) -> Void
    @State private var amount = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var deleting = false

    var body: some View {
        let cents = Finance.parseMoney(amount)
        let valid = (cents ?? 0) > 0 && model.canChange
        VStack(alignment: .leading, spacing: Theme.Space.large) {
            HStack {
                Text(verbatim: pot.name).font(Theme.workSans(20)).foregroundStyle(Theme.planText)
                Spacer()
                FinanceRowMenu(label: "More actions for \(pot.name)") {
                    Button(pot.isDebt ? "Edit debt" : "Rename or set target", systemImage: "pencil") { open(pot.isDebt ? .debt(pot.id) : .fund(pot.id)) }
                    Button(pot.isDebt ? "Delete debt" : "Delete fund", systemImage: "trash", role: .destructive) { deleting = true }
                }
            }
            figure
            if pot.isDebt { DebtPlanFacts(debt: pot) { open(.debt(pot.id)) } }
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                HStack {
                    DatePicker("Date", selection: $date, displayedComponents: .date).labelsHidden().datePickerStyle(.compact)
                    MoneyField(label: "Amount", text: $amount)
                }
                FinanceTextField(label: "Note", text: $note, prompt: "Note (optional)")
                HStack(spacing: Theme.Space.small) {
                    if pot.isDebt {
                        FinanceRowButton(title: "Log payment", isFilled: true) { log(sign: 1) }.disabled(!valid).opacity(valid ? 1 : 0.5)
                    } else {
                        FinanceRowButton(title: "Add to fund", isFilled: true) { log(sign: 1) }.disabled(!valid).opacity(valid ? 1 : 0.5)
                        FinanceRowButton(title: "Take out") { log(sign: -1) }.disabled(!valid).opacity(valid ? 1 : 0.5)
                    }
                }
            }
            if !pot.entries.isEmpty {
                VStack(spacing: 0) {
                    ForEach(pot.entries.sorted { $0.date > $1.date }.prefix(50)) { entry in
                        let added = entry.amountCents >= 0
                        FinanceEntryRow(title: pot.isDebt ? (added ? "Paid" : "Added") : (added ? "Added" : "Took out"),
                                        detail: [Finance.longDay(entry.date), entry.note].compactMap { $0 }.joined(separator: " · "),
                                        amount: (!pot.isDebt && !added ? "−" : "") + Finance.money(abs(entry.amountCents)),
                                        isMuted: !pot.isDebt && !added) {
                            let entryID = entry.id
                            Task { await model.updatePot(pot.id) { $0.entries.removeAll { $0.id == entryID } } }
                        }
                    }
                }
            }
        }
        .padding(Theme.Space.extraLarge)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline))
        .confirmationDialog("Delete \(pot.name)?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await model.deletePot(pot.id) } }
        } message: { Text("Chronicles keeps a copy you can put back from its list of the AI app's changes.") }
    }

    /// The balance (a fund) or what's still owed (a debt), and how far it has got.
    @ViewBuilder private var figure: some View {
        if pot.isDebt {
            let owed = Finance.debtOwed(pot), start = pot.startCents ?? 0
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: Finance.money(owed)).font(Theme.workSans(32, .thin)).foregroundStyle(Theme.planText).monospacedDigit()
                    if start > 0 { Text(verbatim: owed == 0 ? "Paid off" : "of \(Finance.money(start))").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary) }
                }
                if start > 0 { FinanceBar(fraction: Finance.debtFraction(pot), isDone: owed == 0) }
            }
        } else {
            let balance = Finance.balance(pot)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: Finance.money(balance)).font(Theme.workSans(32, .thin)).foregroundStyle(Theme.planText).monospacedDigit()
                    if let target = pot.targetCents { Text(verbatim: "of \(Finance.money(target))").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary) }
                }
                if let target = pot.targetCents { FinanceBar(fraction: Double(balance) / Double(target), isDone: balance >= target) }
            }
        }
    }

    /// Added to a fund (or a payment on a debt), or taken out: one line, the same here and in Chronicles.
    private func log(sign: Int) {
        guard let cents = Finance.parseMoney(amount), cents > 0 else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = SavingsEntry(date: PlanDates.day(date), amountCents: sign * cents, note: trimmed.isEmpty ? nil : trimmed)
        Task { await model.updatePot(pot.id) { $0.entries.append(entry) } }
        amount = ""; note = ""
    }
}

/// A debt's plan under its figure: principal, rate, payment, how many and the total by the end.
private struct DebtPlanFacts: View {
    let debt: SavingsPot
    let onEdit: () -> Void

    var body: some View {
        let period = debt.paymentPeriod ?? .month
        if let plan = Finance.debtPlan(debt) {
            let columns = [GridItem(.adaptive(minimum: 130), spacing: Theme.Space.medium, alignment: .topLeading)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.medium) {
                fact("Principal", Finance.money(debt.startCents ?? 0))
                fact("Interest rate", debt.aprPct.map { "\($0.formatted())% a year" } ?? "None")
                switch plan {
                case .plan(let payment, let payments, let total, let interest):
                    fact("Payment", Finance.money(payment), sub: "a \(period.per)")
                    fact("Number of payments", "\(payments)", sub: Finance.span(payments: payments, period: period))
                    fact("Total paid at the end", Finance.money(total), sub: "\(Finance.money(interest)) of it interest")
                case .never:
                    fact("Payment", Finance.money(debt.paymentCents ?? 0), sub: "a \(period.per)")
                }
            }
            if case .never(let interest) = plan {
                SmithText("This payment doesn’t cover the \(Finance.money(interest)) of interest charged each \(period.per), so the debt would never be paid off.",
                          .detail, color: PlanColors.late)
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                FinanceNote(text: "Add the interest rate and the payment (or the number of payments) to see how long it takes and what it costs in all.")
                FinanceTextAction(title: "Add them", action: onEdit)
            }
        }
    }

    private func fact(_ label: String, _ value: String, sub: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label.uppercased()).font(Theme.openSans(10, .semibold)).tracking(0.5).foregroundStyle(Theme.planSecondary)
            Text(verbatim: value).font(Theme.openSans(15, .medium)).foregroundStyle(Theme.planText).monospacedDigit()
            if let sub { Text(verbatim: sub).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary) }
        }
    }
}
