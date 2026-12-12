import Foundation
import CryptoKit
import Testing
@testable import SmithCore

/// A fake Chronicles server: real encryption (the vectors' master key), the
/// routes an assistant session uses, and a record of every call.
final class FakeChronicles: ChroniclesTransport, @unchecked Sendable {
    let lock = NSLock()
    let masterKey: SymmetricKey
    let wrap: JSONValue
    let secret: String
    var entries: [Int: JSONValue] = [:]
    var hidden: Set<Int> = []
    var nextID = 1000
    var settings: [String: JSONValue] = [:]
    var doses: [String: JSONValue] = [:]   // uuid → {id, date, payload, iv}
    var bills: [String: JSONValue] = [:]   // id → {id, payload, iv}
    var calls: [String] = []
    var created: [Int] = []
    var cursor = 1
    /// "rekey": every request answers 409 (moving to a new key); "limit": creating answers 429;
    /// "oldDelete": deletes as Chronicles did before the AI app could delete (403)
    var mode: String?
    /// Copies kept of entries the AI app deleted: change id → (entry id, row)
    var keptDeletes: [Int: (Int, JSONValue)] = [:]
    var nextChange = 500

    init() throws {
        let url = Bundle.module.url(forResource: "chronicles-vectors", withExtension: "json", subdirectory: "Fixtures")!
        let vectors = try JSONValue.parse(Data(contentsOf: url))
        masterKey = SymmetricKey(data: Data(base64Encoded: vectors["masterKey"]!.string!)!)
        wrap = vectors["wrap"]!.array![0]
        secret = vectors["authSecret"]!.array![0]["secret"]!.string!
    }

    static let email = "  Henry.Smith@Example.COM "
    static let password = "correct horse battery staple"

    func put(entry id: Int, content: String, metadata: JSONValue) throws {
        let sealedPost = try ChroniclesCrypto.encryptPost(content: content, metadata: metadata, id: id, key: masterKey)
        entries[id] = ["id": .number(Double(id)), "contentEncrypted": .string(sealedPost.contentEncrypted), "contentIv": .string(sealedPost.contentIv),
                       "metadataEncrypted": .string(sealedPost.metadataEncrypted), "metadataIv": .string(sealedPost.metadataIv),
                       "createdAt": "2026-11-20T10:00:00.000Z", "updatedAt": "2026-11-20T10:00:00.000Z", "changed": .number(Double(cursor))]
    }

    func decrypt(_ id: Int) -> (String, JSONValue)? {
        guard let row = entries[id] else { return nil }
        let encryptedPost = EncryptedPost(contentEncrypted: row["contentEncrypted"]!.string!, contentIv: row["contentIv"]!.string!,
                              metadataEncrypted: row["metadataEncrypted"]!.string!, metadataIv: row["metadataIv"]!.string!)
        return try? ChroniclesCrypto.decryptPost(encryptedPost, id: id, keys: [masterKey])
    }

    func openDose(_ uuid: String) -> JSONValue? {
        guard let doseRow = doses[uuid], let date = doseRow["date"]?.string else { return nil }
        return try? ChroniclesCrypto.openRecord(kind: "dose", id: ChroniclesCrypto.doseRecordID(uuid: uuid, date: date),
                                                payload: doseRow["payload"]!.string!, iv: doseRow["iv"]!.string!, keys: [masterKey])
    }

    func openBill(_ id: String) -> JSONValue? {
        guard let billRow = bills[id] else { return nil }
        return try? ChroniclesCrypto.openRecord(kind: "bills", id: id, payload: billRow["payload"]!.string!, iv: billRow["iv"]!.string!, keys: [masterKey])
    }

    func send(method: String, path: String, body: JSONValue?, token: String?) async throws -> HTTPResponse {
        try lock.withLock { try handle(method: method, path: path, body: body, token: token) }
    }

    func handle(method: String, path: String, body: JSONValue?, token: String?) throws -> HTTPResponse {
        calls.append("\(method) \(path)")
        let routePath = path.split(separator: "?").first.map(String.init) ?? path
        if routePath == "/api/auth/login" {
            guard body?["client"]?.string == "smith", body?["authSecret"]?.string == secret else { return HTTPResponse(status: 401, body: ["error": "Invalid credentials"]) }
            return HTTPResponse(status: 200, body: ["token": .string(String(repeating: "a", count: 44)), "encryption": [
                "encryptionEnabled": true, "kekSalt": wrap["salt"]!, "encryptedMasterKey": wrap["wrapped"]!,
                "kekWrapIv": wrap["iv"]!, "kekIterations": wrap["iterations"]!]])
        }
        guard token == String(repeating: "a", count: 44) else { return HTTPResponse(status: 401, body: ["error": "Invalid session"]) }
        if mode == "rekey" { return HTTPResponse(status: 409, body: ["error": "Chronicles is moving your journal to a new key. Try again once it has finished."]) }
        // "noDoses": the dose list fails (a refresh that gets part way and stops)
        if mode == "noDoses", routePath == "/api/doses/all" { return HTTPResponse(status: 500, body: ["error": "busy"]) }
        if mode == "limit", method == "POST", path.split(separator: "?").first == "/api/entries" {
            return HTTPResponse(status: 429, body: ["error": "The Chronicles AI app has added as many entries as it may in a day"])
        }
        let visible = entries.keys.filter { !hidden.contains($0) }.sorted()
        switch (method, routePath) {
        case ("GET", "/api/entries/cursor"): return HTTPResponse(status: 200, body: ["cursor": .string(String(cursor))])
        case ("GET", "/api/entries"):
            return HTTPResponse(status: 200, body: ["entries": .array(visible.map { entries[$0]! }), "more": false])
        case ("GET", "/api/entries/changes"):
            let since = Int(path.components(separatedBy: "since=").last ?? "0") ?? 0
            let changed = visible.filter { entryID in (entries[entryID]!["changed"]?.int ?? 0) >= since }.map { entries[$0]! }
            return HTTPResponse(status: 200, body: ["reset": false, "cursor": .string(String(cursor)), "entries": .array(changed), "deleted": []])
        case ("GET", "/api/entries/visible-ids"): return HTTPResponse(status: 200, body: ["ids": .array(visible.map { .number(Double($0)) })])
        case ("POST", "/api/entries/ids"):
            nextID += 1
            return HTTPResponse(status: 200, body: ["ids": [.number(Double(nextID))]])
        case ("POST", "/api/entries"):
            let id = body!["id"]!.int!
            var row = body!.object!
            row["createdAt"] = "2026-11-25T14:00:00.000Z"; row["updatedAt"] = "2026-11-25T14:00:00.000Z"; row["changed"] = .number(Double(cursor))
            entries[id] = .object(row); created.append(id)
            return HTTPResponse(status: 201, body: .object(row))
        case ("GET", "/api/topics"):
            let names = [1: "Task", 2: "Journal", 3: "Meals", 4: "Medication", 5: "Habits", 6: "Therapy notes", 7: "Idea", 8: "Events", 9: "Priorities", 11: "Wins", 12: "Shopping list", 13: "Exercise Routine", 14: "Exercise", 15: "Media", 16: "Goal", 17: "Milestone", 18: "AI Memory", 19: "Recipe", 20: "Smith memories", 21: "Smith changes"]
            return HTTPResponse(status: 200, body: .array(try names.sorted { $0.key < $1.key }.map { id, name in
                let sealedTopic = try ChroniclesCrypto.sealRecord(kind: "topic", id: String(id), record: ["name": .string(name), "icon": .null], key: masterKey)
                return ["id": .number(Double(id)), "payload": .string(sealedTopic.payload), "iv": .string(sealedTopic.iv), "color": .null]
            }))
        case ("GET", "/api/settings"):
            return HTTPResponse(status: 200, body: .array(settings.map { setting in ["key": .string(setting.key), "value": setting.value] }))
        case ("PUT", "/api/settings"):
            guard body?["key"]?.string == "habitLog" else { return HTTPResponse(status: 403, body: ["error": "Not available"]) }
            settings["habitLog"] = body!["value"]!
            return HTTPResponse(status: 200, body: [:])
        case ("GET", "/api/doses/all"):
            return HTTPResponse(status: 200, body: ["records": .array(Array(doses.values))])
        case ("GET", "/api/doses"):
            let date = path.components(separatedBy: "date=").last ?? ""
            return HTTPResponse(status: 200, body: ["records": .array(doses.values.filter { $0["date"]?.string == date })])
        case ("GET", "/api/finance/bills"):
            return HTTPResponse(status: 200, body: ["records": .array(Array(bills.values)), "more": false])
        default: break
        }
        if routePath.hasPrefix("/api/entries/"), let id = Int(routePath.dropFirst("/api/entries/".count)) {
            if hidden.contains(id) { return HTTPResponse(status: 404, body: ["error": "Entry not found"]) }
            switch method {
            case "GET": return entries[id].map { HTTPResponse(status: 200, body: $0) } ?? HTTPResponse(status: 404, body: [:])
            case "PUT":
                var row = body!.object!; row["id"] = .number(Double(id)); row["changed"] = .number(Double(cursor))
                entries[id] = .object(row)
                return HTTPResponse(status: 200, body: .object(row))
            case "DELETE":
                if created.contains(id) { entries[id] = nil; return HTTPResponse(status: 200, body: ["success": true]) }
                guard mode != "oldDelete", let row = entries[id] else { return HTTPResponse(status: 403, body: ["error": "Can only undo what it just created"]) }
                nextChange += 1
                keptDeletes[nextChange] = (id, row)
                entries[id] = nil
                return HTTPResponse(status: 200, body: ["keptChangeId": .number(Double(nextChange))])
            default: break
            }
        }
        if method == "POST", routePath.hasPrefix("/api/assistant-changes/"), routePath.hasSuffix("/restore"),
           let changeID = Int(routePath.dropFirst("/api/assistant-changes/".count).dropLast("/restore".count)) {
            guard let (id, row) = keptDeletes.removeValue(forKey: changeID), entries[id] == nil else { return HTTPResponse(status: 403, body: ["error": "Not yours to put back"]) }
            entries[id] = row
            return HTTPResponse(status: 200, body: ["ok": true])
        }
        if method == "PUT", routePath.hasPrefix("/api/doses/") {
            let uuid = String(routePath.dropFirst("/api/doses/".count))
            doses[uuid] = ["id": .string(uuid), "date": body!["date"]!, "payload": body!["payload"]!, "iv": body!["iv"]!]
            return HTTPResponse(status: 200, body: ["record": [:]])
        }
        if method == "PUT", routePath.hasPrefix("/api/finance/bills/") {
            let id = String(routePath.dropFirst("/api/finance/bills/".count))
            // As Chronicles: a new bill only with `create`, a change only to one that is there
            let adding = body?["create"]?.bool == true
            if adding, bills[id] != nil { return HTTPResponse(status: 409, body: ["error": "That bill is already there"]) }
            if !adding, bills[id] == nil { return HTTPResponse(status: 404, body: ["error": "Bill not found"]) }
            bills[id] = ["id": .string(id), "payload": body!["payload"]!, "iv": body!["iv"]!]
            return HTTPResponse(status: 200, body: ["record": [:]])
        }
        return HTTPResponse(status: 403, body: ["error": "Not available to the Chronicles AI app"])
    }
}

/// A seeded account: a task, a journal entry, a hidden therapy note, a medication, a habit and a bill.
func seededServer() throws -> FakeChronicles {
    let server = try FakeChronicles()
    try server.put(entry: 10, content: "<p>Finish launch deck</p>", metadata: ["_taxonomyId": 1, "_customFields": [
        "taskDescription": "Finish launch deck", "isCompleted": false, "isInProgress": false, "scheduledDate": "2026-11-25", "priority": "high"]])
    try server.put(entry: 20, content: "<p>Today the landlord meeting went badly CANARY-LIVE-JOURNAL-7X</p>", metadata: ["_taxonomyId": 2])
    try server.put(entry: 30, content: "<p>CANARY-LIVE-THERAPY-2Q</p>", metadata: ["_taxonomyId": 6])
    server.hidden = [30]
    try server.put(entry: 40, content: "<p>Vitamin D</p>", metadata: ["_taxonomyId": 4, "_customFields": [
        "medicationName": "Vitamin D", "dosage": "1000 IU", "frequency": "once_daily", "scheduleTimes": ["08:00"], "isActive": true]])
    try server.put(entry: 50, content: "<p>Exercise</p>", metadata: ["_taxonomyId": 5, "_customFields": [
        "habitName": "Exercise", "targetCount": 1, "targetPeriod": "day", "days": [], "isActive": true]])
    server.settings["habitLog"] = try ChroniclesCrypto.sealSetting(key: "habitLog", value: ["50": ["2026-11": "01"]], masterKey: server.masterKey)
    // Sealed, as Chronicles stores it; a readable name would be the server's word alone
    server.settings["displayName"] = try ChroniclesCrypto.sealSetting(key: "displayName", value: "Henry", masterKey: server.masterKey)
    server.settings["timezone"] = "Mars/Olympus"   // readable: not believed
    server.settings["dashboardConfig"] = try ChroniclesCrypto.sealSetting(key: "dashboardConfig", value: [
        "hidden": [], "places": [["name": "Portland", "latitude": 45.52, "longitude": -122.68, "timezone": "America/Los_Angeles"]]], masterKey: server.masterKey)
    server.settings["aiConfig"] = try ChroniclesCrypto.sealSetting(key: "aiConfig", value: [
        "_rev": 3, "enabled": true, "provider": "anthropic", "model": "claude-opus-5-5", "apiKey": "sk-ant-TEST-KEY",
        "chatNotes": "CANARY-LIVE-CHATNOTES"], masterKey: server.masterKey)
    let billID = "0b5c8f4e-8a51-4c3f-9d55-3a1f7c2e9b10"
    let bill: JSONValue = ["name": "Rent", "kind": "bill", "amountCents": 123456, "frequency": "monthly", "dueDate": "2026-01-26",
                           "status": "active", "notes": "CANARY-LIVE-BILLNOTE", "payments": []]
    let sealed = try ChroniclesCrypto.sealRecord(kind: "bills", id: billID, record: bill, key: server.masterKey)
    server.bills[billID] = ["id": .string(billID), "payload": .string(sealed.payload), "iv": .string(sealed.iv)]
    return server
}

@Suite struct ChroniclesLiveTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!
    let timeZone = TimeZone(identifier: "UTC")!

    func unlocked(_ server: FakeChronicles) async throws -> (ChroniclesClient, ChroniclesSession) {
        let client = ChroniclesClient(transport: server)
        guard case .unlocked(let session) = try await client.signIn(email: FakeChronicles.email, password: FakeChronicles.password) else {
            Issue.record("expected unlock"); throw ChroniclesError.locked
        }
        return (client, session)
    }

    @Test func signInUnlocksAndWrongPasswordFails() async throws {
        let server = try seededServer()
        let client = ChroniclesClient(transport: server)
        await #expect(throws: ChroniclesError.self) { _ = try await client.signIn(email: FakeChronicles.email, password: "wrong") }
        let (_, session) = try await unlocked(server)
        #expect(session.token.count == 44)
    }

    @Test func liveSyncBuildsTheSnapshotWithoutPrivateText() async throws {
        let server = try seededServer()
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        let refreshed = try await sync.refresh(now: now)
        #expect(refreshed.snapshot.tasks.map(\.title) == ["Finish launch deck"])
        #expect(refreshed.snapshot.medications.first?.name == "Vitamin D")
        #expect(refreshed.snapshot.habits.first?.count(on: "2026-11-02") == 1)
        #expect(refreshed.snapshot.bills.first?.name == "Rent")
        #expect(refreshed.snapshot.displayName == "Henry")
        #expect(refreshed.snapshot.timeZone == nil)
        // The account's own Anthropic key, for memory only; nothing else from that setting
        #expect(refreshed.anthropicKey == "sk-ant-TEST-KEY")
        // Chronicles' home city, for the weather
        #expect(refreshed.homePlace == HomePlace(name: "Portland", latitude: 45.52, longitude: -122.68, timezone: "America/Los_Angeles"))
        #expect(ChroniclesAI.from(["enabled": false, "provider": "anthropic", "apiKey": "k"]) == nil)
        #expect(ChroniclesAI.from(["enabled": true, "provider": "openai", "model": "m", "apiKey": "k"])?.provider != .anthropic)
        // Journal text only as transient entries for the on-device summary; the hidden one never arrives
        #expect(refreshed.journal.map(\.id) == ["20"])
        let json = String(data: try JSONEncoder().encode(refreshed.snapshot), encoding: .utf8)!
        for canary in ["CANARY-LIVE-JOURNAL-7X", "CANARY-LIVE-THERAPY-2Q", "CANARY-LIVE-BILLNOTE", "123456", "sk-ant-TEST-KEY", "CANARY-LIVE-CHATNOTES"] { #expect(!json.contains(canary)) }
        #expect(!server.calls.contains { call in call.contains("expenses") || call.contains("budget") || call.contains("savings") })

        // Later: an entry hidden from AI drops out; a new one appears
        server.lock.withLock { server.cursor = 2; server.hidden.insert(20) }
        try server.lock.withLock { try server.put(entry: 11, content: "<p>Call the bank</p>", metadata: ["_taxonomyId": 1, "_customFields": ["taskDescription": "Call the bank", "isCompleted": false]]) }
        let laterRefresh = try await sync.refresh(now: now)
        #expect(Set(laterRefresh.snapshot.tasks.map(\.title)) == ["Finish launch deck", "Call the bank"])
        #expect(laterRefresh.removedJournalIDs == ["20"])
        #expect(laterRefresh.journal.isEmpty)
    }

    /// The journal itself can be read and searched: every entry Chronicles lets the AI
    /// app see, on the device, newest first. A hidden one is never there, a "never
    /// mention" topic is left out, and an entry hidden later drops out at the next refresh.
    @Test func journalEntriesCanBeSearchedUnlessHidden() async throws {
        let server = try seededServer()
        try server.put(entry: 21, content: "<p>Walked by the river with Mara.</p><p>Felt lighter.</p>",
                       metadata: ["_taxonomyId": 2, "_createdAt": "2026-11-22T09:00:00.000Z", "_customFields": ["tags": ["walks"]]])
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        _ = try await sync.refresh(now: now)

        // Words, anywhere in the text; the hit carries the text itself
        var searchResult = await sync.searchJournal(JournalQuery(words: ["landlord", "badly"]))
        #expect(searchResult.hits.map(\.id) == [20] && searchResult.total == 1)
        #expect(searchResult.hits.first?.text.contains("landlord meeting went badly") == true)
        #expect(searchResult.hits.first?.day == "2026-11-20")
        // Nothing asked for: the latest first
        searchResult = await sync.searchJournal(JournalQuery())
        #expect(searchResult.hits.map(\.id) == [21, 20])
        // A tag, a stretch of days, a topic
        #expect(await sync.searchJournal(JournalQuery(words: ["walks"])).hits.map(\.id) == [21])
        #expect(await sync.searchJournal(JournalQuery(from: "2026-11-21", to: "2026-11-30")).hits.map(\.id) == [21])
        #expect(await sync.searchJournal(JournalQuery(topic: "Tasks")).hits.isEmpty)
        // The entry in a topic kept from AI (sent by the server or not) is never searchable
        #expect(await sync.searchJournal(JournalQuery(words: ["CANARY-LIVE-THERAPY-2Q"])).hits.isEmpty)
        // A topic Smith's own settings never mention is left out too
        #expect(await sync.searchJournal(JournalQuery(words: ["landlord"]), neverMention: ["2"]).hits.isEmpty)
        // The tool's text: the day, the topic, the tags and the entry, with no HTML
        let tool = SearchJournalTool { query in await sync.searchJournal(query) }
        let text = try await tool.run(["query": "river"])
        #expect(text.contains("2026-11-22 · ") && text.contains("tags: walks") && text.contains("Walked by the river with Mara.") && !text.contains("<p>"))
        #expect(try await tool.run(["query": "unicorns"]) == "No journal entries match.")

        // Hidden from AI since: gone at the next refresh
        server.lock.withLock { server.cursor = 2; server.hidden.insert(20) }
        _ = try await sync.refresh(now: now)
        #expect(await sync.searchJournal(JournalQuery(words: ["landlord"])).hits.isEmpty)
        #expect(await sync.searchJournal(JournalQuery()).hits.map(\.id) == [21])
    }

    /// Smith's own check, after decrypting: the server leaves hidden entries out,
    /// but one it sent by mistake still never reaches the snapshot or the summaries.
    @Test func entriesKeptFromAIAreDroppedEvenIfTheServerSendsThem() async throws {
        let server = try seededServer()
        // Sent by the server (not on its hidden list), yet marked hidden inside the encrypted entry…
        try server.put(entry: 12, content: "<p>CANARY-SWITCH-TASK</p>", metadata: ["_taxonomyId": 1, "_aiHidden": true, "_customFields": ["taskDescription": "CANARY-SWITCH-TASK", "isCompleted": false]])
        try server.put(entry: 21, content: "<p>CANARY-SWITCH-JOURNAL</p>", metadata: ["_taxonomyId": 2, "_aiHidden": true])
        // …or in a topic the account keeps from AI
        try server.put(entry: 31, content: "<p>CANARY-TOPIC-THERAPY</p>", metadata: ["_taxonomyId": 6])
        try server.put(entry: 32, content: "<p>CANARY-TOPIC-AS-TEXT</p>", metadata: ["_taxonomyId": "6"])
        server.settings["aiPrivacy"] = ["appEnabled": true, "hiddenTopicIds": [6], "hiddenFeatures": []]
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        let refreshed = try await sync.refresh(now: now)
        #expect(refreshed.snapshot.tasks.map(\.title) == ["Finish launch deck"])
        #expect(refreshed.journal.map(\.id) == ["20"])
        #expect(refreshed.hiddenTopicIDs == [6])
        for id in [12, 21, 31, 32] { #expect(await sync.entry(id) == nil) }
        let json = String(data: try JSONEncoder().encode(refreshed.snapshot), encoding: .utf8)!
        for canary in ["CANARY-SWITCH-TASK", "CANARY-SWITCH-JOURNAL", "CANARY-TOPIC-THERAPY", "CANARY-TOPIC-AS-TEXT"] { #expect(!json.contains(canary)) }

        // The same on the change feed
        server.lock.withLock { server.cursor = 2 }
        try server.lock.withLock { try server.put(entry: 13, content: "<p>CANARY-LATER</p>", metadata: ["_taxonomyId": 1, "_aiHidden": true, "_customFields": ["taskDescription": "CANARY-LATER", "isCompleted": false]]) }
        let laterRefresh = try await sync.refresh(now: now)
        #expect(laterRefresh.snapshot.tasks.map(\.title) == ["Finish launch deck"])
        #expect(await sync.entry(13) == nil)
    }

    /// The sealed copy of the choices is what Smith believes. A server whose own
    /// readable copy lists nothing hidden still can't have Smith hold a hidden
    /// topic's entries, or ask for a feature kept from AI.
    @Test func theSealedChoicesHoldWhateverTheServersCopySays() async throws {
        let server = try seededServer()
        try server.put(entry: 31, content: "<p>CANARY-SEALED-TOPIC</p>", metadata: ["_taxonomyId": 6])
        server.settings["aiPrivacy"] = ["appEnabled": true, "hiddenTopicIds": [], "hiddenFeatures": []]
        server.settings["aiPrivacySealed"] = try ChroniclesCrypto.sealSetting(key: "aiPrivacySealed",
            value: ["_rev": 3, "appEnabled": true, "hiddenTopicIds": [6], "hiddenFeatures": ["doses", "habits"]], masterKey: server.masterKey)
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        let refreshed = try await sync.refresh(now: now)
        #expect(refreshed.hiddenTopicIDs == [6])
        #expect(await sync.entry(31) == nil)
        let json = String(data: try JSONEncoder().encode(refreshed.snapshot), encoding: .utf8)!
        #expect(!json.contains("CANARY-SEALED-TOPIC"))
        let kept = ChroniclesLiveSync.keptFromAI(try await client.settings(session))
        #expect(kept.features == ["doses", "habits"])

        // A readable value under the sealed key is the server's own: never taken
        server.lock.withLock { server.settings["aiPrivacySealed"] = ["appEnabled": true, "hiddenTopicIds": [9], "hiddenFeatures": ["bills"]] }
        let plain = ChroniclesLiveSync.keptFromAI(try await client.settings(session))
        #expect(plain.topics.isEmpty && plain.features.isEmpty)
    }

    /// A topic put on the "Don't share with AI" list: what Smith holds from it goes at the next refresh.
    @Test func aTopicHiddenLaterDropsWhatIsHeld() async throws {
        let server = try seededServer()
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        #expect(try await sync.refresh(now: now).snapshot.tasks.count == 1)
        server.lock.withLock { server.cursor = 2; server.settings["aiPrivacy"] = ["appEnabled": true, "hiddenTopicIds": [1], "hiddenFeatures": []] }
        let refreshed = try await sync.refresh(now: now)
        #expect(refreshed.snapshot.tasks.isEmpty)
        #expect(await sync.entry(10) == nil)
    }

    /// An entry shared with AI again didn't change, so the change feed never
    /// sends it: Smith finds it by comparing the ids it may see with what it holds.
    @Test func entriesSharedWithAIAgainArePickedUp() async throws {
        let server = try seededServer()
        try server.put(entry: 14, content: "<p>Renew passport</p>", metadata: ["_taxonomyId": 1, "_customFields": ["taskDescription": "Renew passport", "isCompleted": false]])
        try server.put(entry: 22, content: "<p>A quiet day</p>", metadata: ["_taxonomyId": 2])
        server.hidden = [30, 14, 22]
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        let refreshed = try await sync.refresh(now: now)
        #expect(refreshed.snapshot.tasks.map(\.title) == ["Finish launch deck"])
        #expect(refreshed.journal.map(\.id) == ["20"])

        // Time passes: the sync's cursor moves on past everything written so far
        server.lock.withLock { server.cursor = 2 }
        _ = try await sync.refresh(now: now)
        // Shared again: nothing about the entries changed, only the server's list
        server.lock.withLock { server.cursor = 3; server.hidden = [30] }
        let laterRefresh = try await sync.refresh(now: now)
        #expect(Set(laterRefresh.snapshot.tasks.map(\.title)) == ["Finish launch deck", "Renew passport"])
        #expect(laterRefresh.journal.map(\.id) == ["22"])
        #expect(!laterRefresh.isFullLoad)
        #expect(server.calls.contains("GET /api/entries/14") && server.calls.contains("GET /api/entries/22"))

        // Nothing is fetched again once it is held
        let before = server.calls.count
        _ = try await sync.refresh(now: now)
        #expect(!server.calls[before...].contains { call in call.hasPrefix("GET /api/entries/1") || call.hasPrefix("GET /api/entries/2") })
    }

    /// Many shared again at once (a whole topic taken off the list): one fresh load, not a request each.
    @Test func manySharedAgainAtOnceReloadsEverything() async throws {
        let server = try seededServer()
        var hidden: Set<Int> = [30]
        for taskNumber in 0...ChroniclesLiveSync.refetchLimit {
            try server.put(entry: 200 + taskNumber, content: "<p>Task \(taskNumber)</p>", metadata: ["_taxonomyId": 1, "_customFields": ["taskDescription": .string("Task \(taskNumber)"), "isCompleted": false]])
            hidden.insert(200 + taskNumber)
        }
        server.hidden = hidden
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        _ = try await sync.refresh(now: now)
        server.lock.withLock { server.cursor = 2 }
        _ = try await sync.refresh(now: now)
        server.lock.withLock { server.cursor = 3; server.hidden = [30] }
        let refreshed = try await sync.refresh(now: now)
        #expect(refreshed.isFullLoad)
        #expect(refreshed.snapshot.tasks.count == ChroniclesLiveSync.refetchLimit + 2)
        #expect(!server.calls.contains("GET /api/entries/200"))
    }

    func actions(_ server: FakeChronicles, writes: Collector, userMessage: String = "", earlierMessages: [String] = [],
                 mealLogs: MealLogReceipts = MealLogReceipts()) async throws -> [LocalTool] {
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        let snapshot = try await sync.refresh(now: now).snapshot
        let writer = ChroniclesWriter(client: client, session: session)
        var actionContext = ChroniclesActionContext(
            writer: { writer }, snapshot: { snapshot }, topicID: { await sync.topicID(named: $0) }, hiddenTopicIDs: { [6] },
            estimateNutrients: { _, _, _ in ["calories": 310, "protein": 9, "carbs": 54, "fat": 6, "iron": 2.1, "vitaminD": 0, "vitaminB12": 0, "vitaminC": 3.5] },
            didWrite: { writes.add($0.summary) }, now: { self.now }, timeZone: timeZone)
        actionContext.medication = { await sync.medication($0) }
        actionContext.hasDoseLink = { await sync.hasDoseLink($0) }
        actionContext.mealLogs = mealLogs
        return ChroniclesActionTools.all(actionContext, userMessage: userMessage, earlierMessages: earlierMessages)
    }

    func tool(_ tools: [LocalTool], _ name: String) -> LocalTool { tools.first { $0.name == name }! }

    @Test func inferredActionsAskFirstAndWriteNothing() async throws {
        let server = try seededServer()
        let tools = try await actions(server, writes: Collector())
        let before = server.entries.count
        let reply = try await tool(tools, "add_task").run(["title": "Call the dentist", "explicit": false])
        #expect(reply.hasPrefix("Not done."))
        #expect(server.entries.count == before)
        #expect(!server.calls.contains { $0.hasPrefix("POST /api/entries") })
    }

    @Test func logMealSavesChroniclesShapeAndUndoes() async throws {
        let server = try seededServer()
        let writes = Collector()
        let mealLogs = MealLogReceipts()
        let source = "I had oatmeal with blueberries for breakfast."
        let tools = try await actions(server, writes: writes, userMessage: source, mealLogs: mealLogs)
        let input: JSONValue = ["description": "oatmeal with blueberries", "meal_type": "breakfast", "source": .string(source)]
        let reply = try await tool(tools, "log_meal").run(input)
        #expect(reply.contains("Logged oatmeal with blueberries for breakfast, about 310 calories"))
        let id = try #require(server.created.last)
        let (content, metadata) = try #require(server.decrypt(id))
        #expect(content == "<p>oatmeal with blueberries</p>")
        #expect(metadata["_taxonomyId"]?.int == 3)
        let mealFields = try #require(metadata["_customFields"])
        #expect(mealFields["mealDescription"]?.string == "oatmeal with blueberries")
        #expect(mealFields["consumedDate"]?.string == "2026-11-25")
        #expect(mealFields["calories"]?.string == "310")
        #expect(mealFields["nutrientSource"]?["calories"]?.string == "ai")
        #expect(metadata["_createdAt"] != nil)
        let nextTurn = try await actions(server, writes: writes, userMessage: source, mealLogs: mealLogs)
        let duplicate: JSONValue = ["description": "Oatmeal with Blueberries", "meal_type": "breakfast",
                                    "source": .string(source), "time": "09:00"]
        #expect(try await tool(nextTurn, "log_meal").run(duplicate).hasPrefix("No second entry added."))
        #expect(server.created == [id])
        #expect(writes.items.count == 1)

        // Undo clears the receipt, so a corrected log can be saved.
        try await ChroniclesWriter(client: ChroniclesClient(transport: server), session: try await unlocked(server).1).undo(.deleteEntry(id: id))
        await mealLogs.forget(entryID: id)
        #expect(server.entries[id] == nil)
        #expect(try await tool(nextTurn, "log_meal").run(input).hasPrefix("Logged oatmeal"))
        #expect(server.created.count == 2)

        let laterSource = "I ate oatmeal with blueberries again at 10:30."
        let laterTurn = try await actions(server, writes: writes, userMessage: laterSource, mealLogs: mealLogs)
        let later: JSONValue = ["description": "oatmeal with blueberries", "meal_type": "breakfast",
                                "source": .string(laterSource), "time": "10:30"]
        #expect(try await tool(laterTurn, "log_meal").run(later).hasPrefix("Logged oatmeal"))
        #expect(server.created.count == 3)
    }

    @Test func askingByNameLogsTheMealTheyNamedEvenAfterRetries() async throws {
        let server = try seededServer()
        let named = "Sam, please record communication breakddown burger with cajun tots"
        // Asked outright, by the companion's name, with their typo fixed by the model
        let first = try await actions(server, writes: Collector(), userMessage: named)
        #expect(try await tool(first, "log_meal").run(["description": "Communication Breakdown burger with Cajun tots", "source": .string(named)])
            .hasPrefix("Logged Communication Breakdown burger"))
        // "Try again" two messages later: the food is found in what they said before
        let later = try await actions(server, writes: Collector(), userMessage: "Try again please",
                                      earlierMessages: ["It's the one from the diner", named])
        #expect(try await tool(later, "log_meal").run(["description": "burger and Cajun tots", "source": "Try again please"])
            .hasPrefix("Logged burger and Cajun tots"))
        // Nothing they never named, and nothing they didn't ask for
        let unnamed = try await actions(server, writes: Collector(), userMessage: "Log it", earlierMessages: [named])
        #expect(try await tool(unnamed, "log_meal").run(["description": "pad thai", "source": "Log it"]).hasPrefix("Not logged"))
        let unasked = try await actions(server, writes: Collector(), userMessage: "The burger was great", earlierMessages: [])
        #expect(try await tool(unasked, "log_meal").run(["description": "burger", "source": "The burger was great"]).hasPrefix("Not logged"))
    }

    @Test func vagueEatingReportsAreNotMeals() async throws {
        let server = try seededServer()
        let cases = [
            ("I ate just right today.", "just right today"),
            ("I ate enough.", "enough"),
            ("I ate some food.", "some food"),
            ("Yes, I ate today.", "I ate today"),
            ("I ate my usual lunch.", "my usual lunch"),
        ]
        for (message, item) in cases {
            let tools = try await actions(server, writes: Collector(), userMessage: message)
            #expect(try await tool(tools, "log_meal").run(["description": .string(item), "source": .string(message)]).hasPrefix("Not logged."))
        }
        #expect(server.created.isEmpty)
    }

    @Test func mealPlansAndFabricatedQuotesNeverWrite() async throws {
        let server = try seededServer()
        let examples = [
            ("I’m thinking of having pizza for dinner.", "I’m thinking of having pizza for dinner."),
            ("I might have pizza for dinner.", "I had pizza for dinner."),
            ("I hadn't had pizza yet.", "I hadn't had pizza yet."),
            ("If I had pizza, would that work?", "I had pizza"),
            ("I had toast. I might have pizza tonight.", "I had toast."),
            ("I finished cooking pizza.", "I finished cooking pizza."),
        ]
        for (message, quote) in examples {
            let tools = try await actions(server, writes: Collector(), userMessage: message)
            let result = try await tool(tools, "log_meal").run(["description": "pizza", "source": .string(quote)])
            #expect(result.hasPrefix("Not logged."), .init(rawValue: message))
        }
        #expect(server.created.isEmpty)
    }

    @Test func doseHabitTaskAndBill() async throws {
        let server = try seededServer()
        let tools = try await actions(server, writes: Collector())
        let (client, session) = try await unlocked(server)
        let writer = ChroniclesWriter(client: client, session: session)

        // Dose: the scheduled 08:00 one, ticked taken
        #expect(try await tool(tools, "log_dose").run(["medication": "vitamin d", "status": "taken", "explicit": true]) == "Marked Vitamin D (08:00) taken.")
        let dose = try #require(server.doses.values.first)
        let doseRecord = try #require(server.openDose(dose["id"]!.string!))
        #expect(doseRecord["status"]?.string == "taken" && doseRecord["scheduledTime"]?.string == "08:00" && doseRecord["medicationPostId"]?.int == 40)
        // Vitamin D 1000 IU: a "medication" Meals row with 25 mcg, linked to this dose (as Chronicles' dashboard does)
        let mealID = try #require(server.created.last)
        let (_, mealMetadata) = try #require(server.decrypt(mealID))
        #expect(mealMetadata["_doseLink"]?.string == "40|2026-11-25|08:00")
        #expect(mealMetadata["_customFields"]?["mealType"]?.string == "medication")
        #expect(mealMetadata["_customFields"]?["vitaminD"]?.string == "25")
        #expect(mealMetadata["_customFields"]?["nutrientSource"]?["vitaminD"]?.string == "manual")
        try await writer.undo(.all([.restoreDose(uuid: dose["id"]!.string!, date: "2026-11-25", previous: nil), .deleteEntry(id: mealID)]))
        #expect(server.openDose(dose["id"]!.string!)?["status"]?.string == "pending")
        #expect(server.entries[mealID] == nil)

        // Habit: one more check-in on the 25th, in base 36
        #expect(try await tool(tools, "check_habit").run(["habit": "exercise", "explicit": true]) == "Checked off Exercise.")
        let log = try ChroniclesCrypto.openSetting(key: "habitLog", sealed: server.settings["habitLog"]!, keys: [server.masterKey])
        #expect(log["50"]?["2026-11"]?.string == "0100000000000000000000001")

        // Task: done, then undo puts it back
        #expect(try await tool(tools, "set_task_status").run(["task": "launch deck", "status": "done", "explicit": true]) == "Marked \"Finish launch deck\" done.")
        #expect(server.decrypt(10)?.1["_customFields"]?["isCompleted"]?.bool == true)

        // Bill: paid for its next due date; nothing about the amount reaches what Smith says
        let said = try await tool(tools, "mark_bill_paid").run(["bill": "rent", "explicit": true])
        #expect(said == "Rent marked paid for Thu 26 Nov.")
        #expect(!said.contains("1234") && !said.contains("$"))
        let bill = try #require(server.openBill("0b5c8f4e-8a51-4c3f-9d55-3a1f7c2e9b10"))
        #expect(bill["payments"]?.array?.first?["amountCents"]?.int == 123456)
        #expect(bill["payments"]?.array?.first?["forDue"]?.string == "2026-11-26")
        #expect(bill["notes"]?.string == "CANARY-LIVE-BILLNOTE") // the rest of the bill is kept as it was
    }

    @Test func notesNeverGoIntoTopicsKeptFromAI() async throws {
        let server = try seededServer()
        let tools = try await actions(server, writes: Collector())
        let refused = try await tool(tools, "save_note").run(["text": "a private thought", "topic": "Therapy notes", "explicit": true])
        #expect(refused.contains("keep Therapy notes from AI"))
        #expect(server.created.isEmpty)
        let saved = try await tool(tools, "save_note").run(["text": "Paint the shed blue", "topic": "Idea", "explicit": true])
        #expect(saved.hasPrefix("Saved to Idea."))
    }

    @Test func medicationNutrientsLikeChronicles() {
        #expect(MedNutrients.parse(name: "Vitamin D3", dosage: "1,000 IU") == ["vitaminD": 25])
        #expect(MedNutrients.parse(name: "B12", dosage: "1 mg") == ["vitaminB12": 1000])
        #expect(MedNutrients.parse(name: "Iron", dosage: "65 mg") == ["iron": 65])
        #expect(MedNutrients.parse(name: "Vitamin C", dosage: "1 g") == ["vitaminC": 1000])
        #expect(MedNutrients.parse(name: "Multivitamin", dosage: "1 tablet").isEmpty)
        #expect(MedNutrients.parse(name: "Cetirizine", dosage: "10 mg").isEmpty)
        #expect(MedNutrients.forDose(medicationFields: ["dosage": "1000 IU", "vitaminD": "50"], name: "Vitamin D") == ["vitaminD": 50])
        // A stale AI answer falls back to the name and dosage
        #expect(MedNutrients.forDose(medicationFields: ["dosage": "1000 IU", "vitaminD": "50", "doseNutrientSource": "ai", "doseNutrientBasis": "old"], name: "Vitamin D") == ["vitaminD": 25])
    }

    @Test func serverLimitsAndReKeys() async throws {
        let server = try seededServer()
        let (client, session) = try await unlocked(server)
        let sync = ChroniclesLiveSync(client: client, session: session)
        _ = try await sync.refresh(now: now)

        // 429: the day's entries used up — the tool says so in Chronicles' words, nothing is written
        server.lock.withLock { server.mode = "limit" }
        let tools = try await actions(server, writes: Collector())
        await #expect(throws: ChroniclesError.limit("The Chronicles AI app has added as many entries as it may in a day")) {
            _ = try await tool(tools, "add_task").run(["title": "Buy stamps", "explicit": true])
        }

        // 409 while moving to a new key: sync waits (Smith keeps what it has)
        server.lock.withLock { server.mode = "rekey" }
        await #expect(throws: ChroniclesError.rekeying("Chronicles is moving your journal to a new key. Try again once it has finished.")) {
            _ = try await sync.refresh(now: now)
        }

        // Done: everything is under a new key, so the key in memory opens nothing — never an empty day
        let newKey = SymmetricKey(size: .bits256)
        try server.lock.withLock {
            server.mode = nil
            for (id, row) in server.entries {
                guard let (content, metadata) = server.decrypt(id) else { continue }
                let reencrypted = try ChroniclesCrypto.encryptPost(content: content, metadata: metadata, id: id, key: newKey)
                var updatedRow = row.object!
                updatedRow["contentEncrypted"] = .string(reencrypted.contentEncrypted); updatedRow["contentIv"] = .string(reencrypted.contentIv)
                updatedRow["metadataEncrypted"] = .string(reencrypted.metadataEncrypted); updatedRow["metadataIv"] = .string(reencrypted.metadataIv)
                server.entries[id] = .object(updatedRow)
            }
        }
        await #expect(throws: ChroniclesError.keyChanged) { _ = try await ChroniclesLiveSync(client: client, session: session).refresh(now: now) }
    }

    @Test func smithNotesThingsOnHisOwn() {
        var store = AboutYouStore()
        let noted = store.note("Doctor's appointment went well; follow-up in March", category: .updates, day: "2026-11-25")
        #expect(noted?.text == "Wed 25 Nov: Doctor's appointment went well; follow-up in March")
        #expect(noted?.source == .noticed && noted?.confirmed == true)
        #expect(store.note("Wed 25 Nov: Doctor's appointment went well; follow-up in March", category: .updates, day: "2026-11-25") == nil)
        store.delete(noted!.id)
        #expect(store.note("Doctor's appointment went well; follow-up in March", category: .updates, day: "2026-11-25") != nil) // can be noted again
        store.paused = true
        #expect(store.note("Loves jazz", category: .likes) == nil)
    }

    @Test func habitDigitsAndShapes() {
        let next = ChroniclesWriter.incrementHabit(["7": ["2026-11": "1"]], habitID: 7, day: "2026-11-03", by: 1)
        #expect(next["7"]?["2026-11"]?.string == "101")
        let back = ChroniclesWriter.incrementHabit(next, habitID: 7, day: "2026-11-03", by: -1)
        #expect(back["7"]?["2026-11"]?.string == "1")
        #expect(ChroniclesShapes.parseNutrients(#"{"calories": 310.4, "protein": 9, "carbs": 54, "fat": 6, "iron": 0.456, "vitaminD": 0, "vitaminB12": 0, "vitaminC": 3.5}"#)?["iron"] == 0.46)
        #expect(ChroniclesShapes.parseNutrients(#"{"calories": 99999}"#) == nil)
        #expect(ChroniclesShapes.html("one\ntwo <b>") == "<p>one</p><p>two &lt;b&gt;</p>")
    }
}
