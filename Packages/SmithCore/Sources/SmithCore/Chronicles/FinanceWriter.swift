import Foundation

// The Finance screen's reads and saves: every finance record and the balance and income
// settings, opened; a record added, changed on a fresh read, or deleted; a setting sealed and
// saved. Chronicles allows these whether or not Budget & bills is shared with AI (keeping it from
// AI keeps it from the companion, not from this screen), keeps the version each change replaces and a copy of each delete, for them to put back from its list of the AI
// app's changes.

extension WriteQueue {
    /// One finance record's read-change-save.
    public static func financeKey(_ kind: FinanceKind, _ id: String) -> String { "finance:\(kind.rawValue):\(id)" }
    /// The balance or the income setting.
    public static func financeSettingKey(_ key: String) -> String { "financeSetting:\(key)" }
}

extension ChroniclesWriter {
    public static let balanceSetting = "financeBalance"
    public static let incomeSetting = "financeIncome"

    /// Every record of one kind, opened: (id, fields, when it was made). One that won't open is left out.
    func financeRecords(_ kind: FinanceKind) async throws -> [(id: String, fields: [String: JSONValue], createdAt: String?)] {
        var records: [(id: String, fields: [String: JSONValue], createdAt: String?)] = []
        _ = try await client.readPages("/api/finance/\(kind.rawValue)", query: [("v", "2")], rowsKey: "records", session) { _, rows in
            for row in rows {
                guard let id = row["id"]?.string, let payload = row["payload"]?.string, let iv = row["iv"]?.string,
                      let opened = try? ChroniclesCrypto.openRecord(kind: kind.rawValue, id: id, payload: payload, iv: iv, keys: session.keys).object
                else { continue }
                records.append((id, opened, row["createdAt"]?.string))
            }
            return .readMore
        }
        return records
    }

    /// Everything the Finance screen shows (whether or not Budget & bills is shared with AI).
    public func financeBook() async throws -> FinanceBook {
        async let bills = financeRecords(.bills)
        async let categories = financeRecords(.budget)
        async let expenses = financeRecords(.expenses)
        async let goals = financeRecords(.goals)
        async let pots = financeRecords(.savings)
        async let settings = client.openedSettings(session)
        var book = FinanceBook()
        book.bills = try await bills.map { FinanceBill(id: $0.id, fields: $0.fields) }
        book.categories = try await categories.map { BudgetCategory(id: $0.id, fields: $0.fields) }
        book.expenses = try await expenses.map { FinanceExpense(id: $0.id, fields: $0.fields, createdAt: $0.createdAt) }
        book.goals = try await goals.map { FinanceGoal(id: $0.id, fields: $0.fields) }
        book.pots = try await pots.map { SavingsPot(id: $0.id, fields: $0.fields) }
        let opened = try await settings
        book.balance = BalanceSnapshot(opened.values[Self.balanceSetting])
        book.incomeCents = opened.values[Self.incomeSetting]?["monthlyCents"].flatMap { FinanceJSON.optionalCents($0) }
        return book
    }

    /// One record read fresh and opened; nil when it isn't there.
    func financeRecord(_ kind: FinanceKind, _ id: String) async throws -> [String: JSONValue]? {
        var found: [String: JSONValue]?
        _ = try await client.readPages("/api/finance/\(kind.rawValue)", query: [("v", "2")], rowsKey: "records", session) { _, rows in
            guard let row = rows.first(where: { $0["id"]?.string == id }), let payload = row["payload"]?.string, let iv = row["iv"]?.string else {
                return .readMore
            }
            found = try ChroniclesCrypto.openRecord(kind: kind.rawValue, id: id, payload: payload, iv: iv, keys: session.keys).object
            return .stop
        }
        return found
    }

    /// A new record under its own id.
    public func addFinance(_ kind: FinanceKind, id: String, fields: [String: JSONValue]) async throws {
        try await putFinanceRecord(kind: kind.rawValue, id: id, record: .object(fields), create: true)
    }

    /// A record changed by `change`, on a fresh read, in its turn: nothing changed meanwhile (here,
    /// in Chronicles) is lost. `change` returning nil saves nothing. Throws notFound when it's gone.
    public func updateFinance(_ kind: FinanceKind, id: String,
                              _ change: @Sendable ([String: JSONValue]) throws -> [String: JSONValue]?) async throws {
        try await WriteQueue.shared.run(WriteQueue.financeKey(kind, id)) {
            guard let current = try await financeRecord(kind, id) else {
                throw ChroniclesError.notFound("That isn’t in Chronicles any more.")
            }
            guard let changed = try change(current), changed != current else { return }
            try await putFinanceRecord(kind: kind.rawValue, id: id, record: .object(changed))
        }
    }

    /// Deletes a record. Chronicles keeps a copy to put back.
    public func deleteFinance(_ kind: FinanceKind, id: String) async throws {
        try await WriteQueue.shared.run(WriteQueue.financeKey(kind, id)) {
            try await client.call("DELETE", "/api/finance/\(kind.rawValue)/\(id)", nil, session)
        }
    }

    /// The current balance, as set now.
    public func setBalance(_ snapshot: BalanceSnapshot) async throws {
        try await putFinanceSetting(Self.balanceSetting, snapshot.json)
    }

    /// The income expected a month.
    public func setIncome(monthlyCents: Int) async throws {
        try await putFinanceSetting(Self.incomeSetting, ["monthlyCents": FinanceJSON.number(monthlyCents)])
    }

    private func putFinanceSetting(_ key: String, _ value: JSONValue) async throws {
        try await WriteQueue.shared.run(WriteQueue.financeSettingKey(key)) {
            let sealed = try ChroniclesCrypto.sealSetting(key: key, value: value, masterKey: session.key)
            try await client.call("PUT", "/api/settings", ["key": .string(key), "value": sealed], session)
        }
    }
}
