import Foundation

// Writes to Chronicles, the same shapes Chronicles itself saves
// (client/src/utils/chatSaveFields.ts, services/api.ts doses, utils/habits.ts,
// utils/finance.ts markBillPaid). Every update re-reads the record first:
// Chronicles keeps whichever save comes last.

/// How to put something back, within the server's undo window for new entries.
public enum UndoAction: Sendable, Equatable {
    case deleteEntry(id: Int)
    case restoreEntry(id: Int, content: String, metadata: JSONValue)
    case restoreDose(uuid: String, date: String, previous: JSONValue?)
    /// Takes one check-in back off a habit's day (other check-ins made since stay).
    case uncheckHabit(habitID: Int, day: String)
    /// Puts back just these custom fields on an entry (nil = the field wasn't there),
    /// leaving whatever else was changed on it since.
    case restoreFields(id: Int, fields: [String: JSONValue?])
    case removeBillPayment(billID: String, paymentID: String)
    /// Puts back an entry the AI app deleted, from the copy Chronicles kept (same id).
    case restoreDeleted(changeID: Int)
    /// Several at once (a dose and the Meals row it added), undone last first.
    indirect case all([UndoAction])
}

/// Some parts of a several-part undo couldn't be put back; the others were.
public struct UndoIncomplete: LocalizedError, Equatable, Sendable {
    /// The parts that are still as Smith changed them.
    public var failed: [UndoAction]
    /// How many parts were put back.
    public var undone: Int

    /// The failed parts in words ("the entry with id 12", "a dose"), for the screen and the model:
    /// ids and kinds only, never the server's own text.
    public var failedWords: [String] {
        failed.map { action in
            switch action {
            case .deleteEntry(let id), .restoreEntry(let id, _, _), .restoreFields(let id, _): "the entry with id \(id)"
            case .restoreDose: "a dose"
            case .uncheckHabit: "a habit check-in"
            case .removeBillPayment: "a bill payment"
            case .restoreDeleted: "a deleted entry"
            case .all: "a group of changes"
            }
        }
    }

    public var errorDescription: String? {
        "\(undone) of \(undone + failed.count) changes were put back. Still as Smith changed them: \(failedWords.joined(separator: ", ")). You can change those in Chronicles."
    }
    public var forModel: String { errorDescription ?? "" }
}

public struct WriteResult: Sendable, Equatable {
    /// What happened, for Smith to say ("Logged oatmeal for breakfast.")
    public var summary: String
    public var undo: UndoAction?
    /// How long the Undo stays good; nil = the usual two minutes.
    public var keepFor: TimeInterval?
    public init(summary: String, undo: UndoAction?, keepFor: TimeInterval? = nil) { self.summary = summary; self.undo = undo; self.keepFor = keepFor }
}

public struct ChroniclesWriter: Sendable {
    public let client: ChroniclesClient
    public let session: ChroniclesSession
    public init(client: ChroniclesClient, session: ChroniclesSession) { self.client = client; self.session = session }

    // MARK: entries

    /// `owned`: Smith's own record (memories, letters, summaries), which it may edit and delete later.
    public func createEntry(content: String, metadata: JSONValue, owned: Bool = false, now: Date = Date()) async throws -> Int {
        let ids = try await client.call("POST", "/api/entries/ids", ["count": 1], session).body["ids"]?.array ?? []
        guard let id = ids.first?.int else { throw ChroniclesError.server(500, "No entry id") }
        var meta = metadata.object ?? [:]
        if meta["_createdAt"] == nil {
            meta["_createdAt"] = .string(SmithRecord.iso.string(from: now))
        }
        let enc = try ChroniclesCrypto.encryptPost(content: content, metadata: .object(meta), id: id, key: session.key)
        var body: [String: JSONValue] = [
            "id": .number(Double(id)), "format": 3, "isEncrypted": true,
            "contentEncrypted": .string(enc.contentEncrypted), "contentIv": .string(enc.contentIv),
            "metadataEncrypted": .string(enc.metadataEncrypted), "metadataIv": .string(enc.metadataIv),
        ]
        if owned { body["assistantOwned"] = true }
        try await client.call("POST", "/api/entries", .object(body), session)
        return id
    }

    /// One entry read fresh and opened.
    public func readEntry(id: Int) async throws -> (content: String, metadata: JSONValue) {
        let row = try await client.call("GET", "/api/entries/\(id)", nil, session).body
        guard let current = client.decryptEntry(row, session) else { throw ChroniclesError.notFound("That entry couldn’t be opened.") }
        return (current.content, current.metadata)
    }

    /// Fresh read, change, save. Returns the entry as it was (for undo).
    public func updateEntry(id: Int, change: (inout String, inout [String: JSONValue]) throws -> Void) async throws -> (content: String, metadata: JSONValue) {
        let current = try await readEntry(id: id)
        var content = current.content
        var meta = current.metadata.object ?? [:]
        try change(&content, &meta)
        let enc = try ChroniclesCrypto.encryptPost(content: content, metadata: .object(meta), id: id, key: session.key)
        try await client.call("PUT", "/api/entries/\(id)", [
            "format": 3,
            "contentEncrypted": .string(enc.contentEncrypted), "contentIv": .string(enc.contentIv),
            "metadataEncrypted": .string(enc.metadataEncrypted), "metadataIv": .string(enc.metadataIv),
        ], session)
        return (current.content, current.metadata)
    }

    /// Creates one of Smith's topics, sealed the way Chronicles seals topics
    /// (reserve an id, seal {name, icon} to it, then create). Returns its id.
    /// `taken`: topic ids already in use. The name is sealed to whatever id the server
    /// reserves; were that the Journal topic's id, the journal would become "Smith memories".
    public func createTopic(named name: String, taken: Set<Int> = []) async throws -> Int {
        let ids = try await client.call("POST", "/api/topics/ids", ["count": 1], session).body["ids"]?.array ?? []
        guard let id = ids.first?.int else { throw ChroniclesError.server(500, "No topic id") }
        guard id >= 1, !taken.contains(id) else { throw ChroniclesError.server(500, "Chronicles offered a topic id that is already in use") }
        let sealed = try ChroniclesCrypto.sealRecord(kind: ChroniclesCrypto.RecordKind.topic, id: ChroniclesCrypto.topicRecordID(id),
                                                     record: ["name": .string(name), "icon": .null], key: session.key)
        let answer = try await client.call("POST", "/api/topics", [
            "id": .number(Double(id)), "payload": .string(sealed.payload), "iv": .string(sealed.iv), "format": 2,
        ], session, allow: [200, 201]).body
        // The answer must be for the id the name was sealed to
        guard answer["id"]?.int == id else { throw ChroniclesError.server(500, "Topic answer doesn’t match") }
        return id
    }

    // MARK: wellness

    /// Today's wellness check-in (Chronicles' wellness card): the fields given are
    /// set, `addWater` glasses added; everything else on the card is left as it is.
    /// Creates the day's check-in the way Chronicles does when there isn't one.
    public func saveWellness(entryID: Int?, day: String, set: [String: JSONValue], addWater: Int, topicID: Int?) async throws -> UndoAction {
        func water(_ current: Int) -> JSONValue { .number(Double(max(0, min(20, current + addWater)))) }
        if let id = entryID {
            let old = try await updateEntry(id: id) { _, meta in
                var cf = meta["_customFields"]?.object ?? [:]
                for (k, v) in set { cf[k] = v }
                if addWater != 0 { cf["waterGlasses"] = water(cf["waterGlasses"]?.int ?? 0) }
                meta["_customFields"] = .object(cf)
            }
            let before = old.metadata["_customFields"]?.object ?? [:]
            var touched = Set(set.keys)
            if addWater != 0 { touched.insert("waterGlasses") }
            return .restoreFields(id: id, fields: Dictionary(uniqueKeysWithValues: touched.map { ($0, before[$0]) }))
        }
        var cf: [String: JSONValue] = ["date": .string(day), "waterGlasses": 0, "waterGoal": 8, "moodScore": 0,
                                       "sleepHours": 0, "sleepQuality": 0, "periodToday": false, "flowIntensity": ""]
        for (k, v) in set { cf[k] = v }
        if addWater != 0 { cf["waterGlasses"] = water(0) }
        var meta: [String: JSONValue] = ["_widgetType": "wellness-checkin", "_customFields": .object(cf)]
        if let topicID { meta["_taxonomyId"] = .number(Double(topicID)) }
        let id = try await createEntry(content: "", metadata: .object(meta))
        return .deleteEntry(id: id)
    }

    // MARK: Smith's records

    public func createSmithRecord(_ record: SmithRecord, topicID: Int) async throws -> Int {
        let e = record.entry(topicID: topicID)
        return try await createEntry(content: e.content, metadata: e.metadata, owned: true)
    }

    /// `theirs`: an entry the person wrote in Chronicles. Its text and Smith's fields are
    /// updated; everything else on it (its own fields) stays, and it stays theirs. Its topic
    /// stays too, unless `move`: then it goes to `topicID` (from one of Smith's old topics).
    public func updateSmithRecord(entryID: Int, _ record: SmithRecord, topicID: Int, theirs: Bool = false, move: Bool = false) async throws {
        let e = record.entry(topicID: topicID)
        _ = try await updateEntry(id: entryID) { content, meta in
            let before = EntryTags.of(meta["_customFields"])
            // A memory with tags of its own: those are its tags (read from here, changed by Smith or
            // by them). Anything else (an older untagged note, a letter, summary or reminder) only
            // adds what it needs alongside the tags already on the entry
            let tags = { () -> [String] in
                if case .fact(let f) = record, f.tags != nil { return record.tags }
                return record.tags.reduce(before) { EntryTags.adding($1, to: $0) }
            }()
            if theirs {
                if SmithRecord.text(fromHTML: content) != record.text { content = e.content }
                var cf = meta["_customFields"]?.object ?? [:]
                for (k, v) in e.metadata["_customFields"]?.object ?? [:] where k != "smithKind" && k != "smithId" { cf[k] = v }
                cf["tags"] = tags.isEmpty ? nil : .array(tags.map { .string($0) })
                meta["_customFields"] = .object(cf)
                if move { meta["_taxonomyId"] = .number(Double(topicID)) }
                return
            }
            content = e.content
            // Keep whatever else Chronicles stored on the entry; replace Smith's fields
            meta["_taxonomyId"] = .number(Double(topicID))
            var cf = (meta["_customFields"]?.object ?? [:]).filter { !SmithRecord.fieldKeys.contains($0.key) }
            for (k, v) in e.metadata["_customFields"]?.object ?? [:] { cf[k] = v }
            cf["tags"] = tags.isEmpty ? nil : .array(tags.map { .string($0) })
            meta["_customFields"] = .object(cf)
        }
    }

    /// A record of a plan change, from the old "Smith changes" topic to AI Memory, tagged as one.
    public func moveChangeRecord(entryID: Int, topicID: Int) async throws {
        _ = try await updateEntry(id: entryID) { _, meta in
            meta["_taxonomyId"] = .number(Double(topicID))
            var cf = meta["_customFields"]?.object ?? [:]
            if cf["smithKind"] == nil { cf["smithKind"] = "planChange" }
            cf["tags"] = .array(EntryTags.adding(MemoryTags.change, to: EntryTags.of(meta["_customFields"])).map { .string($0) })
            meta["_customFields"] = .object(cf)
        }
    }

    /// A task ticked done, in progress or back to to-do (Chronicles' taskFieldsForStatus).
    public func setTaskStatus(id: Int, status: String) async throws {
        _ = try await updateEntry(id: id) { _, meta in ChroniclesShapes.setTaskStatus(&meta, to: status) }
    }

    /// The priorities list read fresh, changed, saved. `change` returns nil to leave it as it is
    /// (then false: nothing was changed).
    @discardableResult
    public func updatePriorities(entryID: Int, _ change: @Sendable ([PriorityList.Item]) -> [PriorityList.Item]?) async throws -> Bool {
        var changed = false
        _ = try await updateEntry(id: entryID) { _, meta in
            var cf = meta["_customFields"]?.object ?? [:]
            guard let list = change(PriorityList.items(from: cf["priorities"])) else { return }
            cf["priorities"] = ChroniclesShapes.priorities(list)
            meta["_customFields"] = .object(cf)
            changed = true
        }
        return changed
    }

    /// The Wins list read fresh, changed, saved: its items and, as Chronicles keeps
    /// it, its text ("Wins: 11/25/2026" over the wins as a list).
    @discardableResult
    public func updateWins(entryID: Int, _ change: @Sendable ([WinsList.Item]) -> [WinsList.Item]?) async throws -> Bool {
        var changed = false
        _ = try await updateEntry(id: entryID) { content, meta in
            var cf = meta["_customFields"]?.object ?? [:]
            let items = (cf["wins"]?.array ?? []).compactMap { i -> WinsList.Item? in
                guard let id = i["id"]?.string, let t = i["text"]?.string else { return nil }
                return .init(id: id, text: t)
            }
            guard let list = change(items) else { return }
            cf["wins"] = ChroniclesShapes.wins(list)
            meta["_customFields"] = .object(cf)
            let title = content.range(of: #"Wins: \d{2}/\d{2}/\d{4}"#, options: .regularExpression).map { String(content[$0]) } ?? "Wins"
            content = ChroniclesShapes.winsContent(title: title, list)
            changed = true
        }
        return changed
    }

    /// The shopping list read fresh, changed, saved (its notes and recipes stay as they are).
    @discardableResult
    public func updateShopping(entryID: Int, _ change: @Sendable ([ShoppingList.Item]) -> [ShoppingList.Item]?) async throws -> Bool {
        var changed = false
        _ = try await updateEntry(id: entryID) { _, meta in
            var cf = meta["_customFields"]?.object ?? [:]
            let raw = cf["items"]?.array ?? []
            let items = raw.compactMap { i -> ShoppingList.Item? in
                guard let id = i["id"]?.string, let n = i["name"]?.string else { return nil }
                return .init(id: id, name: n, category: i["category"]?.string ?? "other", checked: i["checked"]?.bool ?? false)
            }
            guard let list = change(items) else { return }
            cf["items"] = .array(list.map { ["id": .string($0.id), "name": .string($0.name), "category": .string($0.category), "checked": .bool($0.checked)] })
            meta["_customFields"] = .object(cf)
            changed = true
        }
        return changed
    }

    /// A routine session ticked done: an Exercise entry for that slot, as Chronicles
    /// logs it (linked by `_routineLink`). Returns the new entry's id.
    public func logRoutineSession(_ r: Routine, day: String, time: String, exerciseTopicID: Int, now: Date = Date()) async throws -> Int {
        let key = r.linkKey(day: day, time: time)
        let meta: JSONValue = ["_taxonomyId": .number(Double(exerciseTopicID)), "_routineLink": .string(key),
                               "_customFields": .object(r.sessionFields(day: day, time: time))]
        return try await createEntry(content: ChroniclesShapes.html(r.sessionTitle), metadata: meta, now: now)
    }

    /// Deletes one of their entries. Chronicles keeps a copy they can put back for two
    /// weeks, and for two minutes the AI app can put it back itself (Undo). Returns
    /// that copy's id, nil if Chronicles didn't say (then there's nothing to undo with).
    public func deleteEntry(id: Int) async throws -> Int? {
        try await client.call("DELETE", "/api/entries/\(id)", nil, session).body["keptChangeId"]?.int
    }

    public func deleteSmithRecord(entryID: Int) async throws {
        try await client.call("DELETE", "/api/entries/\(entryID)", nil, session)
    }

    // MARK: doses

    /// A day's dose records, read afresh and opened.
    func doseRecords(date: String) async throws -> [(uuid: String, record: JSONValue)] {
        let r = try await client.call("GET", "/api/doses?date=\(date)", nil, session)
        return (r.body["records"]?.array ?? []).compactMap { row in
            guard let id = row["id"]?.string, let p = row["payload"]?.string, let iv = row["iv"]?.string,
                  let rid = try? ChroniclesCrypto.doseRecordID(uuid: id, date: date),
                  let rec = try? ChroniclesCrypto.openRecord(kind: ChroniclesCrypto.RecordKind.dose, id: rid, payload: p, iv: iv, keys: session.keys)
            else { return nil }
            return (id, rec)
        }
    }

    /// The dose record for this medication, time and day, if there is one.
    func existingDose(medicationID: Int, scheduledTime: String, date: String) async throws -> (uuid: String, record: JSONValue)? {
        try await doseRecords(date: date).first { _, rec in
            rec["medicationPostId"]?.int == medicationID && rec["scheduledTime"]?.string == scheduledTime && rec["asNeeded"]?.bool != true
        }
    }

    /// The scheduled times of a medication already ticked (taken or skipped) on a day, as
    /// Chronicles has them now. Read afresh so two doses logged one after the other
    /// tick two different times.
    public func tickedDoseTimes(medicationID: Int, date: String) async throws -> Set<String> {
        Set(try await doseRecords(date: date).compactMap { _, rec in
            guard rec["medicationPostId"]?.int == medicationID, rec["asNeeded"]?.bool != true,
                  (rec["status"]?.string ?? "pending") != "pending" else { return nil }
            return (rec["scheduledTime"]?.string).map { String($0.prefix(5)) }
        })
    }

    func putDose(uuid: String, date: String, record: JSONValue) async throws {
        let rid = try ChroniclesCrypto.doseRecordID(uuid: uuid, date: date)
        let sealed = try ChroniclesCrypto.sealRecord(kind: ChroniclesCrypto.RecordKind.dose, id: rid, record: record, key: session.key)
        try await client.call("PUT", "/api/doses/\(uuid)", ["format": 2, "date": .string(date), "payload": .string(sealed.payload), "iv": .string(sealed.iv)], session)
    }

    /// A scheduled dose taken or skipped (one record per medication, time and day — Chronicles' rule).
    public func logDose(medicationID: Int, scheduledTime: String, date: String, status: String, takenAt: String?) async throws -> UndoAction {
        let existing = try await existingDose(medicationID: medicationID, scheduledTime: scheduledTime, date: date)
        let uuid = existing?.uuid ?? UUID().uuidString.lowercased()
        let record: JSONValue = [
            "medicationPostId": .number(Double(medicationID)), "scheduledTime": .string(scheduledTime), "status": .string(status),
            "takenAt": status == "taken" ? .string(takenAt ?? Self.takenAtText(Date())) : .null,
        ]
        try await putDose(uuid: uuid, date: date, record: record)
        return .restoreDose(uuid: uuid, date: date, previous: existing?.record)
    }

    /// An as-needed dose: its own record every time, timed to the second.
    public func logAsNeededDose(medicationID: Int, date: String, now: Date = Date()) async throws -> UndoAction {
        let uuid = UUID().uuidString.lowercased()
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"
        let record: JSONValue = [
            "medicationPostId": .number(Double(medicationID)), "scheduledTime": .string(f.string(from: now)),
            "status": "taken", "takenAt": .string(Self.takenAtText(now)), "asNeeded": true,
        ]
        try await putDose(uuid: uuid, date: date, record: record)
        // No delete for the AI app: undo marks it not taken
        return .restoreDose(uuid: uuid, date: date, previous: nil)
    }

    /// "1:35 PM", the way Chronicles shows a taken time.
    static func takenAtText(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mm a"
        return f.string(from: d)
    }

    // MARK: habits

    /// Adds one check-in for a habit on a day (Chronicles' habitLog: one base-36 count per day).
    ///
    /// The log is one setting holding every habit's history, saved whole. So it is never
    /// started afresh on a guess:
    /// - habits kept from AI: refused (the server may not send the log at all, and a log
    ///   saved from nothing would replace years of check-ins with this one);
    /// - `logExpected` (the app has seen check-ins before) and no log comes back: refused.
    public func checkHabit(habitID: Int, day: String, logExpected: Bool = false) async throws -> UndoAction {
        guard Day.isReal(day) else { throw ChroniclesError.refused("That isn’t a day.") }
        let rows = try await client.call("GET", "/api/settings", nil, session).body.array ?? []
        var privacy: [String: JSONValue] = [:]
        for key in [ChroniclesClient.sealedPrivacyKey, ChroniclesClient.readablePrivacyKey] {
            guard let value = rows.first(where: { $0["key"]?.string == key })?["value"] else { continue }
            privacy[key] = value["ciphertext"] != nil ? (try? ChroniclesCrypto.openSetting(key: key, sealed: value, keys: session.keys)) : value
        }
        if ChroniclesLiveSync.keptFromAI(privacy).features.contains("habits") {
            throw ChroniclesError.refused("Habits are kept from AI in Chronicles, so they can only be checked off there.")
        }
        let sealed = rows.first { $0["key"]?.string == "habitLog" }?["value"]
        if sealed == nil, logExpected {
            throw ChroniclesError.refused("Chronicles didn’t send the habit log, so nothing was changed.")
        }
        let previous = try sealed.map { try ChroniclesCrypto.openSetting(key: "habitLog", sealed: $0, keys: session.keys) } ?? .object([:])
        try await putHabitLog(Self.incrementHabit(previous, habitID: habitID, day: day, by: 1))
        return .uncheckHabit(habitID: habitID, day: day)
    }

    /// The habit log as it is now, opened. Nil when Chronicles has none (or didn't send it).
    func habitLog() async throws -> JSONValue? {
        let rows = try await client.call("GET", "/api/settings", nil, session).body.array ?? []
        let sealed = rows.first { $0["key"]?.string == "habitLog" }?["value"]
        return try sealed.map { try ChroniclesCrypto.openSetting(key: "habitLog", sealed: $0, keys: session.keys) }
    }

    func putHabitLog(_ value: JSONValue) async throws {
        let sealed = try ChroniclesCrypto.sealSetting(key: "habitLog", value: value, mk: session.key)
        try await client.call("PUT", "/api/settings", ["key": "habitLog", "value": sealed], session)
    }

    static func incrementHabit(_ log: JSONValue, habitID: Int, day: String, by delta: Int) -> JSONValue {
        guard Day.isReal(day), let (_, _, d) = Day.parse(day) else { return log }
        var all = log.object ?? [:]
        var months = all[String(habitID)]?.object ?? [:]
        let month = String(day.prefix(7))
        var digits = Array(months[month]?.string ?? "")
        while digits.count < d { digits.append("0") }
        let now = Int(String(digits[d - 1]), radix: 36) ?? 0
        let next = max(0, min(35, now + delta))
        digits[d - 1] = Character(String(next, radix: 36))
        var text = String(digits)
        while text.hasSuffix("0") { text.removeLast() }
        months[month] = .string(text)
        all[String(habitID)] = .object(months)
        return .object(all)
    }

    // MARK: bills

    /// Records a payment for the next unpaid due date (Chronicles' markBillPaid).
    /// The amount is read here, in memory, to record the payment, and goes nowhere else.
    /// `named: false` for a bill marked private: the summary (which the model reads) says "A bill".
    public func markBillPaid(billID: String, today: String, named: Bool = true) async throws -> (summary: String, undo: UndoAction) {
        guard var bill = try await billRecord(billID) else { throw ChroniclesError.notFound("That bill wasn’t found.") }
        let schedule = ExportParser.bills(from: ["bills": [.object(bill.merging(["id": .string(billID)]) { a, _ in a })]]).first
        guard let schedule, let due = schedule.nextUnpaidDue(today: today) else {
            throw ChroniclesError.refused("That bill is already marked paid.")
        }
        let amount = bill["amountCents"]?.double ?? 0
        let paidSoFar = (bill["payments"]?.array ?? []).filter { $0["forDue"]?.string == due }.compactMap { $0["amountCents"]?.double }.reduce(0, +)
        let paymentID = UUID().uuidString.lowercased()
        let payment: JSONValue = [
            "id": .string(paymentID), "forDue": .string(due), "paidOn": .string(today), "paidAt": .string(ISO8601DateFormatter().string(from: Date())),
            "amountCents": .number(max(0, amount - paidSoFar)),
        ]
        bill["payments"] = .array((bill["payments"]?.array ?? []) + [payment])
        try await putBill(billID, .object(bill))
        let name = named ? (bill["name"]?.string ?? "The bill") : "A bill"
        return ("\(name) marked paid for \(Day.short(due)).", .removeBillPayment(billID: billID, paymentID: paymentID))
    }

    /// One bill, read afresh and opened; the list comes in pages, so every page is looked through.
    func billRecord(_ billID: String) async throws -> [String: JSONValue]? {
        var offset = 0
        var pages = 0
        while true {
            pages += 1
            guard pages <= ChroniclesClient.maxPages else { return nil }
            let r = try await client.call("GET", "/api/finance/bills?v=2&offset=\(offset)", nil, session)
            let rows = r.body["records"]?.array ?? []
            if let row = rows.first(where: { $0["id"]?.string == billID }), let p = row["payload"]?.string, let iv = row["iv"]?.string {
                return try ChroniclesCrypto.openRecord(kind: "bills", id: billID, payload: p, iv: iv, keys: session.keys).object
            }
            offset += rows.count
            if r.body["more"]?.bool != true || rows.isEmpty { return nil }
        }
    }

    func putBill(_ id: String, _ record: JSONValue) async throws {
        let sealed = try ChroniclesCrypto.sealRecord(kind: "bills", id: id, record: record, key: session.key)
        try await client.call("PUT", "/api/finance/bills/\(id)", ["payload": .string(sealed.payload), "iv": .string(sealed.iv)], session)
    }

    // MARK: undo

    /// Several parts (`.all`): every part is tried, last first, even when one fails, so one
    /// entry deleted since or one lost request doesn't leave the rest as Smith changed
    /// them. What couldn't be put back is thrown at the end as `UndoIncomplete`. Only a
    /// lock or a key change stops it at once: nothing after that could succeed.
    public func undo(_ action: UndoAction) async throws {
        switch action {
        case .all(let actions):
            var failed: [UndoAction] = []
            var undone = 0
            for a in actions.reversed() {
                do { try await undo(a); undone += 1 }
                catch ChroniclesError.locked { throw ChroniclesError.locked }
                catch ChroniclesError.keyChanged { throw ChroniclesError.keyChanged }
                catch let e as ChroniclesError { if case .rekeying = e { throw e }; failed.append(a) }
                catch let e as UndoIncomplete { failed += e.failed; undone += e.undone }
                catch { failed.append(a) }
            }
            if !failed.isEmpty { throw UndoIncomplete(failed: failed, undone: undone) }
        case .deleteEntry(let id):
            try await client.call("DELETE", "/api/entries/\(id)", nil, session)
        case .restoreEntry(let id, let content, let metadata):
            _ = try await updateEntry(id: id) { c, m in c = content; m = metadata.object ?? [:] }
        case .restoreDose(let uuid, let date, let previous):
            // Back to what it was, or to "not taken" (the AI app never deletes a dose)
            var rec = previous?.object ?? [:]
            if previous == nil {
                rec = try await doseRecords(date: date).first { $0.uuid == uuid }?.record.object ?? [:]
                rec["status"] = "pending"; rec["takenAt"] = .null
            }
            try await putDose(uuid: uuid, date: date, record: .object(rec))
        case .uncheckHabit(let habitID, let day):
            // Read afresh and take one off: putting the whole log back as it was would
            // also wipe every check-in made since (here or in Chronicles)
            // (No log to read: nothing is saved, rather than a log made from nothing)
            guard let log = try await habitLog() else { throw ChroniclesError.notFound("The habit log wasn’t found.") }
            try await putHabitLog(Self.incrementHabit(log, habitID: habitID, day: day, by: -1))
        case .restoreFields(let id, let fields):
            _ = try await updateEntry(id: id) { _, meta in
                var cf = meta["_customFields"]?.object ?? [:]
                for (k, v) in fields { cf[k] = v }
                meta["_customFields"] = .object(cf)
            }
        case .removeBillPayment(let billID, let paymentID):
            guard var bill = try await billRecord(billID) else { return }
            bill["payments"] = .array((bill["payments"]?.array ?? []).filter { $0["id"]?.string != paymentID })
            try await putBill(billID, .object(bill))
        case .restoreDeleted(let changeID):
            try await client.call("POST", "/api/assistant-changes/\(changeID)/restore", [:], session)
        }
    }
}

// MARK: - Shapes (as Chronicles saves them)

public enum ChroniclesShapes {
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Plain text → Chronicles' entry HTML: one <p> per line.
    public static func html(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: true).map { "<p>\(escape(String($0)))</p>" }.joined()
    }

    /// Chronicles' mealForNow.
    public static func mealForNow(_ now: Date = Date(), calendar: Calendar = .current) -> String {
        let h = calendar.component(.hour, from: now)
        if h < 11 { return "breakfast" }
        if h < 15 { return "lunch" }
        if h >= 17 && h < 21 { return "dinner" }
        return "snack"
    }

    public static func hhmm(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// A Meals entry (chatSaveFields' meals shape), names capped at 200 characters.
    public static func meal(name: String, mealType: String?, date: String, time: String, ingredients: String?, topicID: Int,
                            nutrients: [String: Double]? = nil) -> (content: String, metadata: JSONValue) {
        let n = String(name.prefix(200))
        var cf: [String: JSONValue] = [
            "mealDescription": .string(n), "mealType": .string(mealType ?? "snack"), "consumedDate": .string(date),
            "consumedTime": .string(time), "ingredients": .string(ingredients ?? ""), "notes": "",
        ]
        if let nutrients, !nutrients.isEmpty {
            var sources: [String: JSONValue] = [:]
            for (k, v) in nutrients {
                cf[k] = .string(k == "calories" ? String(Int(v.rounded())) : String(v))
                sources[k] = "ai"
            }
            cf["nutrientSource"] = .object(sources)
            let basis = JSONValue.array([.string(n), .string(n), .string(mealType ?? "snack"), .string(ingredients ?? "")])
            let basisText = String(data: (try? basis.encoded(sortedKeys: false)) ?? Data(), encoding: .utf8) ?? ""
            cf["nutritionBasis"] = .string(basisText)
            if nutrients["calories"] != nil { cf["caloriesSource"] = "ai"; cf["calorieBasis"] = .string(basisText) }
        }
        return (html(n), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(cf)])
    }

    /// A task (chatSaveFields' task shape).
    public static func task(title: String, date: String?, time: String?, deadline: String?, priority: String?, goalID: Int?, topicID: Int) -> (content: String, metadata: JSONValue) {
        let t = String(title.prefix(200))
        var cf: [String: JSONValue] = [
            "taskDescription": .string(t), "isCompleted": false, "isInProgress": false, "priority": .string(priority ?? "none"),
            "deadline": .string(deadline ?? ""), "parentGoalId": goalID.map { .number(Double($0)) } ?? .null, "parentMilestoneId": .null,
            "notes": "",
        ]
        if let date { cf["scheduledDate"] = .string(date) }
        if let time { cf["scheduledTime"] = .string(time) }
        return (html(t), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(cf)])
    }

    /// A Media journal entry as Chronicles' own form saves it (utils/media.ts): the title as
    /// the entry's text, the rest in its fields. No cover; Chronicles finds one when asked there.
    public static func media(title: String, type: String, creator: String, album: String, season: String, year: String,
                             genre: String, rating: Double, shelf: String, progress: Int, notes: String,
                             topicID: Int) -> (content: String, metadata: JSONValue) {
        let t = String(title.prefix(200))
        let cf: [String: JSONValue] = [
            "mediaTitle": .string(t), "mediaType": .string(type), "creator": .string(String(creator.prefix(200))),
            "album": .string(String(album.prefix(200))), "season": .string(String(season.prefix(60))),
            "year": .string(String(year.prefix(10))), "genre": .string(String(genre.prefix(100))),
            "rating": .number(rating), "shelf": .string(shelf), "progress": .number(Double(progress)),
            "notes": .string(String(notes.prefix(2000))), "link": "", "cover": .null,
        ]
        return (html(t), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(cf)])
    }

    /// A task moved to another day takes its deadline along: moved by the same number of days, so
    /// the room between the two stays as it was. A task that had no day keeps its deadline unless
    /// the new day is after it (then the deadline is that day). nil: the deadline stays as it is.
    /// (A deadline set in the same change is used as given, never this.)
    public static func movedDeadline(from oldDate: String?, to newDate: String, deadline: String?) -> String? {
        guard let deadline, deadline.count >= 10, Day.isReal(String(deadline.prefix(10))), Day.isReal(newDate) else { return nil }
        let day = String(deadline.prefix(10)), rest = String(deadline.dropFirst(10))
        if let old = oldDate.map({ String($0.prefix(10)) }), Day.isReal(old) {
            let shift = Day.daysBetween(old, newDate)
            return shift == 0 ? nil : Day.addDays(day, shift) + rest
        }
        return day < newDate ? newDate + rest : nil
    }

    /// A task's details changed the way Chronicles' task editor changes them. Only the
    /// keys given are touched; "" clears a field (Chronicles stores "" for none).
    /// Returns the custom-field keys it changed, for undo.
    /// `today`: when given, a new time on a task with no day gives it one (see below).
    @discardableResult
    public static func editTask(_ content: inout String, _ meta: inout [String: JSONValue], _ set: [String: JSONValue],
                                today: String? = nil) -> Set<String> {
        var cf = meta["_customFields"]?.object ?? [:]
        var touched = Set<String>()
        func put(_ k: String, _ v: JSONValue) { cf[k] = v; touched.insert(k) }
        let dayBefore = cf["scheduledDate"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        for (k, v) in set { put(k, v) }
        // Moved to another day: its deadline moves with it (unless this change sets the deadline)
        if set["deadline"] == nil, let newDay = set["scheduledDate"]?.string, !newDay.isEmpty,
           let moved = movedDeadline(from: dayBefore, to: newDay, deadline: cf["deadline"]?.string.flatMap { $0.isEmpty ? nil : $0 }) {
            put("deadline", .string(moved))
        }
        // A time with no day: the deadline's day, or today (Chronicles' editor does the same).
        // Decided here, from the task as it is in Chronicles now with this change applied,
        // so a deadline cleared in the same change is not used, and a day it already has is kept.
        if let today, let t = set["scheduledTime"]?.string, !t.isEmpty, set["scheduledDate"] == nil,
           (cf["scheduledDate"]?.string ?? "").isEmpty {
            let deadline = cf["deadline"]?.string.map { String($0.prefix(10)) }
            put("scheduledDate", .string(deadline.flatMap { Day.isReal($0) ? $0 : nil } ?? today))
        }
        // A new title: the task's name, and its text too when the text was only the old name
        if let title = set["taskDescription"]?.string {
            let old = ExportParser.plainText(fromHTML: content)
            let was = meta["_customFields"]?["taskDescription"]?.string ?? ""
            if old.isEmpty || old == was { content = html(title) }
        }
        // Chronicles' editor rules: no date, no time; neither date nor deadline, no part of the day
        let date = cf["scheduledDate"]?.string ?? "", deadline = cf["deadline"]?.string ?? ""
        if set["scheduledDate"] != nil, date.isEmpty, !(cf["scheduledTime"]?.string ?? "").isEmpty { put("scheduledTime", "") }
        if date.isEmpty, deadline.isEmpty, (set["scheduledDate"] != nil || set["deadline"] != nil),
           !(cf["scheduledPart"]?.string ?? "").isEmpty || !(cf["scheduledPartEnd"]?.string ?? "").isEmpty {
            put("scheduledPart", ""); put("scheduledPartEnd", "")
        }
        meta["_customFields"] = .object(cf)
        return touched
    }

    /// An event or meeting changed: only the keys given. Returns the keys changed.
    @discardableResult
    public static func editEvent(_ content: inout String, _ meta: inout [String: JSONValue], isMeeting: Bool, _ set: [String: JSONValue]) -> Set<String> {
        var cf = meta["_customFields"]?.object ?? [:]
        let nameKey = isMeeting ? "meetingName" : (cf["eventName"] != nil || cf["calendarTitle"] == nil ? "eventName" : "calendarTitle")
        var touched = Set<String>()
        for (k, v) in set {
            let key = k == "title" ? nameKey : k
            cf[key] = v; touched.insert(key)
        }
        if let title = set["title"]?.string {
            let old = ExportParser.plainText(fromHTML: content)
            let was = meta["_customFields"]?[nameKey]?.string ?? ""
            if old.isEmpty || old == was { content = html(title) }
        }
        // An end before a new start would make an event that ends before it begins: it ends that day
        if let start = cf["startDate"]?.string, let end = cf["endDate"]?.string, !end.isEmpty, end < start, set["startDate"] != nil {
            cf["endDate"] = .string(start); touched.insert("endDate")
        }
        meta["_customFields"] = .object(cf)
        return touched
    }

    /// The Priorities list entry's fields (Chronicles' usePriorityList).
    public static func priorities(_ items: [PriorityList.Item]) -> JSONValue {
        .array(items.map { ["id": .string($0.id ?? UUID().uuidString.lowercased()), "text": .string($0.text), "done": .bool($0.done)] })
    }

    public static func wins(_ items: [WinsList.Item]) -> JSONValue {
        .array(items.map { ["id": .string($0.id), "text": .string($0.text)] })
    }

    /// Chronicles' winsContent: the title, then each win as a list item.
    public static func winsContent(title: String, _ items: [WinsList.Item]) -> String {
        let texts = items.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let list = texts.isEmpty ? "" : "<ul>" + texts.map { "<li><p>\(escape($0))</p></li>" }.joined() + "</ul>"
        return "<p>\(escape(title))</p>" + list
    }

    /// A new Wins entry for today ("Wins: 11/25/2026").
    public static func newWins(_ items: [WinsList.Item], day: String, topicID: Int) -> (content: String, metadata: JSONValue) {
        let title = Day.parse(day).map { String(format: "Wins: %02d/%02d/%04d", $0.1, $0.2, $0.0) } ?? "Wins"
        return (winsContent(title: title, items), ["_taxonomyId": .number(Double(topicID)), "_customFields": ["wins": wins(items)]])
    }

    /// A new Priorities entry, titled with today's date the way Chronicles titles it ("Priorities: 11/25/2026").
    public static func newPriorities(_ items: [PriorityList.Item], day: String, topicID: Int) -> (content: String, metadata: JSONValue) {
        let p = Day.parse(day)
        let title = p.map { String(format: "Priorities: %02d/%02d/%04d", $0.1, $0.2, $0.0) } ?? "Priorities"
        return (html(title), ["_taxonomyId": .number(Double(topicID)), "_customFields": ["priorities": priorities(items)]])
    }

    /// Chronicles' taskFieldsForStatus: done / in progress / to do.
    public static func setTaskStatus(_ meta: inout [String: JSONValue], to status: String) {
        var cf = meta["_customFields"]?.object ?? [:]
        cf["isCompleted"] = .bool(status == "done")
        cf["isInProgress"] = .bool(status == "in_progress")
        cf["isInReview"] = false
        if status != "backlog" { cf["isBacklog"] = false }
        meta["_customFields"] = .object(cf)
    }

    /// The nutrition prompt Chronicles' own estimator uses (services/aiAssistant.ts).
    public static let nutritionSystem =
        "You are a nutrition assistant inside a personal health journal. " +
        "For a food, drink or supplement the user logged, estimate the nutrients in the amount described. " +
        "When details are missing, assume a typical single portion (or one dose for a supplement). " +
        "Use 0 for nutrients the item does not contain. " +
        "Reply with only a JSON object containing exactly the requested keys with numeric values, and nothing else."

    public static let nutrientLimits: [(key: String, unit: String, max: Double)] = [
        ("calories", "calories (kcal)", 20000), ("protein", "protein (g)", 1000), ("carbs", "carbs (g)", 2000), ("fat", "fat (g)", 1000),
        ("iron", "iron (mg)", 1000), ("vitaminD", "vitaminD (mcg)", 10000), ("vitaminB12", "vitaminB12 (mcg)", 100000), ("vitaminC", "vitaminC (mg)", 100000),
    ]

    public static func nutritionPrompt(item: String, mealType: String?, ingredients: String?) -> String {
        [
            "Item: \(item)",
            mealType.map { "Logged as: \($0)" } ?? "",
            (ingredients?.isEmpty == false) ? "Ingredients: \(ingredients!)" : "",
            "Estimate these and reply with JSON using exactly these keys: \(nutrientLimits.map(\.unit).joined(separator: ", ")).",
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Chronicles' parseNutrients: every key present, finite and within its limit.
    public static func parseNutrients(_ text: String) -> [String: Double]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              let v = try? JSONValue.parse(Data(text[start...end].utf8)) else { return nil }
        var out: [String: Double] = [:]
        for (key, _, max) in nutrientLimits {
            guard let n = v[key]?.double ?? v[key]?.string.flatMap(Double.init), n.isFinite, n >= 0, n <= max else { return nil }
            out[key] = key == "calories" ? n.rounded() : (abs(n) < 1 ? (n * 100).rounded() / 100 : (n * 10).rounded() / 10)
        }
        return out
    }
}
