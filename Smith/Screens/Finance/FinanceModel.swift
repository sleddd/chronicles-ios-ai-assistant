import SwiftUI
import SmithCore

/// A finance record the screen can rebuild from Chronicles' fields, to change on a fresh read.
protocol FinanceRecordValue: Identifiable, Sendable where ID == String {
    nonisolated init(id: String, fields: [String: JSONValue])
    nonisolated var fields: [String: JSONValue] { get }
}

extension FinanceBill: FinanceRecordValue {}
extension BudgetCategory: FinanceRecordValue {}
extension FinanceGoal: FinanceRecordValue {}
extension SavingsPot: FinanceRecordValue {}
extension FinanceExpense: FinanceRecordValue {
    nonisolated init(id: String, fields: [String: JSONValue]) { self.init(id: id, fields: fields, createdAt: nil) }
}

/// What the Finance screen shows, read from Chronicles when it opens and held in memory only
/// while it shows (never saved in Smith, never read by Sam). A change shows at once and is saved
/// after, on a fresh read of that record; when a save doesn't go, why is shown and everything is
/// read again, so the screen never shows what Chronicles doesn't have.
@MainActor @Observable
final class FinanceModel {
    enum Phase: Equatable { case loading, ready, problem(FinanceProblem) }

    private(set) var book = FinanceBook()
    private(set) var phase = Phase.loading
    /// The last save that didn't go, in words, until it's dismissed.
    var saveProblem: String?
    private let chronicles: ChroniclesConnection

    init(chronicles: ChroniclesConnection) { self.chronicles = chronicles }

    #if DEBUG
    /// The design preview's: made-up figures, shown as if read.
    init(preview book: FinanceBook, chronicles: ChroniclesConnection) {
        self.chronicles = chronicles
        self.book = book
        phase = .ready
    }
    #endif

    var canChange: Bool { phase == .ready && chronicles.financeShown }

    /// Reads everything again (the first time, with the screen waiting).
    func load() async {
        if phase != .ready { phase = .loading }
        switch await chronicles.financeBook() {
        case .success(let loaded): book = loaded; phase = .ready
        case .failure(let problem): phase = .problem(problem)
        }
    }

    // MARK: changes

    /// A change shown at once, then saved; when the save doesn't go, why, and a fresh read.
    private func run(_ change: (inout FinanceBook) -> Void, save: () async -> String?) async {
        change(&book)
        if let problem = await save() {
            saveProblem = problem
            await load()
        }
    }

    private func add<Record: FinanceRecordValue>(_ record: Record, _ kind: FinanceKind, _ list: WritableKeyPath<FinanceBook, [Record]>) async {
        await run({ $0[keyPath: list].append(record) }) {
            await chronicles.addFinance(kind, id: record.id, fields: record.fields)
        }
    }

    /// One record changed by `change`: here at once, and in Chronicles on a fresh read of it, so
    /// anything changed there meanwhile stays.
    private func update<Record: FinanceRecordValue>(_ id: String, _ kind: FinanceKind, _ list: WritableKeyPath<FinanceBook, [Record]>,
                                                     _ change: @escaping @Sendable (inout Record) -> Void) async {
        await run({ book in
            if let index = book[keyPath: list].firstIndex(where: { $0.id == id }) { change(&book[keyPath: list][index]) }
        }) {
            await chronicles.updateFinance(kind, id: id) { fresh in
                var record = Record(id: id, fields: fresh)
                change(&record)
                return record.fields
            }
        }
    }

    private func delete<Record: FinanceRecordValue>(_ id: String, _ kind: FinanceKind, _ list: WritableKeyPath<FinanceBook, [Record]>) async {
        await run({ $0[keyPath: list].removeAll { $0.id == id } }) { await chronicles.deleteFinance(kind, id: id) }
    }

    func addBill(_ bill: FinanceBill) async { await add(bill, .bills, \.bills) }
    func updateBill(_ id: String, _ change: @escaping @Sendable (inout FinanceBill) -> Void) async { await update(id, .bills, \.bills, change) }
    func deleteBill(_ id: String) async { await delete(id, .bills, \.bills) }

    func addCategory(_ category: BudgetCategory) async { await add(category, .budget, \.categories) }
    func updateCategory(_ id: String, _ change: @escaping @Sendable (inout BudgetCategory) -> Void) async { await update(id, .budget, \.categories, change) }
    func deleteCategory(_ id: String) async { await delete(id, .budget, \.categories) }

    func addExpense(_ expense: FinanceExpense) async {
        var logged = expense
        logged.createdAt = BalanceSnapshot.now()
        await add(logged, .expenses, \.expenses)
    }
    func updateExpense(_ id: String, _ change: @escaping @Sendable (inout FinanceExpense) -> Void) async { await update(id, .expenses, \.expenses, change) }
    func deleteExpense(_ id: String) async { await delete(id, .expenses, \.expenses) }

    func addGoal(_ goal: FinanceGoal) async { await add(goal, .goals, \.goals) }
    func updateGoal(_ id: String, _ change: @escaping @Sendable (inout FinanceGoal) -> Void) async { await update(id, .goals, \.goals, change) }
    func deleteGoal(_ id: String) async { await delete(id, .goals, \.goals) }

    func addPot(_ pot: SavingsPot) async { await add(pot, .savings, \.pots) }
    func updatePot(_ id: String, _ change: @escaping @Sendable (inout SavingsPot) -> Void) async { await update(id, .savings, \.pots, change) }
    func deletePot(_ id: String) async { await delete(id, .savings, \.pots) }

    func setBalance(cents: Int) async {
        let snapshot = BalanceSnapshot(amountCents: cents, setAt: BalanceSnapshot.now())
        await run({ $0.balance = snapshot }) { await chronicles.setBalance(snapshot) }
    }

    func setIncome(cents: Int) async {
        await run({ $0.incomeCents = cents }) { await chronicles.setIncome(monthlyCents: cents) }
    }

    /// A category moved one place up (-1) or down (+1): it and its neighbour swap places.
    func moveCategory(_ id: String, by step: Int) async {
        let sorted = book.sortedCategories
        guard let index = sorted.firstIndex(where: { $0.id == id }), sorted.indices.contains(index + step) else { return }
        let (moving, other) = (sorted[index], sorted[index + step])
        let otherOrder = moving.order == other.order ? moving.order - Double(step) : moving.order
        let movingOrder = other.order
        await updateCategory(moving.id) { $0.order = movingOrder }
        await updateCategory(other.id) { $0.order = otherOrder }
    }

    /// Chronicles' starter categories, those not there yet, after the last.
    func addStarterCategories() async {
        var order = (book.categories.map(\.order).max() ?? -1) + 1
        for name in BudgetCategory.starterNames where !book.categories.contains(where: { $0.name.lowercased() == name.lowercased() }) {
            await addCategory(BudgetCategory(name: name, order: order))
            order += 1
        }
    }

    /// The next category's place: after the last.
    var nextCategoryOrder: Double { (book.categories.map(\.order).max() ?? -1) + 1 }
}
