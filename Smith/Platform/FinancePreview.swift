#if DEBUG && os(macOS)
import SwiftUI
import SmithCore

/// Debug builds only, drawn by `--design-preview`: Finance's five views at a phone's width and at
/// an iPad's, from made-up figures (never the person's), their days counted from today.
struct FinancePreview: View {
    let model: FinanceModel
    let wide: Bool

    init(wide: Bool) {
        self.wide = wide
        model = FinanceModel(preview: Self.book, chronicles: AppModel.shared.chronicles)
    }

    var body: some View {
        let width: CGFloat = wide ? 980 : 390
        HStack(alignment: .top, spacing: 24) {
            column(width: width) {
                UnderlineTabBar(tabs: FinanceScreen.Tab.allCases, selection: .constant(.budget)) { $0.title }
                FinanceBudgetTab(model: model, isWide: wide) { _ in }
            }
            column(width: width) {
                FinanceReportsTab(model: model, isWide: wide)
                FinanceGoalsTab(model: model, isWide: wide) { _ in }
            }
            column(width: width) {
                FinanceSavingsTab(model: model, isWide: wide) { _ in }
                FinanceDebtsTab(model: model, isWide: wide) { _ in }
            }
        }
        .padding(24)
        .background(Color(red: 0.2, green: 0.2, blue: 0.24))
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }

    private func column<Content: View>(width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 28) { content() }
            .padding(24)
            .frame(width: width, alignment: .topLeading)
            .background { ScreenBackground() }
            .foregroundStyle(Theme.text)
    }

    private static func day(_ offset: Int) -> String { Day.addDays(Day.key(), offset) }

    private static var book: FinanceBook {
        let month = String(Day.key().prefix(7))
        var book = FinanceBook()
        let housing = BudgetCategory(id: "c1", name: "Housing", monthlyPlannedCents: 145_000, order: 0)
        let groceries = BudgetCategory(id: "c2", name: "Groceries", monthlyPlannedCents: 52_000, order: 1)
        let utilities = BudgetCategory(id: "c3", name: "Utilities", monthlyPlannedCents: 21_000, order: 2)
        let fun = BudgetCategory(id: "c4", name: "Dining out", monthlyPlannedCents: 15_000, order: 3)
        let subscriptions = BudgetCategory(id: "c5", name: "Subscriptions", monthlyPlannedCents: 4000, order: 4)
        book.categories = [housing, groceries, utilities, fun, subscriptions]
        var rent = FinanceBill(id: "b1", name: "Rent", amountCents: 140_000, dueDate: "\(month)-01", categoryID: "c1")
        rent = Finance.markPaid(rent, forDue: "\(month)-01", today: "\(month)-01", id: "p1", paidAt: "\(month)-01T09:00:00.000Z")
        let power = FinanceBill(id: "b2", name: "Electric", amountCents: 9_400, dueDate: day(3), categoryID: "c3")
        let phone = FinanceBill(id: "b3", name: "Phone", amountCents: 6_500, dueDate: day(-2), categoryID: "c3", autopay: true)
        let music = FinanceBill(id: "b4", name: "Music streaming", kind: .subscription, amountCents: 1_099, dueDate: day(9), categoryID: "c5")
        let gym = FinanceBill(id: "b5", name: "Climbing gym", kind: .subscription, amountCents: 6_000, dueDate: day(12), status: .paused)
        book.bills = [rent, power, phone, music, gym]
        book.expenses = [
            FinanceExpense(id: "e1", date: day(-1), description: "Farmers market", amountCents: 4_350, categoryID: "c2", createdAt: "\(day(-1))T18:00:00.000Z"),
            FinanceExpense(id: "e2", date: day(-3), description: "Groceries", amountCents: 11_820, categoryID: "c2", createdAt: "\(day(-3))T18:00:00.000Z"),
            FinanceExpense(id: "e3", date: day(-4), description: "Dinner with a friend", amountCents: 6_200, categoryID: "c4", createdAt: "\(day(-4))T21:00:00.000Z"),
        ]
        book.pots = [
            SavingsPot(id: "s1", name: "Emergency fund", targetCents: 600_000, entries: [
                SavingsEntry(id: "s1a", date: day(-40), amountCents: 250_000), SavingsEntry(id: "s1b", date: day(-8), amountCents: 40_000, note: "Tax refund")]),
            SavingsPot(id: "s2", name: "Trip", targetCents: 180_000, entries: [SavingsEntry(id: "s2a", date: day(-20), amountCents: 60_000)]),
            SavingsPot(id: "d1", name: "Car loan", entries: [SavingsEntry(id: "d1a", date: day(-15), amountCents: 32_000)], isDebt: true,
                       startCents: 1_200_000, aprPct: 5.9, paymentCents: 32_000, paymentPeriod: .month),
        ]
        book.goals = [
            FinanceGoal(id: "g1", name: "Six months of expenses", targetCents: 600_000, targetDate: day(240), savingsPotID: "s1"),
            FinanceGoal(id: "g2", name: "Pay off the card", targetCents: 250_000, currentCents: 180_000, status: .active),
        ]
        book.balance = BalanceSnapshot(amountCents: 410_000, setAt: "\(day(-5))T08:00:00.000Z")
        book.incomeCents = 520_000
        return book
    }
}
#endif
