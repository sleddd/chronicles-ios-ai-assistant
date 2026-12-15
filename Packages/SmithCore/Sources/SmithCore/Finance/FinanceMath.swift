import Foundation

// Chronicles' finance rules (client/src/utils/finance.ts and financeBalance.ts), the same
// answers worked out the same way: bills' due dates and payments, the month's budget, where the
// money goes, the current balance, reports of what was paid, debt plans and goal progress.

public enum Finance {
    // MARK: money

    /// "$1,234.56", "-$12.00".
    public static func money(_ cents: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: NSNumber(value: Double(cents) / 100)) ?? "$\(Double(cents) / 100)"
    }

    /// What someone typed ("1,234.5", "$12", "-3.20") in cents; nil when it isn't money.
    public static func parseMoney(_ text: String) -> Int? {
        let cleaned = text.filter { !"$, \t\n".contains($0) }
        guard cleaned.range(of: #"^-?(\d+\.?\d{0,2}|\.\d{1,2})$"#, options: .regularExpression) != nil, let value = Double(cleaned) else { return nil }
        return Int((value * 100).rounded())
    }

    /// Cents as the plain figure in a field ("1234.50"); "" for none.
    public static func moneyField(_ cents: Int?) -> String {
        guard let cents else { return "" }
        return String(format: "%.2f", Double(cents) / 100)
    }

    // MARK: days

    private static func date(_ day: String) -> Date? {
        guard let (year, month, dayOfMonth) = Day.parse(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth))
    }

    private static func formatted(_ day: String, _ format: String) -> String {
        guard let date = date(day) else { return day }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    /// "Oct 7, 2026".
    public static func longDay(_ day: String) -> String { formatted(day, "MMM d, yyyy") }
    /// "Oct 7" this year, "Apr 1, 2027" otherwise.
    public static func shortDay(_ day: String, today: String) -> String {
        day.prefix(4) == today.prefix(4) ? formatted(day, "MMM d") : longDay(day)
    }
    /// "October 2026" for a YYYY-MM month.
    public static func monthName(_ month: String) -> String { formatted("\(month)-01", "MMMM yyyy") }

    public static func shiftMonth(_ month: String, _ count: Int) -> String {
        String(Day.addMonthsClamped("\(month)-01", count).prefix(7))
    }

    /// The month's first and last days.
    public static func monthBounds(_ month: String) -> (start: String, end: String) {
        let start = "\(month)-01"
        return (start, Day.addDays(Day.addMonthsClamped(start, 1), -1))
    }

    // MARK: bills

    /// Still counts (not paused or cancelled).
    public static func counts(_ bill: FinanceBill) -> Bool { bill.status == .active }

    public static func dueDates(_ bill: FinanceBill, from start: String, to end: String) -> [String] {
        bill.schedule.dueDates(from: start, to: end)
    }

    /// The first due date on or after `day`, or nil (a past one-off bill).
    public static func nextDueDate(_ bill: FinanceBill, from day: String) -> String? { bill.schedule.nextDue(from: day) }

    /// What it costs a month on average (0 for paused, cancelled and one-off bills).
    public static func monthlyEquivalent(_ bill: FinanceBill) -> Int {
        guard counts(bill) else { return 0 }
        let amount = Double(bill.amountCents)
        switch bill.frequency {
        case .weekly: return Int((amount * 52 / 12).rounded())
        case .biweekly: return Int((amount * 26 / 12).rounded())
        case .monthly: return bill.amountCents
        case .quarterly: return Int((amount / 3).rounded())
        case .yearly: return Int((amount / 12).rounded())
        case .once: return 0
        }
    }

    /// After its own amount: "$160.00/quarter".
    public static func periodSuffix(_ frequency: BillSchedule.Frequency) -> String {
        switch frequency {
        case .weekly: "/wk"; case .biweekly: "/2 wks"; case .monthly: "/mo"; case .quarterly: "/quarter"; case .yearly: "/yr"; case .once: " once"
        }
    }

    public static func frequencyLabel(_ frequency: BillSchedule.Frequency) -> String {
        switch frequency {
        case .monthly: "Monthly"; case .weekly: "Weekly"; case .biweekly: "Every 2 weeks"; case .quarterly: "Quarterly"; case .yearly: "Yearly"; case .once: "Once"
        }
    }
    /// The order Chronicles offers them in.
    public static let frequencies: [BillSchedule.Frequency] = [.monthly, .weekly, .biweekly, .quarterly, .yearly, .once]

    public static func paidToward(_ bill: FinanceBill, _ forDue: String) -> Int {
        bill.payments.filter { $0.forDue == forDue }.reduce(0) { $0 + $1.amountCents }
    }

    /// Paid: a full payment, or parts adding up to the bill.
    public static func isDuePaid(_ bill: FinanceBill, _ forDue: String) -> Bool {
        let toward = bill.payments.filter { $0.forDue == forDue }
        guard !toward.isEmpty else { return false }
        return toward.contains { !$0.partial } || paidToward(bill, forDue) >= bill.amountCents
    }

    public static func leftToPay(_ bill: FinanceBill, _ forDue: String) -> Int {
        isDuePaid(bill, forDue) ? 0 : max(0, bill.amountCents - paidToward(bill, forDue))
    }

    /// The latest due date that's paid.
    public static func lastPaidDue(_ bill: FinanceBill) -> String? {
        var last: String?
        for payment in bill.payments where (last == nil || payment.forDue > last!) && isDuePaid(bill, payment.forDue) { last = payment.forDue }
        return last
    }

    /// The next due date not paid: after the last paid one, or (before any payment) the next from
    /// a week ago, so a bill that just came due shows as overdue. nil when nothing is left.
    public static func nextUnpaidDue(_ bill: FinanceBill, today: String) -> String? {
        let last = lastPaidDue(bill)
        if bill.frequency == .once { return last == nil ? bill.dueDate : nil }
        if let last { return nextDueDate(bill, from: Day.addDays(last, 1)) }
        return nextDueDate(bill, from: Day.addDays(today, -7))
    }

    /// A payment for one due date: what's left of it. Unchanged when it's paid.
    public static func markPaid(_ bill: FinanceBill, forDue: String, today: String, id: String = UUID().uuidString.lowercased(),
                                paidAt: String = BalanceSnapshot.now()) -> FinanceBill {
        guard !isDuePaid(bill, forDue) else { return bill }
        var paid = bill
        paid.payments.append(BillPayment(id: id, forDue: forDue, paidOn: today, paidAt: paidAt,
                                         amountCents: max(0, bill.amountCents - paidToward(bill, forDue))))
        return paid
    }

    /// Part of one due date's bill (Pay part). Paying the rest or more pays it.
    public static func payPart(_ bill: FinanceBill, forDue: String, amountCents: Int, today: String,
                               id: String = UUID().uuidString.lowercased(), paidAt: String = BalanceSnapshot.now()) -> FinanceBill {
        guard amountCents > 0, !isDuePaid(bill, forDue) else { return bill }
        var paid = bill
        paid.payments.append(BillPayment(id: id, forDue: forDue, paidOn: today, paidAt: paidAt, amountCents: amountCents,
                                         partial: amountCents < leftToPay(bill, forDue)))
        return paid
    }

    /// Takes the latest payment toward one due date off (a part comes off one at a time).
    public static func undoPayment(_ bill: FinanceBill, forDue: String) -> FinanceBill {
        guard let latest = latestPayment(bill, forDue: forDue) else { return bill }
        var undone = bill
        if let index = undone.payments.lastIndex(where: { $0.id == latest.id && $0.forDue == forDue }) { undone.payments.remove(at: index) }
        return undone
    }

    public static func isDueCleared(_ bill: FinanceBill, _ forDue: String) -> Bool {
        let toward = bill.payments.filter { $0.forDue == forDue }
        return !toward.isEmpty && toward.allSatisfy { $0.clearedOn != nil }
    }

    /// The payments toward a due date cleared at the bank on a day, or not (nil).
    public static func setDueCleared(_ bill: FinanceBill, _ forDue: String, on day: String?) -> FinanceBill {
        var changed = bill
        for index in changed.payments.indices where changed.payments[index].forDue == forDue {
            changed.payments[index].clearedOn = day.map { changed.payments[index].clearedOn ?? $0 }
        }
        return changed
    }

    /// The most recent payment toward one due date.
    public static func latestPayment(_ bill: FinanceBill, forDue: String) -> BillPayment? {
        // The later of two at the same moment, as Chronicles picks
        bill.payments.filter { $0.forDue == forDue }.reduce(nil) { latest, payment in
            guard let latest else { return payment }
            return (payment.paidAt ?? payment.paidOn) >= (latest.paidAt ?? latest.paidOn) ? payment : latest
        }
    }

    /// The payment covering the latest paid due date.
    public static func latestPayment(_ bill: FinanceBill) -> BillPayment? {
        lastPaidDue(bill).flatMap { latestPayment(bill, forDue: $0) }
    }

    /// A bill as seen from one month on Budget & bills.
    public enum MonthState: Equatable, Sendable {
        /// Its bill for that month is paid (the last one, when it's due more than once).
        case paid(due: String, payment: BillPayment)
        /// Its first unpaid bill that month: part paid so far, and what's left.
        case unpaid(due: String, paidCents: Int, leftCents: Int)
        /// Nothing due that month; its next unpaid date from today, if any.
        case none(due: String?)

        public var due: String? {
            switch self { case .paid(let due, _), .unpaid(let due, _, _): due; case .none(let due): due }
        }
    }

    public static func monthState(_ bill: FinanceBill, month: String, today: String) -> MonthState {
        if counts(bill) {
            let bounds = monthBounds(month)
            let dues = dueDates(bill, from: bounds.start, to: bounds.end)
            if let unpaid = dues.first(where: { !isDuePaid(bill, $0) }) {
                return .unpaid(due: unpaid, paidCents: paidToward(bill, unpaid), leftCents: leftToPay(bill, unpaid))
            }
            if let due = dues.last, let payment = latestPayment(bill, forDue: due) { return .paid(due: due, payment: payment) }
        }
        return .none(due: counts(bill) ? nextUnpaidDue(bill, today: today) : nil)
    }

    /// How long after a payment a row still says which bill it covered.
    public static let recentPaymentDays = 31
    /// Within this many days a bill counts as due, for Mark paid.
    public static let dueSoonDays = 7

    /// "Repeats on the 5th of each month".
    public static func repeatNote(_ frequency: BillSchedule.Frequency, dueDate: String) -> String {
        guard date(dueDate) != nil else { return "" }
        let dayOfMonth = Int(dueDate.suffix(2)) ?? 1
        let ordinal: String = {
            let teen = (11...13).contains(dayOfMonth % 100)
            let suffix = teen ? "th" : [1: "st", 2: "nd", 3: "rd"][dayOfMonth % 10] ?? "th"
            return "\(dayOfMonth)\(suffix)"
        }()
        let weekday = formatted(dueDate, "EEEE"), monthDay = formatted(dueDate, "MMM d")
        switch frequency {
        case .monthly: return "Repeats on the \(ordinal) of each month"
        case .weekly: return "Repeats every \(weekday)"
        case .biweekly: return "Repeats every other \(weekday)"
        case .quarterly: return "Repeats every 3 months on the \(ordinal)"
        case .yearly: return "Repeats every year on \(monthDay)"
        case .once: return "Just once, on \(monthDay)"
        }
    }

    /// "$95.00 monthly · next due Nov 5 · autopay on".
    public static func summaryLine(_ bill: FinanceBill, today: String) -> String {
        let word: String = switch bill.frequency {
        case .monthly: "monthly"; case .weekly: "weekly"; case .biweekly: "every 2 weeks"; case .quarterly: "quarterly"; case .yearly: "yearly"; case .once: "once"
        }
        var parts = ["\(money(bill.amountCents)) \(word)"]
        if !bill.dueDate.isEmpty, let next = nextDueDate(bill, from: today) { parts.append("next due \(formatted(next, "MMM d"))") }
        if bill.autopay { parts.append("autopay on") }
        return parts.joined(separator: " · ")
    }

    // MARK: the budget

    /// The bucket for lines in no (or a deleted) category.
    public static let uncategorized = "__none__"

    public struct BudgetRow: Equatable, Sendable, Identifiable {
        public var categoryID: String
        public var name: String
        public var plannedCents: Int
        /// Active bills in it due this month.
        public var billsCents: Int
        /// Payments marked on those bills for this month's due dates (shown, not taken off again).
        public var paidCents: Int
        /// Spending logged this month.
        public var spendingCents: Int
        /// Planned − bills − spending.
        public var leftCents: Int
        public var id: String { categoryID }
        public var usedCents: Int { billsCents + spendingCents }
    }

    public struct BudgetSummary: Equatable, Sendable {
        public var rows: [BudgetRow]
        public var plannedCents = 0, billsCents = 0, paidCents = 0, spendingCents = 0, leftCents = 0
    }

    /// Planned against committed against spent, for one month: every due date of an active bill
    /// that falls in it (counted as soon as it's entered), the payments marked on those, and the
    /// spending dated in it.
    public static func budgetSummary(_ book: FinanceBook, month: String) -> BudgetSummary {
        let known = Set(book.categories.map(\.id))
        let bucket = { (id: String?) in id.flatMap { known.contains($0) ? $0 : nil } ?? uncategorized }
        var billsBy: [String: Int] = [:], paidBy: [String: Int] = [:], spentBy: [String: Int] = [:]
        let bounds = monthBounds(month)
        for bill in book.bills {
            let category = bucket(bill.categoryID)
            if counts(bill) {
                let dueCount = dueDates(bill, from: bounds.start, to: bounds.end).count
                if dueCount > 0 { billsBy[category, default: 0] += dueCount * bill.amountCents }
            }
            for payment in bill.payments where payment.forDue.prefix(7) == month { paidBy[category, default: 0] += payment.amountCents }
        }
        for expense in book.expenses where expense.date.prefix(7) == month { spentBy[bucket(expense.categoryID), default: 0] += expense.amountCents }
        let used = { (id: String) in billsBy[id] != nil || paidBy[id] != nil || spentBy[id] != nil }
        func row(_ id: String, _ name: String, _ planned: Int) -> BudgetRow {
            let bills = billsBy[id] ?? 0, spent = spentBy[id] ?? 0
            return BudgetRow(categoryID: id, name: name, plannedCents: planned, billsCents: bills, paidCents: paidBy[id] ?? 0,
                             spendingCents: spent, leftCents: planned - bills - spent)
        }
        var rows = book.sortedCategories.filter { !$0.archived || used($0.id) }.map { row($0.id, $0.name, $0.monthlyPlannedCents) }
        if used(uncategorized) { rows.append(row(uncategorized, "Uncategorized", 0)) }
        var summary = BudgetSummary(rows: rows)
        for row in rows {
            summary.plannedCents += row.plannedCents; summary.billsCents += row.billsCents; summary.paidCents += row.paidCents
            summary.spendingCents += row.spendingCents; summary.leftCents += row.leftCents
        }
        return summary
    }

    public struct SpendSlice: Equatable, Sendable, Identifiable {
        public var key: String
        public var name: String
        public var cents: Int
        /// Its share of the whole, 0–1.
        public var share: Double
        /// "Everything else": the categories folded into it, biggest first.
        public var parts: [SpendSlice] = []
        public var id: String { key }
    }

    /// Where the month's money goes: each category's bills and spending, biggest first, the top
    /// `named` by name and the rest folded into "Everything else".
    public static func spendingBreakdown(_ rows: [BudgetRow], named: Int = 4) -> [SpendSlice] {
        let used = rows.map { (key: $0.categoryID, name: $0.name, cents: $0.usedCents) }.filter { $0.cents > 0 }
            .sorted { ($1.cents, $0.name) < ($0.cents, $1.name) }
        let total = used.reduce(0) { $0 + $1.cents }
        guard total > 0 else { return [] }
        let top = used.count > named + 1 ? Array(used.prefix(named)) : used
        let rest = Array(used.dropFirst(top.count))
        let restCents = rest.reduce(0) { $0 + $1.cents }
        let slice = { (part: (key: String, name: String, cents: Int)) in SpendSlice(key: part.key, name: part.name, cents: part.cents, share: Double(part.cents) / Double(total)) }
        var slices = top.map(slice)
        if restCents > 0 {
            slices.append(SpendSlice(key: "__rest__", name: "Everything else", cents: restCents, share: Double(restCents) / Double(total), parts: rest.map(slice)))
        }
        return slices
    }

    // MARK: the current balance

    public struct BalanceNow: Equatable, Sendable {
        public var cents: Int
        /// Bill payments since it was set.
        public var payments: Int
        public var paidCents: Int
        /// Spending logged since it was set.
        public var purchases: Int
        public var spentCents: Int
    }

    /// Recorded after the snapshot: by the exact moment when there is one, else by the day.
    private static func isAfter(_ moment: String?, day: String, setAt: String) -> Bool {
        if let moment, let when = instant(moment), let set = instant(setAt) { return when > set }
        if let moment { return moment > setAt }
        return day > String(setAt.prefix(10))
    }

    private static func instant(_ iso: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }

    /// The balance now: what was set, less bills marked paid and spending logged since.
    public static func balanceNow(_ snapshot: BalanceSnapshot, _ book: FinanceBook) -> BalanceNow {
        var now = BalanceNow(cents: 0, payments: 0, paidCents: 0, purchases: 0, spentCents: 0)
        for bill in book.bills {
            for payment in bill.payments where isAfter(payment.paidAt, day: payment.paidOn, setAt: snapshot.setAt) {
                now.paidCents += payment.amountCents; now.payments += 1
            }
        }
        for expense in book.expenses where isAfter(expense.createdAt, day: expense.date, setAt: snapshot.setAt) {
            now.spentCents += expense.amountCents; now.purchases += 1
        }
        now.cents = snapshot.amountCents - now.paidCents - now.spentCents
        return now
    }

    public struct DueItem: Equatable, Sendable {
        public var billID: String
        public var name: String
        public var due: String
        public var amountCents: Int
    }

    /// Every unpaid bill due from now (overdue ones too) to the end of the month, soonest first.
    public static func billsStillDue(_ book: FinanceBook, today: String) -> (cents: Int, items: [DueItem], through: String) {
        let through = monthBounds(String(today.prefix(7))).end
        var items: [DueItem] = []
        for bill in book.bills where counts(bill) {
            guard let first = nextUnpaidDue(bill, today: today), first <= through else { continue }
            for due in dueDates(bill, from: first, to: through) {
                let left = leftToPay(bill, due)
                if left > 0 { items.append(DueItem(billID: bill.id, name: bill.name, due: due, amountCents: left)) }
            }
        }
        items.sort { $0.due < $1.due }
        return (items.reduce(0) { $0 + $1.amountCents }, items, through)
    }

    /// Paid toward a month's bill due dates, parts included.
    public static func billsPaidInMonth(_ book: FinanceBook, month: String) -> Int {
        book.bills.flatMap(\.payments).filter { $0.forDue.prefix(7) == month }.reduce(0) { $0 + $1.amountCents }
    }

    // MARK: savings, debts, goals

    public static func balance(_ pot: SavingsPot) -> Int { pot.entries.reduce(0) { $0 + $1.amountCents } }

    /// Paid toward a debt: payments less charges added.
    public static func debtPaid(_ debt: SavingsPot) -> Int { balance(debt) }
    /// Still owed, never below zero.
    public static func debtOwed(_ debt: SavingsPot) -> Int { max(0, (debt.startCents ?? 0) - debtPaid(debt)) }
    public static func debtFraction(_ debt: SavingsPot) -> Double {
        let start = debt.startCents ?? 0
        guard start > 0 else { return 0 }
        return max(0, min(1, Double(debtPaid(debt)) / Double(start)))
    }

    public enum DebtPlan: Equatable, Sendable {
        /// The payment, how many, the total paid by the end and the interest in it.
        case plan(paymentCents: Int, payments: Int, totalPaidCents: Int, interestCents: Int)
        /// The payment doesn't cover the interest (or would take over a century).
        case never(interestPerPaymentCents: Int)
    }

    /// The longest plan worked out: 100 years of monthly payments.
    static let maxDebtPayments = 1200

    /// Paying a debt off, payment by payment in whole cents, from its principal, rate (charged each
    /// period) and its payment or number of payments (the payment wins). nil: not enough to go on.
    public static func debtPlan(_ debt: SavingsPot) -> DebtPlan? {
        let principal = debt.startCents ?? 0
        guard principal > 0 else { return nil }
        let perYear = Double((debt.paymentPeriod ?? .month).perYear)
        let rate = max(0, debt.aprPct ?? 0) / 100 / perYear
        var payment = (debt.paymentCents ?? 0) > 0 ? debt.paymentCents ?? 0 : 0
        if payment == 0 {
            guard let count = debt.paymentCount, count > 0 else { return nil }
            let level = rate == 0 ? Double(principal) / Double(count) : Double(principal) * rate / (1 - pow(1 + rate, -Double(count)))
            payment = Int(level.rounded(.up))
        }
        let firstInterest = Int((Double(principal) * rate).rounded())
        if payment <= firstInterest { return .never(interestPerPaymentCents: firstInterest) }
        var owing = principal, total = 0, count = 0
        while owing > 0 {
            if count >= maxDebtPayments { return .never(interestPerPaymentCents: firstInterest) }
            owing += Int((Double(owing) * rate).rounded())
            let paid = min(payment, owing)
            owing -= paid; total += paid; count += 1
        }
        return .plan(paymentCents: payment, payments: count, totalPaidCents: total, interestCents: total - principal)
    }

    /// "5 years", "18 months", "26 weeks": how long a number of payments takes.
    public static func span(payments: Int, period: DebtPeriod?) -> String {
        let years = Double(payments) / Double((period ?? .month).perYear)
        if years >= 2 { return "\((years * 10).rounded() / 10) years".replacingOccurrences(of: ".0 ", with: " ") }
        let months = Int((years * 12).rounded())
        if months >= 2 { return "\(months) months" }
        let weeks = Int((years * 52).rounded())
        return "\(weeks) \(weeks == 1 ? "week" : "weeks")"
    }

    public struct GoalProgress: Equatable, Sendable {
        public var currentCents: Int
        public var targetCents: Int
        /// 0–1.
        public var fraction: Double
        public var reached: Bool
    }

    public static func goalProgress(_ goal: FinanceGoal, _ book: FinanceBook) -> GoalProgress {
        let pot = goal.savingsPotID.flatMap { id in book.pots.first { $0.id == id } }
        let current = pot.map(balance) ?? goal.currentCents ?? 0
        let fraction = goal.targetCents > 0 ? max(0, min(1, Double(current) / Double(goal.targetCents))) : 0
        return GoalProgress(currentCents: current, targetCents: goal.targetCents, fraction: fraction,
                            reached: goal.targetCents > 0 && current >= goal.targetCents)
    }

    /// Under a goal: "By Mar 1, 2027 · 77 days left", "Target is today", "Target was Oct 7, 2026".
    public static func goalDueNote(_ targetDate: String?, today: String) -> String? {
        guard let targetDate else { return nil }
        let days = Day.daysBetween(today, targetDate)
        if days < 0 { return "Target was \(longDay(targetDate))" }
        if days == 0 { return "Target is today" }
        return "By \(longDay(targetDate)) · \(days) day\(days == 1 ? "" : "s") left"
    }

    // MARK: reports

    public struct PaymentRecord: Equatable, Sendable, Identifiable {
        public var key: String
        public var billID: String
        public var name: String
        public var kind: FinanceBill.Kind
        public var categoryID: String?
        /// The day it was paid.
        public var date: String
        public var amountCents: Int
        public var id: String { key }
    }

    /// Every bill payment recorded, oldest first.
    public static func paymentRecords(_ bills: [FinanceBill]) -> [PaymentRecord] {
        bills.flatMap { bill in
            bill.payments.map { payment in
                PaymentRecord(key: "m:\(bill.id):\(payment.id)", billID: bill.id, name: bill.name, kind: bill.kind,
                              categoryID: bill.categoryID, date: payment.paidOn, amountCents: payment.amountCents)
            }
        }
        .sorted { ($0.date, $0.name) < ($1.date, $1.name) }
    }

    public struct ReportFilter: Equatable, Sendable {
        public var query = ""
        /// nil: every type.
        public var kind: FinanceBill.Kind?
        /// nil: every category; `uncategorized`: none.
        public var categoryID: String?
        public var start: String
        public var end: String
        public init(query: String = "", kind: FinanceBill.Kind? = nil, categoryID: String? = nil, start: String, end: String) {
            self.query = query; self.kind = kind; self.categoryID = categoryID; self.start = start; self.end = end
        }
    }

    public static func filter(_ records: [PaymentRecord], _ filter: ReportFilter) -> [PaymentRecord] {
        let query = filter.query.trimmingCharacters(in: .whitespaces).lowercased()
        return records.filter { record in
            record.date >= filter.start && record.date <= filter.end
                && (query.isEmpty || record.name.lowercased().contains(query))
                && (filter.kind == nil || record.kind == filter.kind)
                && (filter.categoryID == nil || (filter.categoryID == uncategorized ? record.categoryID == nil : record.categoryID == filter.categoryID))
        }
    }

    public struct BillTotal: Equatable, Sendable, Identifiable {
        public var billID: String
        public var name: String
        public var kind: FinanceBill.Kind
        public var categoryID: String?
        public var totalCents: Int
        public var count: Int
        public var lastPaid: String
        public var id: String { billID }
    }

    public struct MonthTotal: Equatable, Sendable, Identifiable {
        public var month: String
        public var totalCents: Int
        public var count: Int
        public var id: String { month }
    }

    public struct ReportSummary: Equatable, Sendable {
        public var totalCents: Int
        public var count: Int
        /// Largest total first.
        public var byBill: [BillTotal]
        /// Every month in the range, oldest first, empty ones too.
        public var byMonth: [MonthTotal]
    }

    public static func reportSummary(_ records: [PaymentRecord], start: String, end: String) -> ReportSummary {
        var bills: [String: BillTotal] = [:]
        var months: [MonthTotal] = []
        var month = String(start.prefix(7))
        while month <= String(end.prefix(7)), months.count < 1200 {
            months.append(MonthTotal(month: month, totalCents: 0, count: 0)); month = shiftMonth(month, 1)
        }
        var total = 0
        for record in records {
            total += record.amountCents
            var bill = bills[record.billID] ?? BillTotal(billID: record.billID, name: record.name, kind: record.kind, categoryID: record.categoryID,
                                                          totalCents: 0, count: 0, lastPaid: record.date)
            bill.totalCents += record.amountCents; bill.count += 1
            if record.date > bill.lastPaid { bill.lastPaid = record.date }
            bills[record.billID] = bill
            if let index = months.firstIndex(where: { $0.month == record.date.prefix(7) }) {
                months[index].totalCents += record.amountCents; months[index].count += 1
            }
        }
        return ReportSummary(totalCents: total, count: records.count,
                             byBill: bills.values.sorted { ($1.totalCents, $0.name) < ($0.totalCents, $1.name) }, byMonth: months)
    }

    public enum ReportPeriod: String, CaseIterable, Sendable {
        case thisMonth, lastMonth, thisYear, lastYear, custom
        public var label: String {
            switch self { case .thisMonth: "This month"; case .lastMonth: "Last month"; case .thisYear: "This year"; case .lastYear: "Last year"; case .custom: "Custom dates" }
        }
    }

    /// A preset period's first and last days, from today.
    public static func periodRange(_ period: ReportPeriod, today: String) -> (start: String, end: String) {
        let month = String(today.prefix(7)), year = Int(today.prefix(4)) ?? 2000
        switch period {
        case .thisMonth, .custom: return monthBounds(month)
        case .lastMonth: return monthBounds(shiftMonth(month, -1))
        case .thisYear: return ("\(year)-01-01", "\(year)-12-31")
        case .lastYear: return ("\(year - 1)-01-01", "\(year - 1)-12-31")
        }
    }

    /// Average paid a month, over the months since the first payment in range up to this one.
    public static func averagePerMonth(_ byMonth: [MonthTotal], today: String) -> (averageCents: Int, months: Int) {
        let current = String(today.prefix(7))
        guard let first = byMonth.firstIndex(where: { $0.count > 0 }) else { return (0, 0) }
        let counted = byMonth[first...].filter { $0.month <= current }
        let months = max(1, counted.count)
        let total = counted.reduce(0) { $0 + $1.totalCents }
        return (Int((Double(total) / Double(months)).rounded()), months)
    }
}
