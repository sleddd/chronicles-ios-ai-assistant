import Foundation

/// The quick entry's Bill and Spending (Chronicles' QuickFinance): not topics but Budget & bills'
/// own forms, saved as sealed finance records ("bills", "expenses"), never as journal entries.
public enum QuickFinance: String, CaseIterable, Sendable {
    case bill, spending

    /// The name in the topic picker, and Chronicles' icon for it.
    public var name: String { self == .bill ? "Bill" : "Spending" }
    public var icon: String { self == .bill ? "receipt" : "wallet" }
    /// The finance table it is saved in.
    public var recordKind: String { self == .bill ? "bills" : "expenses" }

    /// A budget category to file it under.
    public struct Category: Equatable, Sendable {
        public let id: String
        public let name: String
        public let order: Double
        public init(id: String, name: String, order: Double) { self.id = id; self.name = name; self.order = order }
    }

    static let frequencies = [KindOption("monthly", "Monthly"), KindOption("weekly", "Weekly"), KindOption("biweekly", "Every 2 weeks"),
                              KindOption("quarterly", "Quarterly"), KindOption("yearly", "Yearly"), KindOption("once", "Once")]

    /// The form's rows (BillEditor's and ExpenseForm's card layouts), with the budget categories to pick from.
    public func rows(categories: [Category]) -> [KindRow] {
        let categoryOptions = [KindOption("", "No category")] + categories.map { KindOption($0.id, $0.name) }
        switch self {
        case .bill:
            return [
                KindRow("Name", [.text(key: "name", placeholder: "Rent, Netflix, phone…")]),
                KindRow("Cost", [.money(key: "amount"), .chips(key: "kind", options: [KindOption("bill", "Bill"), KindOption("subscription", "Subscription")])]),
                KindRow("How often", [.chips(key: "frequency", options: Self.frequencies),
                                      .dateTime(caption: "Due", dateKey: "dueDate", timeKey: nil),
                                      .toggle(key: "autopay", caption: "Autopay")]),
                KindRow("Category", [.chips(key: "categoryId", options: categoryOptions)]),
                KindRow("Status", [.chips(key: "status", options: [KindOption("active", "Active"), KindOption("paused", "Paused"), KindOption("cancelled", "Cancelled")])]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "Last 4 of the account, how to cancel…")]),
            ]
        case .spending:
            return [
                KindRow("What", [.text(key: "description", placeholder: "Groceries, gas, takeout…")]),
                KindRow("Amount", [.money(key: "amount")]),
                KindRow("Date", [.dateTime(caption: nil, dateKey: "date", timeKey: nil)]),
                KindRow("Category", [.chips(key: "categoryId", options: categoryOptions)]),
            ]
        }
    }

    /// What the form starts with: a bill, monthly, active; spending today.
    public func defaults(today: String) -> [String: JSONValue] {
        switch self {
        case .bill: return ["kind": "bill", "frequency": "monthly", "status": "active", "autopay": false, "categoryId": ""]
        case .spending: return ["date": .string(today), "categoryId": ""]
        }
    }

    /// The most whole-currency digits an amount may have (under a trillion): far past any
    /// bill, and a 30-digit amount is a typing slip, not money.
    static let maxWholeDigits = 12

    /// "15.99", "$1,250" → cents; nil when it isn't an amount (Chronicles' parseMoney).
    public static func cents(_ text: String) -> Int? {
        let cleaned = text.filter { character in character != "$" && character != "," && !character.isWhitespace }
        let amountPattern = #"^-?(\d{1,\#(maxWholeDigits)}\.?\d{0,2}|\.\d{1,2})$"#
        guard cleaned.range(of: amountPattern, options: .regularExpression) != nil, let amount = Double(cleaned) else { return nil }
        return Int(safelyRounding: amount * 100)
    }

    /// The record to save, or why it can't be saved yet (Chronicles' own checks and words).
    public func record(_ values: [String: JSONValue], today: String) -> Result<JSONValue, Problem> {
        let filled = defaults(today: today).merging(values) { _, given in given }
        func text(_ key: String) -> String { (filled[key]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let amount = Self.cents(text("amount"))
        switch self {
        case .bill:
            guard !text("name").isEmpty else { return .failure(Problem("Give the bill a name")) }
            guard let amount, amount >= 0 else { return .failure(Problem("Enter an amount like 15.99")) }
            guard !text("dueDate").isEmpty else { return .failure(Problem("Pick a due date")) }
            var bill: [String: JSONValue] = [
                "name": .string(text("name")), "kind": .string(text("kind") == "subscription" ? "subscription" : "bill"),
                "amountCents": .number(Double(amount)), "frequency": .string(text("frequency")),
                "dueDate": .string(text("dueDate")), "status": .string(text("status")),
            ]
            if !text("categoryId").isEmpty { bill["categoryId"] = .string(text("categoryId")) }
            if filled["autopay"]?.bool == true { bill["autopay"] = true }
            if text("status") == "cancelled" { bill["cancelledOn"] = .string(today) }
            if !text("notes").isEmpty { bill["notes"] = .string(text("notes")) }
            return .success(.object(bill))
        case .spending:
            guard !text("description").isEmpty, let amount, amount > 0, !text("date").isEmpty else {
                return .failure(Problem("Say what it was, and an amount like 15.99"))
            }
            var expense: [String: JSONValue] = ["date": .string(text("date")), "description": .string(text("description")),
                                                "amountCents": .number(Double(amount))]
            if !text("categoryId").isEmpty { expense["categoryId"] = .string(text("categoryId")) }
            return .success(.object(expense))
        }
    }

    public struct Problem: Error, Equatable, Sendable {
        public let message: String
        init(_ message: String) { self.message = message }
    }

    /// The budget categories as Chronicles lists them: not archived, in their order.
    public static func categories(_ records: [(id: String, record: JSONValue)]) -> [Category] {
        records.compactMap { entry -> Category? in
            guard entry.record["archived"]?.bool != true, let name = entry.record["name"]?.string, !name.isEmpty else { return nil }
            return Category(id: entry.id, name: String(name.prefix(80)), order: entry.record["order"]?.double ?? 0)
        }
        .sorted { $0.order < $1.order }
    }
}
