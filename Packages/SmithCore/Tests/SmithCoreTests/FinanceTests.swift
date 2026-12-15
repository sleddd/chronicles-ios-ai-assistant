import Foundation
import Testing
@testable import SmithCore

/// Smith's finance rules give Chronicles' answers: the same cases as its own tests
/// (client/src/__tests__/utils/finance.test.ts and financeBalance.test.ts), and records keep
/// every field they came with when they're saved back.
struct FinanceTests {
    private func bill(_ id: String = "b1", name: String = "Rent", amountCents: Int = 120_000, frequency: BillSchedule.Frequency = .monthly,
                      dueDate: String = "2026-01-31", categoryID: String? = nil, status: FinanceBill.Status = .active,
                      kind: FinanceBill.Kind = .bill, payments: [BillPayment] = []) -> FinanceBill {
        FinanceBill(id: id, name: name, kind: kind, amountCents: amountCents, frequency: frequency, dueDate: dueDate,
                    categoryID: categoryID, status: status, payments: payments)
    }

    /// Chronicles' markBillPaid: the next unpaid due date, paid in full.
    private func markNext(_ bill: FinanceBill, today: String, id: String, paidAt: String = "2026-10-05T12:00:00.000Z") -> FinanceBill {
        guard let due = Finance.nextUnpaidDue(bill, today: today) else { return bill }
        return Finance.markPaid(bill, forDue: due, today: today, id: id, paidAt: paidAt)
    }

    @Test func moneyIsTypedAndShownAsChroniclesDoes() {
        #expect(Finance.parseMoney("1,234.56") == 123_456)
        #expect(Finance.parseMoney("$12") == 1200)
        #expect(Finance.parseMoney("0.1") == 10)
        #expect(Finance.parseMoney(".5") == 50)
        #expect(Finance.parseMoney("-3.20") == -320)
        #expect(Finance.parseMoney("19.99") == 1999)
        #expect(Finance.parseMoney("abc") == nil)
        #expect(Finance.parseMoney("1.234") == nil)
        #expect(Finance.parseMoney("") == nil)
        #expect(Finance.money(123_456) == "$1,234.56")
        #expect(Finance.money(-500) == "-$5.00")
    }

    @Test func markingPaidMovesToTheNextDueDate() {
        let rent = bill(dueDate: "2026-01-01")
        #expect(Finance.nextUnpaidDue(rent, today: "2026-10-05") == "2026-10-01")
        #expect(Finance.nextUnpaidDue(rent, today: "2026-10-16") == "2026-11-01")
        let paid = markNext(rent, today: "2026-10-05", id: "p1")
        #expect(paid.payments == [BillPayment(id: "p1", forDue: "2026-10-01", paidOn: "2026-10-05", paidAt: "2026-10-05T12:00:00.000Z", amountCents: 120_000)])
        #expect(Finance.nextUnpaidDue(paid, today: "2026-10-05") == "2026-11-01")
        let twice = markNext(paid, today: "2026-10-20", id: "p2", paidAt: "2026-10-20T12:00:00.000Z")
        #expect(Finance.latestPayment(twice)?.forDue == "2026-11-01")
        #expect(Finance.nextUnpaidDue(twice, today: "2026-10-20") == "2026-12-01")
        let undone = Finance.undoPayment(twice, forDue: "2026-11-01")
        #expect(undone.payments.map(\.id) == ["p1"])
        // A one-off settles
        let once = bill(frequency: .once, dueDate: "2026-09-01")
        #expect(Finance.nextUnpaidDue(once, today: "2026-10-16") == "2026-09-01")
        let settled = markNext(once, today: "2026-10-16", id: "p")
        #expect(Finance.nextUnpaidDue(settled, today: "2026-10-16") == nil)
    }

    @Test func partsPayADueDateOnceTheyAddUp() {
        let phone = bill(amountCents: 10_000, dueDate: "2026-11-05")
        let part = Finance.payPart(phone, forDue: "2026-11-05", amountCents: 4000, today: "2026-11-01", id: "a")
        #expect(part.payments.first?.partial == true)
        #expect(!Finance.isDuePaid(part, "2026-11-05") && Finance.leftToPay(part, "2026-11-05") == 6000)
        #expect(Finance.monthState(part, month: "2026-11", today: "2026-11-01") == .unpaid(due: "2026-11-05", paidCents: 4000, leftCents: 6000))
        let rest = Finance.payPart(part, forDue: "2026-11-05", amountCents: 6000, today: "2026-11-02", id: "b")
        #expect(rest.payments.last?.partial == false && Finance.isDuePaid(rest, "2026-11-05"))
        // Cleared at the bank
        let cleared = Finance.setDueCleared(rest, "2026-11-05", on: "2026-11-04")
        #expect(Finance.isDueCleared(cleared, "2026-11-05"))
        #expect(!Finance.isDueCleared(Finance.setDueCleared(cleared, "2026-11-05", on: nil), "2026-11-05"))
    }

    private var categories: [BudgetCategory] {
        [BudgetCategory(id: "home", name: "Housing", monthlyPlannedCents: 130_000, order: 0),
         BudgetCategory(id: "food", name: "Groceries", monthlyPlannedCents: 40_000, order: 1),
         BudgetCategory(id: "subs", name: "Subscriptions", monthlyPlannedCents: 3000, order: 2),
         BudgetCategory(id: "gone", name: "Old", monthlyPlannedCents: 5000, order: 3, archived: true)]
    }

    @Test func theBudgetCountsBillsAsSoonAsTheyAreEnteredAndEveryDueDate() {
        var book = FinanceBook()
        book.categories = categories
        book.bills = [bill("rent", categoryID: "home", status: .active).with(dueDate: "2026-01-01")]
        let home = Finance.budgetSummary(book, month: "2026-10").rows.first { $0.categoryID == "home" }
        #expect(home?.billsCents == 120_000 && home?.paidCents == 0 && home?.leftCents == 10_000)
        book.bills = [
            bill("w", amountCents: 500, frequency: .weekly, dueDate: "2026-10-02", categoryID: "subs"),
            bill("y", amountCents: 9900, frequency: .yearly, dueDate: "2026-03-01", categoryID: "subs"),
            bill("p", amountCents: 1000, categoryID: "subs", status: .paused),
            bill("c", amountCents: 1000, categoryID: "subs", status: .cancelled),
        ]
        #expect(Finance.budgetSummary(book, month: "2026-10").rows.first { $0.categoryID == "subs" }?.billsCents == 2500)
        // Marked payments show without counting twice
        book.bills = [markNext(bill("rent", categoryID: "home").with(dueDate: "2026-01-01"), today: "2026-10-02", id: "p1")]
        let paid = Finance.budgetSummary(book, month: "2026-10").rows.first { $0.categoryID == "home" }
        #expect(paid?.billsCents == 120_000 && paid?.paidCents == 120_000 && paid?.leftCents == 10_000)
        #expect(Finance.budgetSummary(book, month: "2026-11").rows.first { $0.categoryID == "home" }?.paidCents == 0)
    }

    @Test func theBudgetAddsSpendingByCategoryAndMonth() {
        var book = FinanceBook()
        book.categories = categories
        book.expenses = [
            FinanceExpense(date: "2026-10-03", description: "Store", amountCents: 5000, categoryID: "food"),
            FinanceExpense(date: "2026-11-01", description: "Store", amountCents: 7000, categoryID: "food"),
            FinanceExpense(date: "2026-10-09", description: "Gift", amountCents: 2500),
        ]
        let rows = Finance.budgetSummary(book, month: "2026-10").rows.map { [$0.categoryID, String($0.spendingCents), String($0.leftCents)] }
        #expect(rows == [["home", "0", "130000"], ["food", "5000", "35000"], ["subs", "0", "3000"], [Finance.uncategorized, "2500", "-2500"]])
    }

    @Test func theBalanceTakesOffWhatWasPaidAndSpentSinceItWasSet() {
        let snapshot = BalanceSnapshot(amountCents: 200_000, setAt: "2026-11-01T15:00:00.000Z")
        let electric = bill(name: "Electric", amountCents: 9500, dueDate: "2026-11-05")
        var book = FinanceBook()
        book.bills = [markNext(electric, today: "2026-11-01", id: "p1", paidAt: "2026-11-01T16:00:00.000Z")]
        book.expenses = [
            FinanceExpense(date: "2026-11-01", description: "Groceries", amountCents: 4200, createdAt: "2026-11-01T17:00:00.000Z"),
            FinanceExpense(date: "2026-10-30", description: "Before it was set", amountCents: 999, createdAt: "2026-10-30T12:00:00.000Z"),
        ]
        #expect(Finance.balanceNow(snapshot, book) == Finance.BalanceNow(cents: 200_000 - 9500 - 4200, payments: 1, paidCents: 9500, purchases: 1, spentCents: 4200))
        // An older payment with no moment counts by its day
        book.expenses = []
        book.bills = [electric.with(payments: [BillPayment(id: "a", forDue: "2026-10-05", paidOn: "2026-11-01", paidAt: nil, amountCents: 9500),
                                               BillPayment(id: "b", forDue: "2026-11-05", paidOn: "2026-11-02", paidAt: nil, amountCents: 9500)])]
        #expect(Finance.balanceNow(snapshot, book).payments == 1)
    }

    @Test func billsStillDueRunToTheMonthsEndWithOverdueOnes() {
        var book = FinanceBook()
        book.bills = [
            bill("e", name: "Electric", amountCents: 9500, dueDate: "2026-11-05"),
            bill("ph", name: "Phone", amountCents: 8500, dueDate: "2026-10-29"),
            bill("wb", name: "Weekly box", amountCents: 2000, frequency: .weekly, dueDate: "2026-11-03"),
            bill("pa", name: "Paused", amountCents: 9500, dueDate: "2026-11-05", status: .paused),
            bill("yr", name: "Yearly", amountCents: 9500, frequency: .yearly, dueDate: "2027-03-10"),
        ]
        let due = Finance.billsStillDue(book, today: "2026-11-01")
        #expect(due.through == "2026-11-30")
        #expect(due.items.map { "\($0.name) \($0.due)" } == [
            "Weekly box 2026-10-27", "Phone 2026-10-29", "Weekly box 2026-11-03", "Electric 2026-11-05",
            "Weekly box 2026-11-10", "Weekly box 2026-11-17", "Weekly box 2026-11-24", "Phone 2026-11-29",
        ])
        #expect(due.cents == 8500 * 2 + 2000 * 5 + 9500)
    }

    @Test func debtPlansMatchChronicles() {
        let loan = SavingsPot(name: "Loan", isDebt: true, startCents: 1_000_000, aprPct: 6, paymentPeriod: .month, paymentCount: 60)
        guard case .plan(let payment, let payments, let total, let interest) = Finance.debtPlan(loan) else { Issue.record("no plan"); return }
        #expect(payment == 19_333 && payments == 60)
        #expect(abs(interest - 159_968) < 100 && total == 1_000_000 + interest)
        #expect(Finance.debtPlan(SavingsPot(name: "Card", isDebt: true, startCents: 100_000, aprPct: 0, paymentCents: 30_000))
                == .plan(paymentCents: 30_000, payments: 4, totalPaidCents: 100_000, interestCents: 0))
        #expect(Finance.debtPlan(SavingsPot(name: "Card", isDebt: true, startCents: 1_000_000, aprPct: 24, paymentCents: 15_000, paymentPeriod: .month))
                == .never(interestPerPaymentCents: 20_000))
        #expect(Finance.debtPlan(SavingsPot(name: "Yearly", isDebt: true, startCents: 100_000, aprPct: 10, paymentCents: 60_000, paymentPeriod: .year))
                == .plan(paymentCents: 60_000, payments: 2, totalPaidCents: 115_000, interestCents: 15_000))
        #expect(Finance.debtPlan(SavingsPot(name: "None", isDebt: true, startCents: 100_000)) == nil)
        #expect(Finance.span(payments: 60, period: .month) == "5 years")
        #expect(Finance.span(payments: 18, period: .month) == "18 months")
    }

    @Test func savingsAndGoals() {
        let pot = SavingsPot(id: "p", name: "Emergency", targetCents: 100_000, entries: [
            SavingsEntry(id: "1", date: "2026-10-01", amountCents: 50_000), SavingsEntry(id: "2", date: "2026-10-05", amountCents: -10_000)])
        #expect(Finance.balance(pot) == 40_000)
        var book = FinanceBook()
        book.pots = [pot]
        #expect(Finance.goalProgress(FinanceGoal(name: "G", targetCents: 80_000, savingsPotID: "p"), book)
                == Finance.GoalProgress(currentCents: 40_000, targetCents: 80_000, fraction: 0.5, reached: false))
        let typed = Finance.goalProgress(FinanceGoal(name: "G", targetCents: 1000, currentCents: 1500), FinanceBook())
        #expect(typed.reached && typed.fraction == 1)
    }

    @Test func reportsCollectFilterAndTotalPayments() {
        let rent = bill("rent", categoryID: "home").with(dueDate: "2026-01-01", payments: [
            BillPayment(id: "p1", forDue: "2026-09-01", paidOn: "2026-08-30", paidAt: nil, amountCents: 120_000),
            BillPayment(id: "p2", forDue: "2026-10-01", paidOn: "2026-10-01", paidAt: nil, amountCents: 120_000)])
        let netflix = bill("nf", name: "Netflix", amountCents: 1599, dueDate: "2026-01-15", kind: .subscription,
                           payments: [BillPayment(id: "n1", forDue: "2026-10-15", paidOn: "2026-10-15", paidAt: nil, amountCents: 1599)])
        let records = Finance.paymentRecords([rent, netflix])
        #expect(records.map(\.billID) == ["rent", "rent", "nf"])
        let all = Finance.ReportFilter(start: "2026-01-01", end: "2026-12-31")
        var byName = all; byName.query = "net"
        #expect(Finance.filter(records, byName).map(\.billID) == ["nf"])
        var bills = all; bills.kind = .bill
        #expect(Finance.filter(records, bills).map(\.billID) == ["rent", "rent"])
        var none = all; none.categoryID = Finance.uncategorized
        #expect(Finance.filter(records, none).map(\.billID) == ["nf"])
        let summary = Finance.reportSummary(records, start: "2026-08-01", end: "2026-10-31")
        #expect(summary.totalCents == 241_599 && summary.count == 3)
        #expect(summary.byBill.map(\.billID) == ["rent", "nf"])
        #expect(summary.byMonth.map(\.totalCents) == [120_000, 0, 121_599])
        #expect(Finance.periodRange(.thisMonth, today: "2026-02-10") == ("2026-02-01", "2026-02-28"))
        #expect(Finance.periodRange(.lastMonth, today: "2026-01-10") == ("2025-12-01", "2025-12-31"))
        #expect(Finance.periodRange(.lastYear, today: "2026-10-16") == ("2025-01-01", "2025-12-31"))
        let average = Finance.averagePerMonth([Finance.MonthTotal(month: "2026-01", totalCents: 0, count: 0),
                                               Finance.MonthTotal(month: "2026-02", totalCents: 2000, count: 1),
                                               Finance.MonthTotal(month: "2026-03", totalCents: 0, count: 0),
                                               Finance.MonthTotal(month: "2026-04", totalCents: 1000, count: 1),
                                               Finance.MonthTotal(month: "2026-06", totalCents: 5000, count: 1)], today: "2026-05-20")
        #expect(average.averageCents == 1000 && average.months == 3)
    }

    @Test func recordsKeepEveryFieldTheyCameWith() {
        let stored: [String: JSONValue] = ["name": "Rent", "kind": "bill", "amountCents": 120_000, "frequency": "monthly", "dueDate": "2026-01-01",
                                           "status": "review", "somethingNew": "kept", "autopay": true]
        var rent = FinanceBill(id: "r", fields: stored)
        #expect(rent.status == .active && rent.autopay)
        rent.name = "Rent (flat)"
        let saved = rent.fields
        #expect(saved["somethingNew"]?.string == "kept")
        // An old status that reads as active stays as it was until the status is changed
        #expect(saved["status"]?.string == "review")
        rent.autopay = false
        #expect(rent.fields["autopay"] == nil)
        rent.status = .paused
        #expect(rent.fields["status"]?.string == "paused")
        let fund = SavingsPot(id: "f", fields: ["name": "Trip", "entries": [["id": "e", "date": "2026-10-01", "amountCents": 500, "extra": "x"]]])
        #expect(fund.fields["entries"]?.array?.first?["extra"]?.string == "x")
        #expect(fund.fields["kind"] == nil && !fund.isDebt)
    }

    @Test func aRepeatNoteAndSummaryLineReadAsChroniclesWritesThem() {
        #expect(Finance.repeatNote(.monthly, dueDate: "2026-11-05") == "Repeats on the 5th of each month")
        #expect(Finance.repeatNote(.monthly, dueDate: "2026-11-22") == "Repeats on the 22nd of each month")
        #expect(Finance.repeatNote(.monthly, dueDate: "2026-11-11") == "Repeats on the 11th of each month")
        #expect(Finance.repeatNote(.weekly, dueDate: "2026-11-05") == "Repeats every Thursday")
        #expect(Finance.repeatNote(.once, dueDate: "2026-11-05") == "Just once, on Nov 5")
        var phone = bill(amountCents: 9500, dueDate: "2026-11-05")
        phone.autopay = true
        #expect(Finance.summaryLine(phone, today: "2026-11-01") == "$95.00 monthly · next due Nov 5 · autopay on")
    }
}

private extension FinanceBill {
    func with(dueDate: String? = nil, payments: [BillPayment]? = nil) -> FinanceBill {
        var copy = self
        if let dueDate { copy.dueDate = dueDate }
        if let payments { copy.payments = payments }
        return copy
    }
}
