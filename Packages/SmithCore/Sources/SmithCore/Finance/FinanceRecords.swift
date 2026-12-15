import Foundation

// Chronicles' finance records (client/src/types/finance.ts), opened: bills and subscriptions,
// budget categories, spending, finance goals, and savings funds and debts (one table, a debt
// marked `kind: 'debt'`). Money is whole cents, days are YYYY-MM-DD. Each record keeps every
// field it came with, so saving it back changes only what was changed here.
//
// These are for the Finance screen only, and are held in memory while it shows: they never go
// into the snapshot Sam reads (BillSchedule keeps no amounts, on purpose), nor to disk.

public enum FinanceKind: String, CaseIterable, Sendable {
    case bills, budget, expenses, goals, savings
}

/// Reading Chronicles' JSON the way its client does.
enum FinanceJSON {
    /// Whole cents from a number (or a numeric string); 0 when it isn't one.
    static func cents(_ value: JSONValue?) -> Int {
        guard let number = value?.double ?? value?.string.flatMap(Double.init), number.isFinite else { return 0 }
        return Int(number.rounded())
    }

    static func optionalCents(_ value: JSONValue?) -> Int? {
        guard let number = value?.double ?? value?.string.flatMap(Double.init), number.isFinite else { return nil }
        return Int(number.rounded())
    }

    /// Text that is there and not empty.
    static func text(_ value: JSONValue?) -> String? {
        guard let text = value?.string, !text.isEmpty else { return nil }
        return text
    }

    /// A day, the first ten characters of a date that is a real one.
    static func day(_ value: JSONValue?) -> String? {
        guard let text = value?.string, text.count >= 10 else { return nil }
        let day = String(text.prefix(10))
        return Day.isReal(day) ? day : nil
    }

    /// Sets `key`, or takes it away when the value is nil (Chronicles leaves unset fields out).
    static func put(_ fields: inout [String: JSONValue], _ key: String, _ value: JSONValue?) {
        if let value { fields[key] = value } else { fields.removeValue(forKey: key) }
    }

    static func number(_ cents: Int) -> JSONValue { .number(Double(cents)) }
}

// MARK: bills

public struct BillPayment: Equatable, Sendable, Identifiable {
    public var id: String
    /// The due date this payment covers.
    public var forDue: String
    /// When it was paid.
    public var paidOn: String
    /// The moment it was marked paid (ISO), what the balance counts from; older payments have only paidOn.
    public var paidAt: String?
    public var amountCents: Int
    /// Part of the bill (Pay part): parts pay the due date once they add up.
    public var partial: Bool
    /// The day it cleared at the bank, nil while it hasn't.
    public var clearedOn: String?
    var raw: [String: JSONValue] = [:]

    public init(id: String, forDue: String, paidOn: String, paidAt: String?, amountCents: Int, partial: Bool = false, clearedOn: String? = nil) {
        self.id = id; self.forDue = forDue; self.paidOn = paidOn; self.paidAt = paidAt
        self.amountCents = amountCents; self.partial = partial; self.clearedOn = clearedOn
    }

    init(_ fields: [String: JSONValue]) {
        raw = fields
        id = fields["id"]?.string ?? UUID().uuidString.lowercased()
        forDue = FinanceJSON.day(fields["forDue"]) ?? ""
        paidOn = FinanceJSON.day(fields["paidOn"]) ?? forDue
        paidAt = FinanceJSON.text(fields["paidAt"])
        amountCents = FinanceJSON.cents(fields["amountCents"])
        partial = fields["partial"]?.bool == true
        clearedOn = FinanceJSON.day(fields["clearedOn"])
    }

    var json: JSONValue {
        var fields = raw
        fields["id"] = .string(id); fields["forDue"] = .string(forDue); fields["paidOn"] = .string(paidOn)
        fields["amountCents"] = FinanceJSON.number(amountCents)
        FinanceJSON.put(&fields, "paidAt", paidAt.map(JSONValue.string))
        FinanceJSON.put(&fields, "partial", partial ? true : nil)
        FinanceJSON.put(&fields, "clearedOn", clearedOn.map(JSONValue.string))
        return .object(fields)
    }
}

public struct FinanceBill: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable { case bill, subscription }
    /// Paused: out of the budget for now; cancelled: for good. (Any other stored status counts as active.)
    public enum Status: String, CaseIterable, Sendable { case active, paused, cancelled }

    public var id: String
    public var name: String
    public var kind: Kind
    public var amountCents: Int
    public var frequency: BillSchedule.Frequency
    /// Any one due date; the schedule repeats from it.
    public var dueDate: String
    public var categoryID: String?
    public var autopay: Bool
    public var status: Status
    public var cancelledOn: String?
    public var notes: String?
    public var payments: [BillPayment]
    var raw: [String: JSONValue] = [:]

    public init(id: String = UUID().uuidString.lowercased(), name: String, kind: Kind = .bill, amountCents: Int,
                frequency: BillSchedule.Frequency = .monthly, dueDate: String, categoryID: String? = nil, autopay: Bool = false,
                status: Status = .active, cancelledOn: String? = nil, notes: String? = nil, payments: [BillPayment] = []) {
        self.id = id; self.name = name; self.kind = kind; self.amountCents = amountCents; self.frequency = frequency
        self.dueDate = dueDate; self.categoryID = categoryID; self.autopay = autopay; self.status = status
        self.cancelledOn = cancelledOn; self.notes = notes; self.payments = payments
    }

    public init(id: String, fields: [String: JSONValue]) {
        self.id = id
        raw = fields
        name = fields["name"]?.string ?? ""
        kind = fields["kind"]?.string == "subscription" ? .subscription : .bill
        amountCents = FinanceJSON.cents(fields["amountCents"])
        frequency = fields["frequency"]?.string.flatMap(BillSchedule.Frequency.init) ?? .monthly
        dueDate = FinanceJSON.day(fields["dueDate"]) ?? ""
        categoryID = FinanceJSON.text(fields["categoryId"])
        autopay = fields["autopay"]?.bool == true
        status = Self.status(fields["status"]?.string)
        cancelledOn = FinanceJSON.day(fields["cancelledOn"])
        notes = FinanceJSON.text(fields["notes"])
        payments = (fields["payments"]?.array ?? []).compactMap { $0.object.map(BillPayment.init) }
    }

    static func status(_ stored: String?) -> Status { stored == "paused" ? .paused : stored == "cancelled" ? .cancelled : .active }

    /// The record as Chronicles keeps it: everything it came with, what was changed here put over it.
    public var fields: [String: JSONValue] {
        var fields = raw
        fields["name"] = .string(name); fields["kind"] = .string(kind.rawValue)
        fields["amountCents"] = FinanceJSON.number(amountCents); fields["frequency"] = .string(frequency.rawValue)
        fields["dueDate"] = .string(dueDate)
        // A status of its own that reads as this one (an old "review") stays as it was
        if Self.status(raw["status"]?.string) != status || raw["status"] == nil { fields["status"] = .string(status.rawValue) }
        FinanceJSON.put(&fields, "categoryId", categoryID.map(JSONValue.string))
        FinanceJSON.put(&fields, "autopay", autopay ? true : nil)
        FinanceJSON.put(&fields, "cancelledOn", cancelledOn.map(JSONValue.string))
        FinanceJSON.put(&fields, "notes", notes.map(JSONValue.string))
        FinanceJSON.put(&fields, "payments", payments.isEmpty && raw["payments"] == nil ? nil : .array(payments.map(\.json)))
        return fields
    }

    /// Its due dates, worked out the way Smith already works them out for Today.
    public var schedule: BillSchedule {
        BillSchedule(id: id, name: name, isSubscription: kind == .subscription, frequency: frequency, anchorDue: dueDate,
                     autopay: autopay, paused: status != .active, paidDues: [])
    }
}

// MARK: budget and spending

public struct BudgetCategory: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Budgeted a month.
    public var monthlyPlannedCents: Int
    public var order: Double
    public var archived: Bool
    var raw: [String: JSONValue] = [:]

    public init(id: String = UUID().uuidString.lowercased(), name: String, monthlyPlannedCents: Int = 0, order: Double, archived: Bool = false) {
        self.id = id; self.name = name; self.monthlyPlannedCents = monthlyPlannedCents; self.order = order; self.archived = archived
    }

    public init(id: String, fields: [String: JSONValue]) {
        self.id = id
        raw = fields
        name = fields["name"]?.string ?? ""
        monthlyPlannedCents = FinanceJSON.cents(fields["monthlyPlannedCents"])
        order = fields["order"]?.double ?? 0
        archived = fields["archived"]?.bool == true
    }

    public var fields: [String: JSONValue] {
        var fields = raw
        fields["name"] = .string(name); fields["monthlyPlannedCents"] = FinanceJSON.number(monthlyPlannedCents)
        fields["order"] = .number(order)
        FinanceJSON.put(&fields, "archived", archived ? true : nil)
        return fields
    }

    /// Chronicles' starter set.
    public static let starterNames = ["Housing", "Utilities", "Subscriptions", "Insurance", "Transportation", "Groceries",
                                      "Dining out", "Debt payments", "Other"]
}

public struct FinanceExpense: Equatable, Sendable, Identifiable {
    public var id: String
    public var date: String
    public var description: String
    public var amountCents: Int
    public var categoryID: String?
    /// When it was logged (the record's own time), what the balance counts from.
    public var createdAt: String?
    var raw: [String: JSONValue] = [:]

    public init(id: String = UUID().uuidString.lowercased(), date: String, description: String, amountCents: Int,
                categoryID: String? = nil, createdAt: String? = nil) {
        self.id = id; self.date = date; self.description = description; self.amountCents = amountCents
        self.categoryID = categoryID; self.createdAt = createdAt
    }

    public init(id: String, fields: [String: JSONValue], createdAt: String?) {
        self.id = id
        raw = fields
        date = FinanceJSON.day(fields["date"]) ?? ""
        description = fields["description"]?.string ?? ""
        amountCents = FinanceJSON.cents(fields["amountCents"])
        categoryID = FinanceJSON.text(fields["categoryId"])
        self.createdAt = createdAt
    }

    public var fields: [String: JSONValue] {
        var fields = raw
        fields["date"] = .string(date); fields["description"] = .string(description)
        fields["amountCents"] = FinanceJSON.number(amountCents)
        FinanceJSON.put(&fields, "categoryId", categoryID.map(JSONValue.string))
        return fields
    }
}

// MARK: savings, debts and goals

/// How often a debt payment is due.
public enum DebtPeriod: String, CaseIterable, Sendable {
    case week, twoWeeks, month, quarter, year

    public var label: String {
        switch self { case .week: "Weekly"; case .twoWeeks: "Every two weeks"; case .month: "Monthly"; case .quarter: "Quarterly"; case .year: "Yearly" }
    }
    public var perYear: Int { switch self { case .week: 52; case .twoWeeks: 26; case .month: 12; case .quarter: 4; case .year: 1 } }
    /// "a month", "a two weeks": what a payment is per.
    public var per: String {
        switch self { case .week: "week"; case .twoWeeks: "two weeks"; case .month: "month"; case .quarter: "quarter"; case .year: "year" }
    }
}

public struct SavingsEntry: Equatable, Sendable, Identifiable {
    public var id: String
    public var date: String
    /// Positive: added (or, on a debt, paid); negative: taken out (or charged).
    public var amountCents: Int
    public var note: String?
    var raw: [String: JSONValue] = [:]

    public init(id: String = UUID().uuidString.lowercased(), date: String, amountCents: Int, note: String? = nil) {
        self.id = id; self.date = date; self.amountCents = amountCents; self.note = note
    }

    init(_ fields: [String: JSONValue]) {
        raw = fields
        id = fields["id"]?.string ?? UUID().uuidString.lowercased()
        date = FinanceJSON.day(fields["date"]) ?? ""
        amountCents = FinanceJSON.cents(fields["amountCents"])
        note = FinanceJSON.text(fields["note"])
    }

    var json: JSONValue {
        var fields = raw
        fields["id"] = .string(id); fields["date"] = .string(date); fields["amountCents"] = FinanceJSON.number(amountCents)
        FinanceJSON.put(&fields, "note", note.map(JSONValue.string))
        return .object(fields)
    }
}

/// A savings fund, or a debt (the same table, `kind: 'debt'`).
public struct SavingsPot: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var targetCents: Int?
    public var entries: [SavingsEntry]
    public var archived: Bool
    public var isDebt: Bool
    /// A debt's principal: what was owed when it was started.
    public var startCents: Int?
    /// A debt's interest rate, % a year.
    public var aprPct: Double?
    public var paymentCents: Int?
    public var paymentPeriod: DebtPeriod?
    /// How many payments it was set up over, when given instead of the payment.
    public var paymentCount: Int?
    var raw: [String: JSONValue] = [:]

    public init(id: String = UUID().uuidString.lowercased(), name: String, targetCents: Int? = nil, entries: [SavingsEntry] = [],
                isDebt: Bool = false, startCents: Int? = nil, aprPct: Double? = nil, paymentCents: Int? = nil,
                paymentPeriod: DebtPeriod? = nil, paymentCount: Int? = nil) {
        self.id = id; self.name = name; self.targetCents = targetCents; self.entries = entries; self.archived = false
        self.isDebt = isDebt; self.startCents = startCents; self.aprPct = aprPct; self.paymentCents = paymentCents
        self.paymentPeriod = paymentPeriod; self.paymentCount = paymentCount
    }

    public init(id: String, fields: [String: JSONValue]) {
        self.id = id
        raw = fields
        name = fields["name"]?.string ?? ""
        targetCents = FinanceJSON.optionalCents(fields["targetCents"]).flatMap { $0 > 0 ? $0 : nil }
        entries = (fields["entries"]?.array ?? []).compactMap { $0.object.map(SavingsEntry.init) }
        archived = fields["archived"]?.bool == true
        isDebt = fields["kind"]?.string == "debt"
        startCents = FinanceJSON.optionalCents(fields["startCents"])
        aprPct = fields["aprPct"]?.double
        paymentCents = FinanceJSON.optionalCents(fields["paymentCents"])
        paymentPeriod = fields["paymentPeriod"]?.string.flatMap(DebtPeriod.init)
        paymentCount = fields["paymentCount"]?.double.map { Int($0) }
    }

    public var fields: [String: JSONValue] {
        var fields = raw
        fields["name"] = .string(name)
        fields["entries"] = .array(entries.map(\.json))
        FinanceJSON.put(&fields, "targetCents", targetCents.map(FinanceJSON.number))
        FinanceJSON.put(&fields, "archived", archived ? true : nil)
        FinanceJSON.put(&fields, "kind", isDebt ? "debt" : nil)
        if isDebt || raw["startCents"] != nil {
            FinanceJSON.put(&fields, "startCents", startCents.map(FinanceJSON.number))
            FinanceJSON.put(&fields, "aprPct", aprPct.map(JSONValue.number))
            FinanceJSON.put(&fields, "paymentCents", paymentCents.map(FinanceJSON.number))
            FinanceJSON.put(&fields, "paymentPeriod", paymentPeriod.map { .string($0.rawValue) })
            FinanceJSON.put(&fields, "paymentCount", paymentCount.map { .number(Double($0)) })
        }
        return fields
    }
}

public struct FinanceGoal: Equatable, Sendable, Identifiable {
    public enum Status: String, CaseIterable, Sendable { case active, achieved, paused }

    public var id: String
    public var name: String
    public var targetCents: Int
    public var targetDate: String?
    /// Progress from this fund's balance when set…
    public var savingsPotID: String?
    /// …otherwise from this amount typed in.
    public var currentCents: Int?
    public var status: Status
    public var notes: String?
    var raw: [String: JSONValue] = [:]

    public init(id: String = UUID().uuidString.lowercased(), name: String, targetCents: Int, targetDate: String? = nil,
                savingsPotID: String? = nil, currentCents: Int? = nil, status: Status = .active, notes: String? = nil) {
        self.id = id; self.name = name; self.targetCents = targetCents; self.targetDate = targetDate
        self.savingsPotID = savingsPotID; self.currentCents = currentCents; self.status = status; self.notes = notes
    }

    public init(id: String, fields: [String: JSONValue]) {
        self.id = id
        raw = fields
        name = fields["name"]?.string ?? ""
        targetCents = FinanceJSON.cents(fields["targetCents"])
        targetDate = FinanceJSON.day(fields["targetDate"])
        savingsPotID = FinanceJSON.text(fields["savingsPotId"])
        currentCents = FinanceJSON.optionalCents(fields["currentCents"])
        status = fields["status"]?.string.flatMap(Status.init) ?? .active
        notes = FinanceJSON.text(fields["notes"])
    }

    public var fields: [String: JSONValue] {
        var fields = raw
        fields["name"] = .string(name); fields["targetCents"] = FinanceJSON.number(targetCents); fields["status"] = .string(status.rawValue)
        FinanceJSON.put(&fields, "targetDate", targetDate.map(JSONValue.string))
        FinanceJSON.put(&fields, "savingsPotId", savingsPotID.map(JSONValue.string))
        FinanceJSON.put(&fields, "currentCents", currentCents.map(FinanceJSON.number))
        FinanceJSON.put(&fields, "notes", notes.map(JSONValue.string))
        return fields
    }
}

// MARK: the balance and income settings

/// What they had to spend when they last set it (the sealed setting `financeBalance`).
public struct BalanceSnapshot: Equatable, Sendable {
    public var amountCents: Int
    /// When it was set (ISO, with milliseconds, as Chronicles writes it).
    public var setAt: String

    public init(amountCents: Int, setAt: String) { self.amountCents = amountCents; self.setAt = setAt }

    init?(_ value: JSONValue?) {
        guard let value, let setAt = value["setAt"]?.string, let amount = FinanceJSON.optionalCents(value["amountCents"]) else { return nil }
        self.init(amountCents: amount, setAt: setAt)
    }

    var json: JSONValue { ["amountCents": FinanceJSON.number(amountCents), "setAt": .string(setAt)] }

    /// The moment now, as Chronicles' browser writes one ("2026-12-14T10:00:00.000Z").
    public static func now(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

/// Everything the Finance screen shows, opened.
public struct FinanceBook: Equatable, Sendable {
    public var bills: [FinanceBill] = []
    public var categories: [BudgetCategory] = []
    public var expenses: [FinanceExpense] = []
    public var goals: [FinanceGoal] = []
    /// Savings funds and debts together, as Chronicles keeps them.
    public var pots: [SavingsPot] = []
    public var balance: BalanceSnapshot?
    /// Expected income a month (the sealed setting `financeIncome`), nil until set.
    public var incomeCents: Int?

    public init() {}

    public var funds: [SavingsPot] { pots.filter { !$0.isDebt } }
    public var debts: [SavingsPot] { pots.filter(\.isDebt) }
    /// The categories in their order.
    public var sortedCategories: [BudgetCategory] {
        categories.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }
    public func categoryName(_ id: String?) -> String? { id.flatMap { id in categories.first { $0.id == id }?.name } }
}
