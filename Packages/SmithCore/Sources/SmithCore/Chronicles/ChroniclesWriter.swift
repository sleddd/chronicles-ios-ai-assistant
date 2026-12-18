import Foundation

// Writes to Chronicles, the same shapes Chronicles itself saves
// (client/src/utils/chatSaveFields.ts, services/api.ts doses, utils/habits.ts,
// utils/finance.ts markBillPaid). Every update re-reads the record first:
// Chronicles keeps whichever save comes last. And every read-change-save on one
// record takes its turn in `WriteQueue.shared`, so two on the same record (here, from
// another screen, from a tool) never start from the same copy.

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
    /// How long an Undo stays good unless the change says otherwise: Chronicles lets the AI
    /// app take back what it did for two minutes, and Smith stops offering it a little
    /// before then, so an Undo that is shown is one Chronicles still takes. (What Smith
    /// says to them and to the model rounds this to "two minutes".)
    public static let defaultUndoWindow: TimeInterval = 115

    /// What happened, for Smith to say ("Logged oatmeal for breakfast.")
    public var summary: String
    public var undo: UndoAction?
    /// How long the Undo stays good; nil = `defaultUndoWindow`.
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
        var metadataFields = metadata.object ?? [:]
        if metadataFields["_createdAt"] == nil {
            metadataFields["_createdAt"] = .string(SmithRecord.iso.string(from: now))
        }
        let sealedPost = try ChroniclesCrypto.encryptPost(content: content, metadata: .object(metadataFields), id: id, key: session.key)
        var body: [String: JSONValue] = [
            "id": .number(Double(id)), "format": 3, "isEncrypted": true,
            "contentEncrypted": .string(sealedPost.contentEncrypted), "contentIv": .string(sealedPost.contentIv),
            "metadataEncrypted": .string(sealedPost.metadataEncrypted), "metadataIv": .string(sealedPost.metadataIv),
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

    /// Fresh read, change, save, in the entry's turn (see `WriteQueue`). Returns the entry as it was (for undo).
    public func updateEntry(id: Int, change: (inout String, inout [String: JSONValue]) throws -> Void) async throws -> (content: String, metadata: JSONValue) {
        try await WriteQueue.shared.run(WriteQueue.entryKey(id)) {
            let current = try await readEntry(id: id)
            var content = current.content
            var metadataFields = current.metadata.object ?? [:]
            try change(&content, &metadataFields)
            let sealedPost = try ChroniclesCrypto.encryptPost(content: content, metadata: .object(metadataFields), id: id, key: session.key)
            try await client.call("PUT", "/api/entries/\(id)", [
                "format": 3,
                "contentEncrypted": .string(sealedPost.contentEncrypted), "contentIv": .string(sealedPost.contentIv),
                "metadataEncrypted": .string(sealedPost.metadataEncrypted), "metadataIv": .string(sealedPost.metadataIv),
            ], session)
            return (current.content, current.metadata)
        }
    }

    /// An entry edited in the quick entry's form: read fresh, the form put over it
    /// (JournalLibrary.edited keeps what the form doesn't show), saved.
    public func editEntry(id: Int, input: EntryInput, fields: [TopicField]) async throws {
        _ = try await updateEntry(id: id) { content, metadata in
            let fresh = LiveEntry(id: id, content: content, metadata: .object(metadata), createdAt: "", updatedAt: "")
            guard let edited = JournalLibrary.edited(fresh, input: input, fields: fields) else { return }
            content = edited.content
            metadata = edited.metadata.object ?? metadata
        }
    }

    /// An entry starred or not (Chronicles' favourite, `_isFavorite`): read fresh, only that changed.
    public func setEntryFavorite(id: Int, _ isFavorite: Bool) async throws {
        _ = try await updateEntry(id: id) { _, metadata in
            if isFavorite { metadata["_isFavorite"] = true } else { metadata["_isFavorite"] = nil }
        }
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
                                                     record: ["name": .string(name), "icon": SmithTopics.icon(for: name).map { .string($0) } ?? .null], key: session.key)
        let answer = try await client.call("POST", "/api/topics", [
            "id": .number(Double(id)), "payload": .string(sealed.payload), "iv": .string(sealed.iv), "format": 2,
        ], session, allow: [200, 201]).body
        // The answer must be for the id the name was sealed to
        guard answer["id"]?.int == id else { throw ChroniclesError.server(500, "Topic answer doesn’t match") }
        return id
    }

    // MARK: wellness

    /// A day's wellness check-in (Chronicles' wellness card): the fields given are set, `addWater`
    /// glasses added; everything else on the card is left as it is. Smith never makes a wellness
    /// card (the owner, 18 December 2026: "DO NOT CREATE WELLNESS CARDS PERIOD"): with no card for
    /// the day it changes nothing and throws `NoWellnessCard`. They start the card in Chronicles.
    public func saveWellness(entryID: Int?, day: String, set: [String: JSONValue], addWater: Int, topicID: Int?) async throws -> UndoAction {
        guard let id = entryID else { throw NoWellnessCard(day: day) }
        func water(_ current: Int) -> JSONValue { .number(Double(max(0, min(20, current + addWater)))) }
        let previousEntry = try await updateEntry(id: id) { _, metadataFields in
            var customFields = metadataFields["_customFields"]?.object ?? [:]
            for (fieldKey, fieldValue) in set { customFields[fieldKey] = fieldValue }
            if addWater != 0 { customFields["waterGlasses"] = water(customFields["waterGlasses"]?.int ?? 0) }
            metadataFields["_customFields"] = .object(customFields)
        }
        let before = previousEntry.metadata["_customFields"]?.object ?? [:]
        var touched = Set(set.keys)
        if addWater != 0 { touched.insert("waterGlasses") }
        return .restoreFields(id: id, fields: Dictionary(uniqueKeysWithValues: touched.map { ($0, before[$0]) }))
    }

    /// A saved chat brought up to date: its text replaced, still a saved chat.
    public func updateSavedChat(id: Int, content: String) async throws {
        _ = try await updateEntry(id: id) { entryContent, metadataFields in
            entryContent = content
            metadataFields["_widgetType"] = "saved-chat"
        }
    }

    /// There is no wellness card for the day, and Smith never makes one.
    public struct NoWellnessCard: LocalizedError, Equatable {
        public let day: String
        public init(day: String) { self.day = day }
        public var errorDescription: String? {
            "There's no wellness card for \(Day.short(day)) yet, and Smith never makes one. Start it in Chronicles, then it can be filled in here."
        }
    }

    // MARK: Smith's records

    public func createSmithRecord(_ record: SmithRecord, topicID: Int) async throws -> Int {
        let newEntry = record.entry(topicID: topicID)
        return try await createEntry(content: newEntry.content, metadata: newEntry.metadata, owned: true)
    }

    /// `theirs`: an entry the person wrote in Chronicles. Its text and Smith's fields are
    /// updated; everything else on it (its own fields) stays, and it stays theirs. Its topic
    /// stays too, unless `move`: then it goes to `topicID` (from one of Smith's old topics).
    public func updateSmithRecord(entryID: Int, _ record: SmithRecord, topicID: Int, theirs: Bool = false, move: Bool = false) async throws {
        let newEntry = record.entry(topicID: topicID)
        _ = try await updateEntry(id: entryID) { content, metadataFields in
            let before = EntryTags.of(metadataFields["_customFields"])
            // A memory with tags of its own: those are its tags (read from here, changed by Smith or
            // by them). Anything else (an older untagged note, a letter, summary or reminder) only
            // adds what it needs alongside the tags already on the entry
            let tags = { () -> [String] in
                if case .fact(let fact) = record, fact.tags != nil { return record.tags }
                return record.tags.reduce(before) { mergedTags, tag in EntryTags.adding(tag, to: mergedTags) }
            }()
            if theirs {
                if SmithRecord.text(fromHTML: content) != record.text { content = newEntry.content }
                var customFields = metadataFields["_customFields"]?.object ?? [:]
                for (fieldKey, fieldValue) in newEntry.metadata["_customFields"]?.object ?? [:] where fieldKey != "smithKind" && fieldKey != "smithId" { customFields[fieldKey] = fieldValue }
                customFields["tags"] = tags.isEmpty ? nil : .array(tags.map { .string($0) })
                metadataFields["_customFields"] = .object(customFields)
                if move { metadataFields["_taxonomyId"] = .number(Double(topicID)) }
                return
            }
            content = newEntry.content
            // Keep whatever else Chronicles stored on the entry; replace Smith's fields
            metadataFields["_taxonomyId"] = .number(Double(topicID))
            var customFields = (metadataFields["_customFields"]?.object ?? [:]).filter { !SmithRecord.fieldKeys.contains($0.key) }
            for (fieldKey, fieldValue) in newEntry.metadata["_customFields"]?.object ?? [:] { customFields[fieldKey] = fieldValue }
            customFields["tags"] = tags.isEmpty ? nil : .array(tags.map { .string($0) })
            metadataFields["_customFields"] = .object(customFields)
        }
    }

    /// A record of a plan change, from the old "Smith changes" topic to AI Memory, tagged as one.
    public func moveChangeRecord(entryID: Int, topicID: Int) async throws {
        _ = try await updateEntry(id: entryID) { _, metadataFields in
            metadataFields["_taxonomyId"] = .number(Double(topicID))
            var customFields = metadataFields["_customFields"]?.object ?? [:]
            if customFields["smithKind"] == nil { customFields["smithKind"] = "planChange" }
            customFields["tags"] = .array(EntryTags.adding(MemoryTags.change, to: EntryTags.of(metadataFields["_customFields"])).map { .string($0) })
            metadataFields["_customFields"] = .object(customFields)
        }
    }

    /// A task ticked done, in progress or back to to-do (Chronicles' taskFieldsForStatus).
    public func setTaskStatus(id: Int, status: String) async throws {
        _ = try await updateEntry(id: id) { _, metadataFields in ChroniclesShapes.setTaskStatus(&metadataFields, to: status) }
    }

    /// The priorities list read fresh, changed, saved. `change` returns nil to leave it as it is
    /// (then false: nothing was changed).
    @discardableResult
    public func updatePriorities(entryID: Int, _ change: @Sendable ([PriorityList.Item]) -> [PriorityList.Item]?) async throws -> Bool {
        var changed = false
        _ = try await updateEntry(id: entryID) { _, metadataFields in
            var customFields = metadataFields["_customFields"]?.object ?? [:]
            guard let list = change(PriorityList.items(from: customFields["priorities"])) else { return }
            customFields["priorities"] = ChroniclesShapes.priorities(list)
            metadataFields["_customFields"] = .object(customFields)
            changed = true
        }
        return changed
    }

    /// The Wins list read fresh, changed, saved: its items and, as Chronicles keeps
    /// it, its text ("Wins: 11/25/2026" over the wins as a list).
    @discardableResult
    public func updateWins(entryID: Int, _ change: @Sendable ([WinsList.Item]) -> [WinsList.Item]?) async throws -> Bool {
        var changed = false
        _ = try await updateEntry(id: entryID) { content, metadataFields in
            var customFields = metadataFields["_customFields"]?.object ?? [:]
            let items = (customFields["wins"]?.array ?? []).compactMap { win -> WinsList.Item? in
                guard let id = win["id"]?.string, let winText = win["text"]?.string else { return nil }
                return .init(id: id, text: winText)
            }
            guard let list = change(items) else { return }
            customFields["wins"] = ChroniclesShapes.wins(list)
            metadataFields["_customFields"] = .object(customFields)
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
        _ = try await updateEntry(id: entryID) { _, metadataFields in
            var customFields = metadataFields["_customFields"]?.object ?? [:]
            let rawItems = customFields["items"]?.array ?? []
            let items = rawItems.compactMap { shoppingItem -> ShoppingList.Item? in
                guard let id = shoppingItem["id"]?.string, let itemName = shoppingItem["name"]?.string else { return nil }
                return .init(id: id, name: itemName, category: shoppingItem["category"]?.string ?? "other", checked: shoppingItem["checked"]?.bool ?? false)
            }
            guard let list = change(items) else { return }
            customFields["items"] = .array(list.map { ["id": .string($0.id), "name": .string($0.name), "category": .string($0.category), "checked": .bool($0.checked)] })
            metadataFields["_customFields"] = .object(customFields)
            changed = true
        }
        return changed
    }

    /// A routine session ticked done: an Exercise entry for that slot, as Chronicles
    /// logs it (linked by `_routineLink`). Returns the new entry's id.
    public func logRoutineSession(_ routine: Routine, day: String, time: String, exerciseTopicID: Int, now: Date = Date()) async throws -> Int {
        let key = routine.linkKey(day: day, time: time)
        let metadataFields: JSONValue = ["_taxonomyId": .number(Double(exerciseTopicID)), "_routineLink": .string(key),
                               "_customFields": .object(routine.sessionFields(day: day, time: time))]
        return try await createEntry(content: ChroniclesShapes.html(routine.sessionTitle), metadata: metadataFields, now: now)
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
        let response = try await client.call("GET", chroniclesPath("/api/doses", query: [("date", date)]), nil, session)
        return (response.body["records"]?.array ?? []).compactMap { row in
            guard let id = row["id"]?.string, let payload = row["payload"]?.string, let iv = row["iv"]?.string,
                  let recordID = try? ChroniclesCrypto.doseRecordID(uuid: id, date: date),
                  let record = try? ChroniclesCrypto.openRecord(kind: ChroniclesCrypto.RecordKind.dose, id: recordID, payload: payload, iv: iv, keys: session.keys)
            else { return nil }
            return (id, record)
        }
    }

    /// The dose record for this medication, time and day, if there is one.
    func existingDose(medicationID: Int, scheduledTime: String, date: String) async throws -> (uuid: String, record: JSONValue)? {
        try await doseRecords(date: date).first { _, record in
            record["medicationPostId"]?.int == medicationID && record["scheduledTime"]?.string == scheduledTime && record["asNeeded"]?.bool != true
        }
    }

    /// The scheduled times of a medication already ticked (taken or skipped) on a day, as
    /// Chronicles has them now. Read afresh so two doses logged one after the other
    /// tick two different times.
    public func tickedDoseTimes(medicationID: Int, date: String) async throws -> Set<String> {
        Set(try await doseRecords(date: date).compactMap { _, record in
            guard record["medicationPostId"]?.int == medicationID, record["asNeeded"]?.bool != true,
                  (record["status"]?.string ?? "pending") != "pending" else { return nil }
            return (record["scheduledTime"]?.string).map { String($0.prefix(5)) }
        })
    }

    func putDose(uuid: String, date: String, record: JSONValue) async throws {
        let recordID = try ChroniclesCrypto.doseRecordID(uuid: uuid, date: date)
        let sealed = try ChroniclesCrypto.sealRecord(kind: ChroniclesCrypto.RecordKind.dose, id: recordID, record: record, key: session.key)
        try await client.call("PUT", "/api/doses/\(uuid)", ["format": 2, "date": .string(date), "payload": .string(sealed.payload), "iv": .string(sealed.iv)], session)
    }

    /// A scheduled dose taken or skipped (one record per medication, time and day — Chronicles' rule).
    public func logDose(medicationID: Int, scheduledTime: String, date: String, status: String, takenAt: String?) async throws -> UndoAction {
        // In the day's turn: two ticks of the same dose must find the same record, not make two
        try await WriteQueue.shared.run(WriteQueue.dosesKey(day: date)) {
            let existing = try await existingDose(medicationID: medicationID, scheduledTime: scheduledTime, date: date)
            let uuid = existing?.uuid ?? UUID().uuidString.lowercased()
            let record: JSONValue = [
                "medicationPostId": .number(Double(medicationID)), "scheduledTime": .string(scheduledTime), "status": .string(status),
                "takenAt": status == "taken" ? .string(takenAt ?? Self.takenAtText(Date())) : .null,
            ]
            try await putDose(uuid: uuid, date: date, record: record)
            return .restoreDose(uuid: uuid, date: date, previous: existing?.record)
        }
    }

    /// An as-needed dose: its own record every time, timed to the second.
    public func logAsNeededDose(medicationID: Int, date: String, now: Date = Date()) async throws -> UndoAction {
        let uuid = UUID().uuidString.lowercased()
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "HH:mm:ss"
        let record: JSONValue = [
            "medicationPostId": .number(Double(medicationID)), "scheduledTime": .string(formatter.string(from: now)),
            "status": "taken", "takenAt": .string(Self.takenAtText(now)), "asNeeded": true,
        ]
        try await putDose(uuid: uuid, date: date, record: record)
        // No delete for the AI app: undo marks it not taken
        return .restoreDose(uuid: uuid, date: date, previous: nil)
    }

    /// "1:35 PM", the way Chronicles shows a taken time.
    static func takenAtText(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }

    // MARK: habits

    /// Adds one check-in for a habit on a day (Chronicles' habitLog: one base-36 count per day).
    ///
    /// The log is one setting holding every habit's history, saved whole. So it is never
    /// started afresh on a guess:
    /// - habits kept from AI: refused (the server may not send the log at all, and a log
    ///   saved from nothing would replace years of check-ins with this one). Privacy choices
    ///   that are there but won't open count as keeping habits from AI (fail closed);
    /// - `logExpected` (the app has seen check-ins before) and no log comes back: refused;
    /// - a log that is there but won't open: refused (thrown), never saved over.
    public func checkHabit(habitID: Int, day: String, logExpected: Bool = false) async throws -> UndoAction {
        guard Day.isReal(day) else { throw ChroniclesError.refused("That isn’t a day.") }
        return try await WriteQueue.shared.run(WriteQueue.habitLogKey) {
            let previous = try await habitLogToChange(logExpected: logExpected) ?? .object([:])
            try await putHabitLog(Self.incrementHabit(previous, habitID: habitID, day: day, by: 1))
            return .uncheckHabit(habitID: habitID, day: day)
        }
    }

    /// Takes one check-in back off a habit's day, read afresh: putting the whole log back as
    /// it was would also wipe every check-in made since (here or in Chronicles). The same
    /// refusals as `checkHabit`; with no log at all, nothing is saved (rather than a log made
    /// from nothing).
    public func uncheckHabit(habitID: Int, day: String) async throws {
        try await WriteQueue.shared.run(WriteQueue.habitLogKey) {
            guard let log = try await habitLogToChange(logExpected: false) else { throw ChroniclesError.notFound("The habit log wasn’t found.") }
            try await putHabitLog(Self.incrementHabit(log, habitID: habitID, day: day, by: -1))
        }
    }

    /// The habit log as it is now, opened, for a change to it; nil when Chronicles has none.
    /// Refused when habits are kept from AI (or the choices can't be opened), when the log
    /// is expected and missing, or when it is there and won't open.
    func habitLogToChange(logExpected: Bool) async throws -> JSONValue? {
        let opened = try await client.openedSettings(session)
        let privacyUnreadable = opened.unreadableKeys.contains(ChroniclesClient.sealedPrivacyKey)
        if privacyUnreadable || ChroniclesLiveSync.keptFromAI(opened.values).features.contains("habits") {
            throw ChroniclesError.refused("Habits are kept from AI in Chronicles, so they can only be checked off there.")
        }
        if opened.unreadableKeys.contains(Self.habitLogSetting) {
            throw ChroniclesError.refused("The habit log couldn’t be opened, so nothing was changed.")
        }
        let log = opened.values[Self.habitLogSetting]
        if log == nil, logExpected {
            throw ChroniclesError.refused("Chronicles didn’t send the habit log, so nothing was changed.")
        }
        return log
    }

    static let habitLogSetting = "habitLog"

    func putHabitLog(_ value: JSONValue) async throws {
        let sealed = try ChroniclesCrypto.sealSetting(key: Self.habitLogSetting, value: value, masterKey: session.key)
        try await client.call("PUT", "/api/settings", ["key": .string(Self.habitLogSetting), "value": sealed], session)
    }

    static func incrementHabit(_ log: JSONValue, habitID: Int, day: String, by delta: Int) -> JSONValue {
        guard Day.isReal(day), let (_, _, dayOfMonth) = Day.parse(day) else { return log }
        var allHabits = log.object ?? [:]
        var months = allHabits[String(habitID)]?.object ?? [:]
        let month = String(day.prefix(7))
        var digits = Array(months[month]?.string ?? "")
        while digits.count < dayOfMonth { digits.append("0") }
        let currentCount = Int(String(digits[dayOfMonth - 1]), radix: 36) ?? 0
        let newCount = max(0, min(35, currentCount + delta))
        digits[dayOfMonth - 1] = Character(String(newCount, radix: 36))
        var text = String(digits)
        while text.hasSuffix("0") { text.removeLast() }
        months[month] = .string(text)
        allHabits[String(habitID)] = .object(months)
        return .object(allHabits)
    }

    // MARK: bills

    /// Records a payment for the next unpaid due date (Chronicles' markBillPaid).
    /// The amount is read here, in memory, to record the payment, and goes nowhere else.
    /// `named: false` for a bill marked private: the summary (which the model reads) says "A bill".
    public func markBillPaid(billID: String, today: String, named: Bool = true) async throws -> (summary: String, undo: UndoAction) {
        try await WriteQueue.shared.run(WriteQueue.billKey(billID)) { try await markBillPaidInTurn(billID: billID, today: today, named: named) }
    }

    private func markBillPaidInTurn(billID: String, today: String, named: Bool) async throws -> (summary: String, undo: UndoAction) {
        guard var bill = try await billRecord(billID) else { throw ChroniclesError.notFound("That bill wasn’t found.") }
        let schedule = ExportParser.bills(from: ["bills": [.object(bill.merging(["id": .string(billID)]) { existing, _ in existing })]]).first
        guard let schedule, let dueDate = schedule.nextUnpaidDue(today: today) else {
            throw ChroniclesError.refused("That bill is already marked paid.")
        }
        let amountCents = bill["amountCents"]?.double ?? 0
        let paidSoFar = (bill["payments"]?.array ?? []).filter { $0["forDue"]?.string == dueDate }.compactMap { $0["amountCents"]?.double }.reduce(0, +)
        let paymentID = UUID().uuidString.lowercased()
        let payment: JSONValue = [
            "id": .string(paymentID), "forDue": .string(dueDate), "paidOn": .string(today), "paidAt": .string(ISO8601DateFormatter().string(from: Date())),
            "amountCents": .number(max(0, amountCents - paidSoFar)),
        ]
        bill["payments"] = .array((bill["payments"]?.array ?? []) + [payment])
        try await putBill(billID, .object(bill))
        let name = named ? (bill["name"]?.string ?? "The bill") : "A bill"
        return ("\(name) marked paid for \(Day.short(dueDate)).", .removeBillPayment(billID: billID, paymentID: paymentID))
    }

    /// One bill, read afresh and opened; the list comes in pages, so every page is looked through.
    func billRecord(_ billID: String) async throws -> [String: JSONValue]? {
        var found: [String: JSONValue]?
        _ = try await client.readPages("/api/finance/bills", query: [("v", "2")], rowsKey: "records", session) { _, rows in
            guard let row = rows.first(where: { $0["id"]?.string == billID }), let payload = row["payload"]?.string, let iv = row["iv"]?.string else {
                return .readMore
            }
            found = try ChroniclesCrypto.openRecord(kind: "bills", id: billID, payload: payload, iv: iv, keys: session.keys).object
            return .stop
        }
        return found
    }

    func putBill(_ id: String, _ record: JSONValue) async throws {
        try await putFinanceRecord(kind: "bills", id: id, record: record)
    }

    /// One finance record, sealed to its kind and id as Chronicles seals them.
    /// `create` says it is a new record: without it Chronicles only changes one that is
    /// there, so a payment on a bill deleted meanwhile can't make the bill again.
    func putFinanceRecord(kind: String, id: String, record: JSONValue, create: Bool = false) async throws {
        let sealed = try ChroniclesCrypto.sealRecord(kind: kind, id: id, record: record, key: session.key)
        var body: [String: JSONValue] = ["payload": .string(sealed.payload), "iv": .string(sealed.iv)]
        if create { body["create"] = .bool(true) }
        try await client.call("PUT", "/api/finance/\(kind)/\(id)", .object(body), session)
    }

    /// A new bill or spending line from the quick entry, under a new id. Returns its id.
    public func addFinanceRecord(_ finance: QuickFinance, record: JSONValue) async throws -> String {
        let id = UUID().uuidString.lowercased()
        try await putFinanceRecord(kind: finance.recordKind, id: id, record: record, create: true)
        return id
    }

    /// Budget & bills' categories, to file a new bill or spending under.
    public func budgetCategories() async throws -> [QuickFinance.Category] {
        var records: [(id: String, record: JSONValue)] = []
        _ = try await client.readPages("/api/finance/budget", query: [("v", "2")], rowsKey: "records", session) { _, rows in
            for row in rows {
                guard let id = row["id"]?.string, let payload = row["payload"]?.string, let iv = row["iv"]?.string,
                      let opened = try? ChroniclesCrypto.openRecord(kind: "budget", id: id, payload: payload, iv: iv, keys: session.keys) else { continue }
                records.append((id, opened))
            }
            return .readMore
        }
        return QuickFinance.categories(records)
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
            for part in actions.reversed() {
                do { try await undo(part); undone += 1 }
                catch ChroniclesError.locked { throw ChroniclesError.locked }
                catch ChroniclesError.keyChanged { throw ChroniclesError.keyChanged }
                catch let error as ChroniclesError { if case .rekeying = error { throw error }; failed.append(part) }
                catch let incomplete as UndoIncomplete { failed += incomplete.failed; undone += incomplete.undone }
                catch { failed.append(part) }
            }
            if !failed.isEmpty { throw UndoIncomplete(failed: failed, undone: undone) }
        case .deleteEntry(let id):
            try await client.call("DELETE", "/api/entries/\(id)", nil, session)
        case .restoreEntry(let id, let content, let metadata):
            _ = try await updateEntry(id: id) { entryContent, entryFields in entryContent = content; entryFields = metadata.object ?? [:] }
        case .restoreDose(let uuid, let date, let previous):
            // Back to what it was, or to "not taken" (the AI app never deletes a dose)
            try await WriteQueue.shared.run(WriteQueue.dosesKey(day: date)) {
                var doseRecord = previous?.object ?? [:]
                if previous == nil {
                    doseRecord = try await doseRecords(date: date).first { $0.uuid == uuid }?.record.object ?? [:]
                    doseRecord["status"] = "pending"; doseRecord["takenAt"] = .null
                }
                try await putDose(uuid: uuid, date: date, record: .object(doseRecord))
            }
        case .uncheckHabit(let habitID, let day):
            try await uncheckHabit(habitID: habitID, day: day)
        case .restoreFields(let id, let fields):
            _ = try await updateEntry(id: id) { _, metadataFields in
                var customFields = metadataFields["_customFields"]?.object ?? [:]
                for (fieldKey, fieldValue) in fields { customFields[fieldKey] = fieldValue }
                metadataFields["_customFields"] = .object(customFields)
            }
        case .removeBillPayment(let billID, let paymentID):
            try await WriteQueue.shared.run(WriteQueue.billKey(billID)) {
                guard var bill = try await billRecord(billID) else { return }
                bill["payments"] = .array((bill["payments"]?.array ?? []).filter { $0["id"]?.string != paymentID })
                try await putBill(billID, .object(bill))
            }
        case .restoreDeleted(let changeID):
            try await client.call("POST", "/api/assistant-changes/\(changeID)/restore", [:], session)
        }
    }
}

// MARK: - Shapes (as Chronicles saves them)

public enum ChroniclesShapes {
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Plain text → Chronicles' entry HTML: one <p> per line.
    public static func html(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: true).map { "<p>\(escape(String($0)))</p>" }.joined()
    }

    /// Chronicles' mealForNow.
    public static func mealForNow(_ now: Date = Date(), calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: now)
        if hour < 11 { return "breakfast" }
        if hour < 15 { return "lunch" }
        if hour >= 17 && hour < 21 { return "dinner" }
        return "snack"
    }

    public static func clockTime(_ date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    /// A Meals entry (chatSaveFields' meals shape), names capped at 200 characters.
    public static func meal(name: String, mealType: String?, date: String, time: String, ingredients: String?, topicID: Int,
                            nutrients: [String: Double]? = nil) -> (content: String, metadata: JSONValue) {
        let mealName = String(name.prefix(200))
        var customFields: [String: JSONValue] = [
            "mealDescription": .string(mealName), "mealType": .string(mealType ?? "snack"), "consumedDate": .string(date),
            "consumedTime": .string(time), "ingredients": .string(ingredients ?? ""), "notes": "",
        ]
        if let nutrients, !nutrients.isEmpty {
            var sources: [String: JSONValue] = [:]
            for (nutrient, amount) in nutrients {
                customFields[nutrient] = .string(nutrient == "calories" ? String(Int(amount.rounded())) : String(amount))
                sources[nutrient] = "ai"
            }
            customFields["nutrientSource"] = .object(sources)
            let basis = JSONValue.array([.string(mealName), .string(mealName), .string(mealType ?? "snack"), .string(ingredients ?? "")])
            let basisText = String(data: (try? basis.encoded(sortedKeys: false)) ?? Data(), encoding: .utf8) ?? ""
            customFields["nutritionBasis"] = .string(basisText)
            if nutrients["calories"] != nil { customFields["caloriesSource"] = "ai"; customFields["calorieBasis"] = .string(basisText) }
        }
        return (html(mealName), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(customFields)])
    }

    /// A task (chatSaveFields' task shape).
    public static func task(title: String, date: String?, time: String?, deadline: String?, priority: String?, goalID: Int?, topicID: Int) -> (content: String, metadata: JSONValue) {
        let taskTitle = String(title.prefix(200))
        var customFields: [String: JSONValue] = [
            "taskDescription": .string(taskTitle), "isCompleted": false, "isInProgress": false, "priority": .string(priority ?? "none"),
            "deadline": .string(deadline ?? ""), "parentGoalId": goalID.map { .number(Double($0)) } ?? .null, "parentMilestoneId": .null,
            "notes": "",
        ]
        if let date { customFields["scheduledDate"] = .string(date) }
        if let time { customFields["scheduledTime"] = .string(time) }
        return (html(taskTitle), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(customFields)])
    }

    /// A Media journal entry as Chronicles' own form saves it (utils/media.ts): the title as
    /// the entry's text, the rest in its fields. No cover; Chronicles finds one when asked there.
    public static func media(title: String, type: String, creator: String, album: String, season: String, year: String,
                             genre: String, rating: Double, shelf: String, progress: Int, notes: String,
                             topicID: Int) -> (content: String, metadata: JSONValue) {
        let mediaTitle = String(title.prefix(200))
        let customFields: [String: JSONValue] = [
            "mediaTitle": .string(mediaTitle), "mediaType": .string(type), "creator": .string(String(creator.prefix(200))),
            "album": .string(String(album.prefix(200))), "season": .string(String(season.prefix(60))),
            "year": .string(String(year.prefix(10))), "genre": .string(String(genre.prefix(100))),
            "rating": .number(rating), "shelf": .string(shelf), "progress": .number(Double(progress)),
            "notes": .string(String(notes.prefix(2000))), "link": "", "cover": .null,
        ]
        return (html(mediaTitle), ["_taxonomyId": .number(Double(topicID)), "_customFields": .object(customFields)])
    }

    /// A task moved to another day takes its deadline along: moved by the same number of days, so
    /// the room between the two stays as it was. A task that had no day keeps its deadline unless
    /// the new day is after it (then the deadline is that day). nil: the deadline stays as it is.
    /// (A deadline set in the same change is used as given, never this.)
    public static func movedDeadline(from oldDate: String?, to newDate: String, deadline: String?) -> String? {
        guard let deadline, deadline.count >= 10, Day.isReal(String(deadline.prefix(10))), Day.isReal(newDate) else { return nil }
        let day = String(deadline.prefix(10)), rest = String(deadline.dropFirst(10))
        if let oldDay = oldDate.map({ String($0.prefix(10)) }), Day.isReal(oldDay) {
            let shift = Day.daysBetween(oldDay, newDate)
            return shift == 0 ? nil : Day.addDays(day, shift) + rest
        }
        return day < newDate ? newDate + rest : nil
    }

    /// A task's details changed the way Chronicles' task editor changes them. Only the
    /// keys given are touched; "" clears a field (Chronicles stores "" for none).
    /// Returns the custom-field keys it changed, for undo.
    /// `today`: when given, a new time on a task with no day gives it one (see below).
    @discardableResult
    public static func editTask(_ content: inout String, _ metadataFields: inout [String: JSONValue], _ set: [String: JSONValue],
                                today: String? = nil) -> Set<String> {
        var customFields = metadataFields["_customFields"]?.object ?? [:]
        var touched = Set<String>()
        func put(_ key: String, _ value: JSONValue) { customFields[key] = value; touched.insert(key) }
        let dayBefore = customFields["scheduledDate"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        for (fieldKey, fieldValue) in set { put(fieldKey, fieldValue) }
        // Moved to another day: its deadline moves with it (unless this change sets the deadline)
        if set["deadline"] == nil, let newDay = set["scheduledDate"]?.string, !newDay.isEmpty,
           let moved = movedDeadline(from: dayBefore, to: newDay, deadline: customFields["deadline"]?.string.flatMap { $0.isEmpty ? nil : $0 }) {
            put("deadline", .string(moved))
        }
        // A time with no day: the deadline's day, or today (Chronicles' editor does the same).
        // Decided here, from the task as it is in Chronicles now with this change applied,
        // so a deadline cleared in the same change is not used, and a day it already has is kept.
        if let today, let newTime = set["scheduledTime"]?.string, !newTime.isEmpty, set["scheduledDate"] == nil,
           (customFields["scheduledDate"]?.string ?? "").isEmpty {
            let deadline = customFields["deadline"]?.string.map { String($0.prefix(10)) }
            put("scheduledDate", .string(deadline.flatMap { Day.isReal($0) ? $0 : nil } ?? today))
        }
        // A new title: the task's name, and its text too when the text was only the old name
        if let title = set["taskDescription"]?.string {
            let oldText = ExportParser.plainText(fromHTML: content)
            let oldTitle = metadataFields["_customFields"]?["taskDescription"]?.string ?? ""
            if oldText.isEmpty || oldText == oldTitle { content = html(title) }
        }
        // Chronicles' editor rules: no date, no time; neither date nor deadline, no part of the day
        let date = customFields["scheduledDate"]?.string ?? "", deadline = customFields["deadline"]?.string ?? ""
        if set["scheduledDate"] != nil, date.isEmpty, !(customFields["scheduledTime"]?.string ?? "").isEmpty { put("scheduledTime", "") }
        if date.isEmpty, deadline.isEmpty, (set["scheduledDate"] != nil || set["deadline"] != nil),
           !(customFields["scheduledPart"]?.string ?? "").isEmpty || !(customFields["scheduledPartEnd"]?.string ?? "").isEmpty {
            put("scheduledPart", ""); put("scheduledPartEnd", "")
        }
        metadataFields["_customFields"] = .object(customFields)
        return touched
    }

    /// An event or meeting changed: only the keys given. Returns the keys changed.
    @discardableResult
    public static func editEvent(_ content: inout String, _ metadataFields: inout [String: JSONValue], isMeeting: Bool, _ set: [String: JSONValue]) -> Set<String> {
        var customFields = metadataFields["_customFields"]?.object ?? [:]
        let nameKey = isMeeting ? "meetingName" : (customFields["eventName"] != nil || customFields["calendarTitle"] == nil ? "eventName" : "calendarTitle")
        var touched = Set<String>()
        for (fieldKey, fieldValue) in set {
            let key = fieldKey == "title" ? nameKey : fieldKey
            customFields[key] = fieldValue; touched.insert(key)
        }
        if let title = set["title"]?.string {
            let oldText = ExportParser.plainText(fromHTML: content)
            let oldName = metadataFields["_customFields"]?[nameKey]?.string ?? ""
            if oldText.isEmpty || oldText == oldName { content = html(title) }
        }
        // An end before a new start would make an event that ends before it begins: it ends that day
        if let start = customFields["startDate"]?.string, let end = customFields["endDate"]?.string, !end.isEmpty, end < start, set["startDate"] != nil {
            customFields["endDate"] = .string(start); touched.insert("endDate")
        }
        metadataFields["_customFields"] = .object(customFields)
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

    /// "Wins: 11/25/2026" and "Priorities: 11/25/2026": a day's list, by its date.
    public static func listTitle(_ word: String, day: String) -> String {
        Day.parse(day).map { year, month, dayOfMonth in String(format: "\(word): %02d/%02d/%04d", month, dayOfMonth, year) } ?? word
    }

    /// A new Wins entry for today ("Wins: 11/25/2026").
    public static func newWins(_ items: [WinsList.Item], day: String, topicID: Int) -> (content: String, metadata: JSONValue) {
        let title = Day.parse(day).map { year, month, dayOfMonth in String(format: "Wins: %02d/%02d/%04d", month, dayOfMonth, year) } ?? "Wins"
        return (winsContent(title: title, items), ["_taxonomyId": .number(Double(topicID)), "_customFields": ["wins": wins(items)]])
    }

    /// A new Priorities entry, titled with today's date the way Chronicles titles it ("Priorities: 11/25/2026").
    public static func newPriorities(_ items: [PriorityList.Item], day: String, topicID: Int) -> (content: String, metadata: JSONValue) {
        let parsedDay = Day.parse(day)
        let title = parsedDay.map { year, month, dayOfMonth in String(format: "Priorities: %02d/%02d/%04d", month, dayOfMonth, year) } ?? "Priorities"
        return (html(title), ["_taxonomyId": .number(Double(topicID)), "_customFields": ["priorities": priorities(items)]])
    }

    /// Chronicles' taskFieldsForStatus: done / in progress / to do.
    public static func setTaskStatus(_ metadataFields: inout [String: JSONValue], to status: String) {
        var customFields = metadataFields["_customFields"]?.object ?? [:]
        customFields["isCompleted"] = .bool(status == "done")
        customFields["isInProgress"] = .bool(status == "in_progress")
        customFields["isInReview"] = false
        if status != "backlog" { customFields["isBacklog"] = false }
        metadataFields["_customFields"] = .object(customFields)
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
            ingredients.flatMap { listed in listed.isEmpty ? nil : "Ingredients: \(listed)" } ?? "",
            "Estimate these and reply with JSON using exactly these keys: \(nutrientLimits.map(\.unit).joined(separator: ", ")).",
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Chronicles' parseNutrients: every key present, finite and within its limit.
    public static func parseNutrients(_ text: String) -> [String: Double]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              let reply = try? JSONValue.parse(Data(text[start...end].utf8)) else { return nil }
        var nutrients: [String: Double] = [:]
        for (key, _, max) in nutrientLimits {
            guard let amount = reply[key]?.double ?? reply[key]?.string.flatMap(Double.init), amount.isFinite, amount >= 0, amount <= max else { return nil }
            nutrients[key] = key == "calories" ? amount.rounded() : (abs(amount) < 1 ? (amount * 100).rounded() / 100 : (amount * 10).rounded() / 10)
        }
        return nutrients
    }
}
