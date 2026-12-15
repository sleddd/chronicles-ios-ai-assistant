import SwiftUI
import Charts
import SmithCore

/// Budget & bills, for the month chosen: the current balance and this month's bills, the month's
/// income against the budget, where the money goes, each category's budget against what it
/// spent, spending logged that month, then every bill and subscription.
struct FinanceBudgetTab: View {
    let model: FinanceModel
    let isWide: Bool
    let open: (FinanceEditorItem) -> Void
    @State private var month = String(Day.key().prefix(7))

    var body: some View {
        let summary = Finance.budgetSummary(model.book, month: month)
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            PlanControls {
                PlanStepper(label: Finance.monthName(month), onBack: { month = Finance.shiftMonth(month, -1) },
                            onForward: { month = Finance.shiftMonth(month, 1) })
                PlanPill(title: "This month") { month = String(Day.key().prefix(7)) }
            }
            balancePanel
            budgetPanel(summary)
            let slices = Finance.spendingBreakdown(summary.rows)
            if !slices.isEmpty { FinanceBreakdown(slices: slices, totalCents: summary.billsCents + summary.spendingCents, isWide: isWide) }
            FinanceCategoryPanel(model: model, summary: summary, month: month, isWide: isWide, open: open)
            FinanceSpendingPanel(model: model, month: month, isWide: isWide, open: open)
            FinanceBillsPanel(model: model, month: month, isWide: isWide, open: open)
        }
    }

    // MARK: the balance

    private var balancePanel: some View {
        let today = Day.key()
        let due = Finance.billsStillDue(model.book, today: today)
        return FinancePanel(title: "Balance and bills",
                            trailing: model.book.balance == nil ? nil : AnyView(FinanceTextAction(title: "Update") { open(.balance) })) {
            if let snapshot = model.book.balance {
                let now = Finance.balanceNow(snapshot, model.book)
                let left = now.cents - due.cents
                let since = [now.payments > 0 ? "\(now.payments) \(now.payments == 1 ? "bill" : "bills") paid" : "",
                             now.purchases > 0 ? "\(now.purchases) \(now.purchases == 1 ? "purchase" : "purchases")" : ""]
                    .filter { !$0.isEmpty }.joined(separator: ", ")
                let setDay = Finance.shortDay(String(snapshot.setAt.prefix(10)), today: today)
                FinanceStatRow(stats: [
                    FinanceStat(label: "Current balance", cents: now.cents, sub: "Set \(setDay)\(since.isEmpty ? "" : " · \(since) since")",
                                tone: now.cents < 0 ? .warning : .good),
                    FinanceStat(label: "Bills paid", cents: Finance.billsPaidInMonth(model.book, month: String(today.prefix(7))), sub: "This month"),
                    FinanceStat(label: "Bills left to pay", cents: due.cents,
                                sub: due.items.isEmpty ? "Nothing else due this month"
                                    : "\(due.items.count) \(due.items.count == 1 ? "bill" : "bills") through \(Finance.shortDay(due.through, today: today))"),
                    FinanceStat(label: "Left after bills", cents: left,
                                sub: left < 0 ? "\(Finance.money(-left)) short for this month’s bills" : "Once every bill this month is paid",
                                tone: left < 0 ? .warning : .good),
                ], isWide: isWide)
            } else {
                FinanceNote(text: "What you have to spend right now, across all your accounts. Enter it once and it keeps itself current. Bills you mark paid and spending you log come off it, and you can update it whenever you check your accounts.")
                FinanceRowButton(title: "Set balance", isFilled: true) { open(.balance) }
            }
        }
    }

    // MARK: the budget

    private func budgetPanel(_ summary: Finance.BudgetSummary) -> some View {
        let income = model.book.incomeCents
        let surplus = income.map { $0 - summary.plannedCents }
        let budgetedCount = summary.rows.filter { $0.plannedCents > 0 }.count
        return FinancePanel(title: "Budget", trailing: AnyView(FinanceTextAction(title: income == nil ? "Set income" : "Update income") { open(.income) })) {
            FinanceStatRow(stats: [
                FinanceStat(label: "Income", cents: income ?? 0, sub: income == nil ? "Set what you expect a month" : "Expected a month"),
                FinanceStat(label: "Budgeted", cents: summary.plannedCents, sub: "Across \(budgetedCount) \(budgetedCount == 1 ? "category" : "categories")"),
                surplus.map { surplus in
                    FinanceStat(label: surplus < 0 ? "Shortfall" : "Surplus", cents: abs(surplus),
                                sub: surplus < 0 ? "Budgeted beyond your income" : "Income not yet budgeted", tone: surplus < 0 ? .warning : .good)
                } ?? FinanceStat(label: "Surplus or shortfall", cents: 0, sub: "Set your income to see it"),
                FinanceStat(label: "Bills this month", cents: summary.billsCents, sub: "Due in \(Finance.monthName(month))"),
            ], isWide: isWide)
        }
    }
}

/// "Where it goes": a ring of the month's bills and spending by category, the biggest named.
private struct FinanceBreakdown: View {
    let slices: [Finance.SpendSlice]
    let totalCents: Int
    let isWide: Bool

    private static let colors: [Color] = [Theme.planAccent, Color(red: 0.42, green: 0.72, blue: 0.86), Color(red: 0.93, green: 0.72, blue: 0.45),
                                          Color(red: 0.86, green: 0.55, blue: 0.62), Color(red: 0.62, green: 0.65, blue: 0.72)]

    var body: some View {
        FinancePanel(title: "Where it goes (includes logged spending)") {
            let layout = isWide ? AnyLayout(HStackLayout(alignment: .center, spacing: Theme.Space.extraLarge))
                                : AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.large))
            layout {
                Chart(Array(slices.enumerated()), id: \.element.key) { index, slice in
                    SectorMark(angle: .value("Amount", slice.cents), innerRadius: .ratio(0.68), angularInset: 1.5)
                        .foregroundStyle(Self.colors[index % Self.colors.count])
                }
                .chartLegend(.hidden)
                .frame(width: 180, height: 180)
                .overlay {
                    VStack(spacing: 2) {
                        Text(verbatim: Finance.money(totalCents)).font(Theme.workSans(18, .light)).foregroundStyle(Theme.planText).monospacedDigit()
                        Text("this month").font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                    }
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(slices.enumerated()), id: \.element.key) { index, slice in
                        HStack(spacing: 10) {
                            Circle().fill(Self.colors[index % Self.colors.count]).frame(width: 9, height: 9)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: slice.name).font(Theme.openSans(14)).foregroundStyle(Theme.planText)
                                if !slice.parts.isEmpty {
                                    Text(verbatim: slice.parts.map(\.name).joined(separator: ", ")).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary).lineLimit(2)
                                }
                            }
                            Spacer(minLength: 8)
                            Text(verbatim: "\(Int((slice.share * 100).rounded()))%").font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary).monospacedDigit()
                            Text(verbatim: Finance.money(slice.cents)).font(Theme.openSans(14, .medium)).foregroundStyle(Theme.planText).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// By category: each category's budget against what it spent (its bills due and the spending
/// logged, as one figure) and what's left. The budgeted amount opens to change; the categories
/// themselves are managed in their own sheet.
private struct FinanceCategoryPanel: View {
    let model: FinanceModel
    let summary: Finance.BudgetSummary
    let month: String
    let isWide: Bool
    let open: (FinanceEditorItem) -> Void
    @State private var isOpen = true

    var body: some View {
        FinancePanel(title: "By category", trailing: AnyView(HStack(spacing: Theme.Space.medium) {
            FinanceTextAction(title: "Manage categories") { open(.categories) }
            if !summary.rows.isEmpty {
                Button { withAnimation(.easeInOut(duration: 0.2)) { isOpen.toggle() } } label: {
                    Image(systemName: "chevron.down").rotationEffect(.degrees(isOpen ? 0 : -90)).foregroundStyle(Theme.planSecondary)
                }
                .buttonStyle(.plain).accessibilityLabel(isOpen ? "Fold the categories" : "Open the categories")
            }
        })) {
            if model.book.categories.isEmpty {
                FinanceNote(text: "Set up categories with an amount budgeted each month: start with a set, or add your own under Manage categories. Bills count in their category as soon as you add them, and spending you log fills in the rest.")
                FinanceRowButton(title: "Add starter categories", isFilled: true) { Task { await model.addStarterCategories() } }
            } else if isOpen {
                VStack(spacing: 0) {
                    if isWide { headings }
                    ForEach(summary.rows) { row($0) }
                }
            } else {
                Text(verbatim: "\(summary.rows.count) \(summary.rows.count == 1 ? "category" : "categories")").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
            }
        }
    }

    private var headings: some View {
        HStack {
            Text("CATEGORY").frame(maxWidth: .infinity, alignment: .leading)
            Text("BUDGETED").frame(width: 120, alignment: .leading)
            Text("SPENT").frame(width: 120, alignment: .leading)
            Text("LEFT").frame(width: 120, alignment: .leading)
        }
        .font(Theme.openSans(11, .semibold)).tracking(0.6).foregroundStyle(Theme.planSecondary)
        .padding(.vertical, 8)
    }

    private func row(_ row: Finance.BudgetRow) -> some View {
        let category = model.book.categories.first { $0.id == row.categoryID }
        let over = row.leftCents < 0
        let fraction = row.plannedCents > 0 ? Double(row.usedCents) / Double(row.plannedCents) : 0
        let budgeted = Button { if category != nil { open(.categoryBudget(row.categoryID)) } } label: {
            HStack(spacing: 4) {
                Text(verbatim: category == nil ? "—" : Finance.money(row.plannedCents)).foregroundStyle(Theme.planText)
                if category != nil { Image(systemName: "pencil").font(.system(size: 10)).foregroundStyle(Theme.planSecondary) }
            }
        }
        .buttonStyle(.plain).disabled(category == nil)
        .accessibilityLabel("\(row.name) budgeted \(Finance.money(row.plannedCents)) a month")
        let spent = Text(verbatim: Finance.money(row.usedCents)).foregroundStyle(row.usedCents > 0 ? Theme.planText : Theme.planSecondary)
        let left = Text(verbatim: over ? "\(Finance.money(-row.leftCents)) over" : Finance.money(row.leftCents))
            .foregroundStyle(over ? PlanColors.late : row.leftCents > 0 ? Theme.planAccent : Theme.planSecondary)
        return VStack(alignment: .leading, spacing: 6) {
            if isWide {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: row.name).foregroundStyle(category?.archived == true ? Theme.planSecondary : Theme.planText)
                        if row.plannedCents > 0 { FinanceBar(fraction: fraction, isOver: over).frame(maxWidth: 220) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    budgeted.frame(width: 120, alignment: .leading)
                    spent.frame(width: 120, alignment: .leading)
                    left.frame(width: 120, alignment: .leading)
                }
            } else {
                HStack {
                    Text(verbatim: row.name).foregroundStyle(Theme.planText)
                    Spacer()
                    left
                }
                if row.plannedCents > 0 { FinanceBar(fraction: fraction, isOver: over) }
                HStack(spacing: 6) {
                    spent; Text("spent of").foregroundStyle(Theme.planSecondary); budgeted
                }
                .font(Theme.openSans(12))
            }
        }
        .font(Theme.openSans(14)).monospacedDigit()
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider.opacity(0.6)).frame(height: 0.5) }
    }
}

/// Log spending: a line to add (what, amount, day, category), then the month's lines, newest first
/// (or by category, or biggest first). A line opens to change or remove.
private struct FinanceSpendingPanel: View {
    enum Sort: String, CaseIterable, Hashable { case newest, category, amount
        var title: String { switch self { case .newest: "Newest"; case .category: "Category"; case .amount: "Amount" } }
    }

    let model: FinanceModel
    let month: String
    let isWide: Bool
    let open: (FinanceEditorItem) -> Void
    @State private var what = ""
    @State private var amount = ""
    @State private var date = Date()
    @State private var categoryID = ""
    @State private var sort = Sort.newest
    @State private var isOpen = true

    var body: some View {
        let lines = sorted(model.book.expenses.filter { $0.date.prefix(7) == month })
        let total = lines.reduce(0) { $0 + $1.amountCents }
        let cents = Finance.parseMoney(amount)
        let valid = !what.trimmingCharacters(in: .whitespaces).isEmpty && (cents ?? 0) > 0
        FinancePanel(title: "Log spending", trailing: lines.isEmpty ? nil : AnyView(
            Text(verbatim: "\(Finance.monthName(month)) · \(Finance.money(total))").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary))) {
            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                SpendingFields(model: model, what: $what, amount: $amount, date: $date, categoryID: $categoryID)
                HStack {
                    Spacer()
                    FinanceRowButton(title: "Add", isFilled: true) {
                        guard let cents, valid else { return }
                        let expense = FinanceExpense(date: PlanDates.day(date), description: what.trimmingCharacters(in: .whitespacesAndNewlines),
                                                     amountCents: cents, categoryID: categoryID.isEmpty ? nil : categoryID)
                        Task { await model.addExpense(expense) }
                        what = ""; amount = ""
                    }
                    .disabled(!valid || !model.canChange).opacity(valid ? 1 : 0.5)
                }
            }
            .onAppear { resetDate() }
            .onChange(of: month) { resetDate() }
            if !lines.isEmpty {
                HStack {
                    Button { withAnimation(.easeInOut(duration: 0.2)) { isOpen.toggle() } } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: "Spent in \(Finance.monthName(month))").font(Theme.workSans(16)).foregroundStyle(Theme.planText)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.planSecondary)
                                .rotationEffect(.degrees(isOpen ? 0 : -90))
                            if !isOpen {
                                Text(verbatim: "\(lines.count) \(lines.count == 1 ? "line" : "lines") · \(Finance.money(total))").font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if isOpen && lines.count > 1 { PlanMenuPill(label: "Sort", choices: Sort.allCases, selection: $sort) { $0.title } }
                }
                if isOpen {
                    VStack(spacing: 0) {
                        ForEach(lines) { expense in
                            Button { open(.expense(expense.id)) } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: expense.description).font(Theme.openSans(14)).foregroundStyle(Theme.planText)
                                        Text(verbatim: "\(Finance.longDay(expense.date)) · \(model.book.categoryName(expense.categoryID) ?? "No category")")
                                            .font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
                                    }
                                    Spacer()
                                    Text(verbatim: Finance.money(expense.amountCents)).font(Theme.openSans(14, .medium)).foregroundStyle(Theme.planText).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.planSecondary)
                                }
                                .padding(.vertical, 9).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider.opacity(0.6)).frame(height: 0.5) }
                        }
                        HStack {
                            Spacer()
                            Text("Total").font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
                            Text(verbatim: Finance.money(total)).font(Theme.openSans(14, .semibold)).foregroundStyle(Theme.planText).monospacedDigit()
                        }
                        .padding(.top, 10)
                    }
                }
            }
        }
    }

    /// A new line is dated today in this month, else the month's first day.
    private func resetDate() {
        let today = Day.key()
        date = PlanDates.date(today.prefix(7) == month ? today : "\(month)-01") ?? Date()
    }

    private func sorted(_ lines: [FinanceExpense]) -> [FinanceExpense] {
        let newest = { (first: FinanceExpense, second: FinanceExpense) in
            (first.date, first.createdAt ?? "") > (second.date, second.createdAt ?? "")
        }
        switch sort {
        case .newest: return lines.sorted(by: newest)
        case .amount: return lines.sorted { $0.amountCents != $1.amountCents ? $0.amountCents > $1.amountCents : newest($0, $1) }
        case .category:
            return lines.sorted { first, second in
                let (firstName, secondName) = (model.book.categoryName(first.categoryID), model.book.categoryName(second.categoryID))
                if (firstName == nil) != (secondName == nil) { return firstName != nil }
                if firstName != secondName { return (firstName ?? "") < (secondName ?? "") }
                return newest(first, second)
            }
        }
    }
}

/// Bills & subscriptions: every one, what it costs, its bill for the month on screen, Mark paid,
/// and a menu for the rest (pay part, cleared at the bank, pause, cancel, edit, delete).
private struct FinanceBillsPanel: View {
    enum Show: String, CaseIterable, Hashable { case all, unpaid, paid, subscriptions, paused, cancelled
        var title: String { rawValue.capitalized }
    }
    enum Sort: String, CaseIterable, Hashable { case due, name, amount
        var title: String { switch self { case .due: "Due date"; case .name: "Name"; case .amount: "Amount" } }
    }

    let model: FinanceModel
    let month: String
    let isWide: Bool
    let open: (FinanceEditorItem) -> Void
    @State private var show = Show.all
    @State private var sort = Sort.due
    @State private var categoryID = "all"
    @State private var deleting: FinanceBill?

    var body: some View {
        let today = Day.key()
        let rows = rows(today: today)
        FinancePanel(title: "Bills & subscriptions", trailing: AnyView(PlanNewPill(title: "Add bill") { open(.bill(nil)) })) {
            PlanControls {
                PlanMenuPill(label: "Show", choices: Show.allCases, selection: $show) { $0.title }
                PlanMenuPill(label: "Category", choices: ["all"] + model.book.sortedCategories.filter { !$0.archived || $0.id == categoryID }.map(\.id) + ["none"],
                             selection: $categoryID) { id in
                    id == "all" ? "All" : id == "none" ? "No category" : model.book.categoryName(id) ?? "—"
                }
                PlanMenuPill(label: "Sort", choices: Sort.allCases, selection: $sort) { $0.title }
            }
            if (show != .all || categoryID != "all") && !rows.isEmpty { totalLine(rows) }
            if rows.isEmpty {
                FinanceNote(text: model.book.bills.isEmpty
                            ? "List your rent, utilities, phone, insurance and subscriptions here. They count in your budget right away; mark each one paid when you pay it."
                            : show == .unpaid ? "Nothing left to pay this month." : show == .paid ? "No bills paid this month yet." : "Nothing here for this filter.")
            } else {
                VStack(spacing: 0) { ForEach(rows, id: \.bill.id) { billRow($0.bill, $0.state, today: today) } }
            }
        }
        .confirmationDialog("Delete \(deleting?.name ?? "this bill")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { Task { await model.deleteBill(deleting.id) } }; deleting = nil }
        } message: { Text("Chronicles keeps a copy you can put back from its list of the AI app's changes.") }
    }

    private func rows(today: String) -> [(bill: FinanceBill, state: Finance.MonthState)] {
        typealias Row = (bill: FinanceBill, state: Finance.MonthState)
        let all: [Row] = model.book.bills.map { (bill: $0, state: Finance.monthState($0, month: month, today: today)) }
        let shown: [Row] = all.filter { (row: Row) -> Bool in
            let (bill, state) = (row.bill, row.state)
            if categoryID == "none" { if bill.categoryID != nil { return false } }
            else if categoryID != "all", bill.categoryID != categoryID { return false }
            switch show {
            case .unpaid: if case .unpaid = state { return bill.status == .active } else { return false }
            case .paid: if case .paid = state { return true } else { return false }
            case .subscriptions: return bill.kind == .subscription && bill.status != .cancelled
            case .paused: return bill.status == .paused
            case .cancelled: return bill.status == .cancelled
            case .all: return bill.status != .cancelled
            }
        }
        switch sort {
        case .name: return shown.sorted { (first: Row, second: Row) in first.bill.name.localizedCompare(second.bill.name) == .orderedAscending }
        case .amount: return shown.sorted { (first: Row, second: Row) in (second.bill.amountCents, first.bill.name) < (first.bill.amountCents, second.bill.name) }
        case .due: return shown.sorted { (first: Row, second: Row) in (first.state.due ?? "9999", first.bill.name) < (second.state.due ?? "9999", second.bill.name) }
        }
    }

    /// "Total unpaid · Groceries  $412.00", over what the filters show.
    private func totalLine(_ rows: [(bill: FinanceBill, state: Finance.MonthState)]) -> some View {
        var paid = 0, unpaid = 0
        for (bill, state) in rows {
            switch state {
            case .paid(let due, _): paid += Finance.paidToward(bill, due)
            case .unpaid(_, let paidCents, let leftCents): paid += paidCents; if bill.status == .active { unpaid += leftCents }
            case .none: break
            }
        }
        let categoryLabel = categoryID == "all" ? "" : categoryID == "none" ? "No category" : model.book.categoryName(categoryID) ?? ""
        let showLabel = show == .all ? "" : show.title.lowercased()
        let label = (["Total"] + [[showLabel, categoryLabel].filter { !$0.isEmpty }.joined(separator: " · ")]).filter { !$0.isEmpty }.joined(separator: " ")
        let cents = show == .paid ? paid : show == .unpaid ? unpaid : rows.reduce(0) { $0 + $1.bill.amountCents }
        return HStack {
            Spacer()
            Text(verbatim: label).font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
            Text(verbatim: Finance.money(cents)).font(Theme.openSans(15, .semibold)).foregroundStyle(Theme.planText).monospacedDigit()
        }
    }

    @ViewBuilder private func billRow(_ bill: FinanceBill, _ state: Finance.MonthState, today: String) -> some View {
        let counts = Finance.counts(bill)
        let nameBlock = VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: bill.name).font(Theme.openSans(15)).foregroundStyle(counts ? Theme.planText : Theme.planSecondary)
                if bill.status == .paused { tag("Paused") }
                if bill.status == .cancelled { tag("Cancelled\(bill.cancelledOn.map { " \(Finance.longDay($0))" } ?? "")") }
            }
            Text(verbatim: (bill.kind == .subscription ? "Subscription" : "Bill") + (model.book.categoryName(bill.categoryID).map { " · \($0)" } ?? ""))
                .font(Theme.openSans(12)).foregroundStyle(Theme.planSecondary)
        }
        let amount = HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(verbatim: Finance.money(bill.amountCents)).font(Theme.openSans(15, .medium)).strikethrough(!counts)
            Text(verbatim: Finance.periodSuffix(bill.frequency)).font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
        }
        .foregroundStyle(counts ? Theme.planText : Theme.planSecondary).monospacedDigit()
        let actions = HStack(spacing: 4) {
            if let primary = primaryAction(bill, state, today: today) { FinanceRowButton(title: primary.title, action: primary.run) }
            FinanceRowMenu(label: "More actions for \(bill.name)") { menu(bill, state, today: today) }
        }
        Group {
            if isWide {
                HStack(spacing: Theme.Space.medium) {
                    nameBlock.frame(maxWidth: .infinity, alignment: .leading)
                    amount.frame(width: 140, alignment: .leading)
                    dueCell(bill, state, today: today).frame(width: 190, alignment: .leading)
                    actions.frame(width: 150, alignment: .trailing)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) { nameBlock; Spacer(minLength: 8); amount }
                    HStack { dueCell(bill, state, today: today); Spacer(minLength: 8); actions }
                }
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { open(.bill(bill.id)) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider.opacity(0.6)).frame(height: 0.5) }
    }

    private func tag(_ text: String) -> some View {
        Text(verbatim: text).font(Theme.openSans(10, .semibold)).foregroundStyle(Theme.planSecondary)
            .padding(.horizontal, 6).padding(.vertical, 2).background(Color.white.opacity(0.06), in: Capsule())
    }

    /// When it's due, for the month on screen.
    @ViewBuilder private func dueCell(_ bill: FinanceBill, _ state: Finance.MonthState, today: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let due = state.due {
                let short = Finance.shortDay(due, today: today)
                let days = Day.daysBetween(today, due)
                switch state {
                case .paid(_, let payment):
                    Text(verbatim: short).foregroundStyle(Theme.planText)
                    Text(verbatim: "Paid \(Finance.shortDay(payment.paidOn, today: today))\(Finance.isDueCleared(bill, due) ? " · Cleared" : "")")
                        .font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                case .unpaid(_, let paidCents, let leftCents):
                    if days < 0 { badge("Overdue · \(short)", tint: PlanColors.late) }
                    else if days == 0 { badge("Due today", tint: Theme.amber) }
                    else if days == 1 { badge("Due tomorrow", tint: Theme.amber) }
                    else { Text(verbatim: short).foregroundStyle(Theme.planText) }
                    if paidCents > 0 {
                        Text(verbatim: "\(Finance.money(paidCents)) paid · \(Finance.money(leftCents)) left").font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                    }
                case .none:
                    if days < 0 { badge("Overdue · \(short)", tint: PlanColors.late) }
                    else { Text(verbatim: "Next due \(short)").foregroundStyle(Theme.planText) }
                    if let last = Finance.latestPayment(bill), Day.daysBetween(last.paidOn, today) <= Finance.recentPaymentDays {
                        Text(verbatim: "\(Finance.shortDay(last.forDue, today: today)) bill paid \(Finance.shortDay(last.paidOn, today: today))")
                            .font(Theme.openSans(11)).foregroundStyle(Theme.planSecondary)
                    }
                }
            } else {
                Text(verbatim: counts(bill) ? "Paid" : "—").foregroundStyle(Theme.planSecondary)
            }
        }
        .font(Theme.openSans(13))
    }

    private func counts(_ bill: FinanceBill) -> Bool { Finance.counts(bill) }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(verbatim: text).font(Theme.openSans(12, .semibold)).foregroundStyle(tint)
            .padding(.horizontal, 8).padding(.vertical, 3).background(tint.opacity(0.14), in: Capsule())
    }

    /// The one action up front: Undo paid on this month's paid bill, Mark paid on one to pay, or
    /// on one coming up within a week.
    private func primaryAction(_ bill: FinanceBill, _ state: Finance.MonthState, today: String) -> (title: String, run: () -> Void)? {
        switch state {
        case .paid(let due, _): return ("Undo paid", { undo(bill, due) })
        case .unpaid(let due, _, _): return ("Mark paid", { markPaid(bill, due, today: today) })
        case .none(let due):
            guard let due, Day.daysBetween(today, due) <= Finance.dueSoonDays else { return nil }
            return ("Mark paid", { markPaid(bill, due, today: today) })
        }
    }

    @ViewBuilder private func menu(_ bill: FinanceBill, _ state: Finance.MonthState, today: String) -> some View {
        Button("Edit", systemImage: "pencil") { open(.bill(bill.id)) }
        if case .paid(let due, _) = state {
            if Finance.isDueCleared(bill, due) {
                Button("Not cleared yet") { Task { await model.updateBill(bill.id) { $0 = Finance.setDueCleared($0, due, on: nil) } } }
            } else {
                Button("Mark cleared at bank") { Task { await model.updateBill(bill.id) { $0 = Finance.setDueCleared($0, due, on: today) } } }
            }
        }
        let partDue: String? = { if case .paid = state { return nil }; return state.due }()
        if let partDue, !Finance.isDuePaid(bill, partDue) {
            Button("Pay part of the \(Finance.shortDay(partDue, today: today)) bill") { open(.payPart(billID: bill.id, due: partDue)) }
            if let lastPart = bill.payments.filter({ $0.forDue == partDue && $0.partial }).max(by: { ($0.paidAt ?? $0.paidOn) < ($1.paidAt ?? $1.paidOn) }) {
                Button("Undo the \(Finance.money(lastPart.amountCents)) part payment") { undo(bill, partDue) }
            }
        }
        if case .none(let due) = state, let due, primaryAction(bill, state, today: today) == nil {
            Button("Mark paid early (due \(Finance.longDay(due)))") { markPaid(bill, due, today: today) }
        }
        if let paid = Finance.latestPayment(bill), state != .paid(due: paid.forDue, payment: paid) {
            Button("Undo the \(Finance.shortDay(paid.forDue, today: today)) payment") { undo(bill, paid.forDue) }
        }
        Divider()
        switch bill.status {
        case .active: Button("Pause") { setStatus(bill, .paused, today: today) }
        case .paused: Button("Resume") { setStatus(bill, .active, today: today) }
        case .cancelled: EmptyView()
        }
        if bill.status == .cancelled { Button("Reactivate") { setStatus(bill, .active, today: today) } }
        else { Button("Mark cancelled") { setStatus(bill, .cancelled, today: today) } }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = bill }
    }

    private func markPaid(_ bill: FinanceBill, _ due: String, today: String) {
        // One payment id and moment, the same here and in Chronicles
        let (paymentID, paidAt) = (UUID().uuidString.lowercased(), BalanceSnapshot.now())
        Task { await model.updateBill(bill.id) { $0 = Finance.markPaid($0, forDue: due, today: today, id: paymentID, paidAt: paidAt) } }
    }

    private func undo(_ bill: FinanceBill, _ due: String) {
        Task { await model.updateBill(bill.id) { $0 = Finance.undoPayment($0, forDue: due) } }
    }

    private func setStatus(_ bill: FinanceBill, _ status: FinanceBill.Status, today: String) {
        Task { await model.updateBill(bill.id) { $0.status = status; $0.cancelledOn = status == .cancelled ? today : nil } }
    }
}
