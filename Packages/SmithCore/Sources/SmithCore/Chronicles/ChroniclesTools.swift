import Foundation

/// What the action tools need from the app. Closures so the app can hand over
/// live state (and nil while Smith is locked).
public struct ChroniclesActionContext: Sendable {
    public var writer: @Sendable () async -> ChroniclesWriter?
    public var snapshot: @Sendable () async -> ChroniclesSnapshot?
    public var topicID: @Sendable ([String]) async -> Int?
    public var hiddenTopicIDs: @Sendable () async -> Set<Int>
    public var estimateNutrients: @Sendable (_ item: String, _ mealType: String?, _ ingredients: String?) async -> [String: Double]?
    /// The app shows an Undo chip (2 minutes) and refreshes its data.
    public var didWrite: @Sendable (WriteResult) async -> Void
    /// A medication's name and fields (for the nutrients a dose adds to Meals).
    public var medication: @Sendable (Int) async -> (name: String, fields: JSONValue)? = { _ in nil }
    /// Is a Meals row already linked to this dose?
    public var hasDoseLink: @Sendable (String) async -> Bool = { _ in false }
    /// The entry id of a day's wellness check-in, if there is one.
    public var wellnessEntryID: @Sendable (String) async -> Int? = { _ in nil }
    /// A check-in was just made for this day: the next update must find it, not make another.
    public var noteWellnessEntry: @Sendable (String, Int) async -> Void = { _, _ in }
    /// Their tagged journal and topic entries Smith may see (empty while journal sharing is off).
    public var taggedEntries: @Sendable () async -> [TaggedEntry] = { [] }
    /// What Smith recently changed and can still undo, newest first.
    public var recentChanges: @Sendable () async -> [(id: UUID, summary: String)] = { [] }
    /// Undoes one of `recentChanges` by its ID and says what happened.
    public var undoChange: @Sendable (UUID) async -> String = { _ in "Nothing to undo." }
    /// Topic ids already in use, so a topic Smith makes never takes one of them.
    public var takenTopicIDs: @Sendable () async -> Set<Int> = { [] }
    /// Bills marked private in Smith: their names never go to the model ("a bill").
    public var privateBillIDs: @Sendable () async -> Set<String> = { [] }
    /// Features the account keeps from AI in Chronicles ("habits", "doses", "bills", "vision").
    public var hiddenFeatures: @Sendable () async -> Set<String> = { [] }
    /// The Meals row linked to a dose (see `MedNutrients.linkKey`), if there is one.
    public var doseLinkEntryID: @Sendable (String) async -> Int? = { _ in nil }
    /// Every entry the AI app may see, as last synced (journal and topic entries alike).
    public var visibleEntries: @Sendable () async -> [LiveEntry] = { [] }
    /// Topic names by id (all of them; `sharedTopics` leaves out those kept from AI).
    public var topicNames: @Sendable () async -> [Int: String] = { [:] }
    public var mealLogs = MealLogReceipts()
    public var now: @Sendable () -> Date
    public var timeZone: TimeZone

    public init(writer: @escaping @Sendable () async -> ChroniclesWriter?, snapshot: @escaping @Sendable () async -> ChroniclesSnapshot?,
                topicID: @escaping @Sendable ([String]) async -> Int?, hiddenTopicIDs: @escaping @Sendable () async -> Set<Int>,
                estimateNutrients: @escaping @Sendable (String, String?, String?) async -> [String: Double]?,
                didWrite: @escaping @Sendable (WriteResult) async -> Void, now: @escaping @Sendable () -> Date = { Date() },
                timeZone: TimeZone = .current) {
        self.writer = writer; self.snapshot = snapshot; self.topicID = topicID; self.hiddenTopicIDs = hiddenTopicIDs
        self.estimateNutrients = estimateNutrients; self.didWrite = didWrite; self.now = now; self.timeZone = timeZone
    }

    var today: String { Day.key(for: now(), in: timeZone) }

    /// Nothing is saved into a topic the account keeps from AI: Smith couldn't see it
    /// afterwards, or mark it hidden (only Chronicles can).
    func isKeptFromAI(topic: Int) async -> Bool { await hiddenTopicIDs().contains(topic) }
    var calendar: Calendar { var gregorian = Calendar(identifier: .gregorian); gregorian.timeZone = timeZone; return gregorian }
}

/// Every action tool takes `explicit`: true only when they directly told Smith
/// to do it ("Smith, log meal…", "mark my vitamin D taken") or just said yes
/// to Smith's question. Otherwise the tool answers "ask first" and does nothing.
let explicitProperty: JSONValue = [
    "type": "boolean",
    "description": "Whether they asked for this change themselves, or said yes to it. With false, nothing is changed.",
]

func askFirst(_ what: String) -> String {
    "Not done. Nothing was changed, because explicit was false. The change: \(what)."
}

/// Direct write requests recognized in the user's own words.
enum ChroniclesWriteRequest {
    static func words(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }

    static func contains(_ phrase: String, in text: String) -> Bool {
        !phrase.isEmpty && (" " + text + " ").contains(" " + phrase + " ")
    }

    private static func requests(in message: String) -> [String] {
        // A greeting and the companion's name may come first ("hey Sam, record…"): any name, not a fixed one
        let command = #"^(?:(?:hey|hi|ok|okay|so|and|also|now) )?(?:[a-z]+ )?(?:(?:can|could|would|will) you |i d like you to |i want you to )?(?:please )?(?:log|record|add|save|update|mark|set|move|rate|put) "#
        var result: [String] = []
        message.enumerateSubstrings(in: message.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence else { return }
            let text = words(sentence)
            if text.range(of: command, options: .regularExpression) != nil { result.append(text) }
        }
        return result
    }

    /// Changing something already in their Media journal: a request that names it, or a plain
    /// yes to what Smith just offered to do (the yes answers his question, so it names nothing).
    static func allowsMediaUpdate(title: String, in message: String) -> Bool {
        if GoAhead.isYes(message) { return true }
        let title = words(title)
        return requests(in: message).contains { contains(title, in: $0) }
    }

    /// Adding a title: a request that names it and says it goes to their media, or a plain yes
    /// to Smith's offer to add it.
    static func allowsMedia(title: String, in message: String) -> Bool {
        if GoAhead.isYes(message) { return true }
        let title = words(title)
        return requests(in: message).contains { text in
            guard contains(title, in: text) else { return false }
            let context = (" " + text + " ").replacingOccurrences(of: " " + title + " ", with: " ")
                .trimmingCharacters(in: .whitespaces)
            let destination = #"\b(?:to|in|on|under|as) (?:my |the |a )?(?:media(?: journal| library)?|reading list|watch ?list|books|movies|films|tv shows|music|book|movie|film|tv show|album|song)\b"#
            if context.range(of: destination, options: .regularExpression) != nil { return true }
            let kind = #"\b(?:log|record|add|save|update|mark|rate) (?:my |the |a )?(?:book|movie|film|tv show|album|song) "#
            let namedTitle = kind + NSRegularExpression.escapedPattern(for: title) + #"\b"#
            return text.range(of: namedTitle, options: .regularExpression) != nil
                && !contains("shopping list", in: context)
        }
    }

    static func allowsEatingRating(_ rating: String, in message: String) -> Bool {
        let rating = rating.replacingOccurrences(of: "_", with: " ")
        return requests(in: message).contains { text in
            guard contains(rating, in: text) else { return false }
            let eating = #"\b(?:ate|eating|food intake|portion size)\b"#
            let qualified = #"\b(?:not|never|instead of|rather than|don t|didn t|wasn t|might|maybe|thinking|considering)\b"#
            return text.range(of: eating, options: .regularExpression) != nil
                && text.range(of: qualified, options: .regularExpression) == nil
        }
    }
}

/// Loose name matching: the best item whose words include the asked-for words.
/// More than one equally good match (two with exactly that name included) is no match:
/// the candidates come back so Smith asks which. `firstOnExactTie`: when several have
/// exactly the asked-for name, take the first (for lists where the first is the newest).
func bestMatch<T>(_ items: [T], name: (T) -> String, query: String, firstOnExactTie: Bool = false) -> (match: T?, candidates: [String]) {
    let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 1 }
    guard !words.isEmpty else { return (nil, []) }
    let scored = items.map { item -> (T, Int) in
        let itemName = name(item).lowercased()
        if itemName == query.lowercased() { return (item, 1000) }
        return (item, words.filter { itemName.contains($0) }.count)
    }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
    guard let top = scored.first else { return (nil, []) }
    let ties = scored.filter { $0.1 == top.1 }
    if ties.count > 1, top.1 < 1000 || !firstOnExactTie { return (nil, ties.prefix(5).map { name($0.0) }) }
    return (top.0, [])
}

/// Meal writes remembered while Smith stays unlocked, including writes still in progress.
public actor MealLogReceipts {
    private struct Meal: Hashable {
        let item: String
        let source: String
        let day: String
        let mealType: String
        let loggedTime: String
        let reportedTime: String?

        func matches(_ other: Self) -> Bool {
            guard item == other.item, day == other.day else { return false }
            if source == other.source { return true }
            guard mealType == other.mealType else { return false }
            return other.reportedTime.map { $0 == loggedTime } ?? true
        }
    }

    private var saving: Set<Meal> = []
    private var saved: [Meal: Int] = [:]

    public init() {}

    fileprivate func save(item: String, source: String, day: String, mealType: String,
                          loggedTime: String, reportedTime: String?,
                          write: @Sendable () async throws -> WriteResult) async throws -> WriteResult? {
        let meal = Meal(item: item, source: source, day: day, mealType: mealType,
                        loggedTime: loggedTime, reportedTime: reportedTime)
        guard !saving.contains(where: { $0.matches(meal) }),
              !saved.keys.contains(where: { $0.matches(meal) }) else { return nil }
        saving.insert(meal)
        defer { saving.remove(meal) }
        let receipt = try await write()
        if case .deleteEntry(let id) = receipt.undo { saved[meal] = id }
        return receipt
    }

    public func forget(entryID: Int) {
        saved = saved.filter { $0.value != entryID }
    }
}

public struct LogMealTool: LocalTool {
    let context: ChroniclesActionContext
    let userMessage: String
    /// Their earlier messages in this conversation, newest first: a meal named in any of them may
    /// be logged when they ask ("log it", "yes", "try again").
    let earlierMessages: [String]
    public init(_ context: ChroniclesActionContext, userMessage: String, earlierMessages: [String] = []) {
        self.context = context
        self.userMessage = userMessage
        self.earlierMessages = earlierMessages
    }
    public var changesData: Bool { true }
    public var name: String { "log_meal" }
    public var description: String {
        "Logs something they ate or drank in Chronicles (Meals), saved at once, with an Undo chip on screen for 2 minutes. "
            + "Use a sentence from their latest message that confirms they ate or drank it or directly asks you to log it; "
            + "set explicit true when they asked you to log it or said yes to your offer. "
            + "Copy the name of an actual food or drink verbatim. Comments like eating enough, eating well, or just right name no food. "
            + "For a second serving of the same item in the same meal, use its distinct time if they gave one. Nutrients are estimated."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "description": ["type": "string", "description": "The words for what they had, copied from their message."],
            "source": ["type": "string", "description": "The full sentence from their latest message confirming this meal or asking to log it, copied verbatim."],
            "meal_type": ["type": "string", "enum": ["breakfast", "lunch", "dinner", "snack", "supplement"]],
            "day": ["type": "string", "description": "YYYY-MM-DD when it wasn't today (\"last night\"). Default today."],
            "time": ["type": "string", "description": "HH:MM, if they said when. Default now."],
            "ingredients": ["type": "string"],
            "explicit": explicitProperty,
        ], "required": ["description", "source"], "additionalProperties": false]
    }
    static let mealTypes = ["breakfast", "lunch", "dinner", "snack", "supplement"]
    static let maxIngredients = 2000

    public func run(_ input: JSONValue) async throws -> String {
        let item = input["description"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !item.isEmpty else { return "No meal given." }
        var day = context.today
        if let asked = input["day"]?.string {
            guard let realDay = validDay(asked) else { return "day must be a real date, YYYY-MM-DD." }
            guard realDay <= context.today else { return "That day hasn't come yet; only meals they've had are logged." }
            day = realDay
        }
        let itemWords = ChroniclesWriteRequest.words(item)
        let source = input["source"]?.string ?? ""
        // Logged when the food is one they named in this conversation (now or earlier, loosely: a typo
        // fixed or a rewording still counts): nothing is logged that they never mentioned, and Undo
        // stays on screen for two minutes
        let askedNow = Self.asksToLog(userMessage)
        let named = ([userMessage] + earlierMessages).contains { message in Self.namesMeal(itemWords, in: message) }
        guard Self.confirmsMeal(itemWords, source: source, in: userMessage) || (askedNow && named) else {
            if !askedNow { return "Not logged. They haven't asked for it to be logged; offer, and log it when they say yes." }
            return "Not logged: \"\(item)\" isn't a food they named in this conversation. Use the food's name in their own words."
        }
        guard let topic = await context.topicID(["Meals"]) else { return "There's no Meals topic in their Chronicles yet." }
        if await context.isKeptFromAI(topic: topic) { return "They keep Meals from AI, so you can't log it. They can add it in Chronicles." }
        let now = context.now()
        let mealType = input["meal_type"]?.string.flatMap { Self.mealTypes.contains($0) ? $0 : nil }
            ?? ChroniclesShapes.mealForNow(now, calendar: context.calendar)
        let reportedTime = normalTime(input["time"]?.string)
        let time = reportedTime ?? ChroniclesShapes.clockTime(now, calendar: context.calendar)
        let ingredients = input["ingredients"]?.string.map { String($0.prefix(Self.maxIngredients)) }
        let mealDay = day
        let receipt = try await context.mealLogs.save(item: itemWords, source: ChroniclesWriteRequest.words(source),
                                                  day: mealDay, mealType: mealType, loggedTime: time,
                                                  reportedTime: reportedTime) {
            let nutrients = await context.estimateNutrients(item, mealType, ingredients)
            try Task.checkCancellation()
            guard let writer = await context.writer() else { throw ChroniclesError.locked }
            let shape = ChroniclesShapes.meal(name: item, mealType: mealType, date: mealDay, time: time, ingredients: ingredients,
                                              topicID: topic, nutrients: nutrients)
            let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: now)
            let caloriesNote = nutrients?["calories"].map { ", about \(Int($0)) calories" } ?? ""
            let when = mealDay == context.today ? "" : " on \(Day.short(mealDay))"
            return WriteResult(summary: "Logged \(item) for \(mealType)\(when)\(caloriesNote).", undo: .deleteEntry(id: id))
        }
        guard let receipt else {
            return "No second entry added. This meal is already saved or is being saved. If this is a separate serving, ask when it was."
        }
        await context.didWrite(receipt)
        return receipt.summary + " (Undo is available for 2 minutes.)"
    }

    private static let vagueMealWords: Set<Substring> = [
        "a", "all", "an", "and", "as", "ate", "bit", "breakfast", "day", "did", "dinner", "drink", "drinks",
        "drank", "eaten", "enough", "everything", "fine", "food", "good", "had", "have", "healthy", "i", "it",
        "just", "little", "lot", "lunch", "meal", "meals", "more", "much", "my", "normal", "normally", "nothing",
        "of", "okay", "ok", "plenty", "properly", "right", "sensible", "snack", "some", "something", "supper",
        "that", "the", "this", "three", "time", "times", "today", "too", "usual", "usually", "ve", "very",
        "well", "yes", "yesterday",
    ]

    /// Their latest message asks for it to be logged, or agrees: a request word anywhere, a yes,
    /// "try again", "do it", "go ahead".
    static func asksToLog(_ message: String) -> Bool {
        GoAhead.isYes(message)
            || message.range(of: #"\b(log|logged|record|save|add|track|note it|write it down|try again|do it|go ahead|put it in)\b"#,
                             options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The meal is named in their message (with a real food word, not only "lunch" or "something"),
    /// and the message doesn't say they didn't have it.
    static func namesMeal(_ item: String, in message: String) -> Bool {
        let messageWords = ChroniclesWriteRequest.words(message)
        // Its food words, most of them in what they said, in any order: a typo fixed ("breakddown")
        // or a rewording ("burger and tots") still counts; a food they never mentioned doesn't
        let foodWords = item.split(separator: " ").filter { word in word.contains(where: \.isLetter) && !vagueMealWords.contains(word) && word != "with" }
        let said = Set(messageWords.split(separator: " "))
        let matched = foodWords.filter { word in said.contains(word) || said.contains(word + "s") || (word.hasSuffix("s") && said.contains(word.dropLast())) }
        guard !foodWords.isEmpty, matched.count * 2 >= foodWords.count else { return false }
        let notHad = #"\b(?:didn t|did not|haven t|have not|never|skipped|not going to|won t)\b"#
        return messageWords.range(of: notHad, options: .regularExpression) == nil
    }

    /// Match a full sentence from the user so the model cannot quote around a qualifier.
    private static func confirmsMeal(_ item: String, source: String, in message: String) -> Bool {
        let sourceWords = ChroniclesWriteRequest.words(source)
        guard item.split(separator: " ").contains(where: { $0.contains(where: \.isLetter) && !vagueMealWords.contains($0) }),
              ChroniclesWriteRequest.contains(item, in: sourceWords) else { return false }
        var matched = false
        message.enumerateSubstrings(in: message.startIndex..., options: .bySentences) { sentence, _, _, stop in
            if let sentence, ChroniclesWriteRequest.words(sentence) == sourceWords {
                matched = true
                stop = true
            }
        }
        guard matched else { return false }

        let request = #"^(?:(?:hey|hi|ok|okay|so|and|also|now) )?(?:[a-z]+ )?(?:(?:can|could|would|will) you |i d like you to |i want you to )?(?:please )?(?:log|record|add|save) "#
        let rest = sourceWords.replacingOccurrences(of: request, with: "", options: .regularExpression)
        let uncertain = #"\b(?:if|might|maybe|may|perhaps|not|never|haven t|hasn t|hadn t|didn t|wasn t|would|could|should|consider(?:ing|ed)?|thinking|plan(?:ning|ned)?|want(?:ed)?|going to|will|i ll|tomorrow)\b"#
        guard rest.range(of: uncertain, options: .regularExpression) == nil else { return false }
        if rest != sourceWords { return true }

        let hadMeal = #"\bi (?:just |already |also |only |did )?(?:ate|drank|finished eating|finished drinking|ordered and ate|had(?! an? (?:thought|idea|craving|question|dream|feeling)))\b"#
        let justFinished = #"\bi(?: ve| have) (?:just |already )?(?:eaten|drunk|had|finished eating|finished drinking)\b"#
        let mealDescription = #"\b(?:my )?(?:breakfast|lunch|dinner|snack|supper) (?:was|consisted of)\b"#
        return [hadMeal, justFinished, mealDescription].contains {
            sourceWords.range(of: $0, options: .regularExpression) != nil
        }
    }
}

public struct LogDoseTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "log_dose" }
    public var description: String { "Mark a medication dose taken or skipped in Chronicles. Scheduled medications tick the next untaken dose today; as-needed ones log a new dose." }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "medication": ["type": "string", "description": "Its name, e.g. \"vitamin D\""],
            "status": ["type": "string", "enum": ["taken", "skipped"]],
            "time": ["type": "string", "description": "HH:MM of the scheduled dose, if they named one"],
            "explicit": explicitProperty,
        ], "required": ["medication", "status", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let query = input["medication"]?.string ?? ""
        let status = input["status"]?.string == "skipped" ? "skipped" : "taken"
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let (medication, candidates) = bestMatch(snapshot.medications.filter(\.isActive), name: \.name, query: query)
        guard let medication else {
            return candidates.isEmpty ? "No active medication matches \"\(query)\"." : "Which one? \(candidates.joined(separator: ", "))."
        }
        guard input["explicit"]?.bool == true else { return askFirst("mark \(medication.name) \(status)") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        guard let medID = Int(medication.id) else { return "That medication can't be updated." }
        let today = context.today
        if medication.frequency == "as_needed" || medication.scheduleTimes.isEmpty {
            guard status == "taken" else { return "As-needed medications are only logged when taken." }
            let undo = try await writer.logAsNeededDose(medicationID: medID, date: today, now: context.now())
            let meal = await addToMeals(writer, medicationID: medID, time: ChroniclesShapes.clockTime(context.now(), calendar: context.calendar))
            let writeResult = WriteResult(summary: "Logged a dose of \(medication.name).", undo: meal.map { .all([undo, $0]) } ?? undo)
            await context.didWrite(writeResult)
            return writeResult.summary
        }
        let times = medication.scheduleTimes.map { String($0.prefix(5)) }
        // Which times are ticked, as Chronicles has them now: what Smith holds can be a
        // moment old, and two doses logged in one answer must tick two different times
        var done = Set(snapshot.doseLogs.filter { $0.medicationID == medication.id && $0.date == today && $0.status != "pending" }.map(\.scheduledTime))
        if let fresh = try? await writer.tickedDoseTimes(medicationID: medID, date: today) { done = fresh }
        let time = normalTime(input["time"]?.string).flatMap { askedTime in times.contains(askedTime) ? askedTime : nil }
            ?? times.first { !done.contains($0) }
        guard let time else { return "\(medication.name) is already ticked for today." }
        var undos = [try await writer.logDose(medicationID: medID, scheduledTime: time, date: today, status: status, takenAt: nil)]
        if status == "taken" {
            if let meal = await addToMeals(writer, medicationID: medID, time: time) { undos.append(meal) }
        } else if let row = await context.doseLinkEntryID(MedNutrients.linkKey(medicationID: medID, date: today, time: time)) {
            // Skipped after all: the Meals row the earlier tick added goes too, so the
            // day's nutrients don't count a dose that wasn't taken
            if let kept = try? await writer.deleteEntry(id: row) { undos.append(.restoreDeleted(changeID: kept)) }
        }
        let writeResult = WriteResult(summary: "Marked \(medication.name) (\(time)) \(status).", undo: undos.count == 1 ? undos[0] : .all(undos))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

extension LogDoseTool {
    /// The Today page's tick: one scheduled dose, by the medication's id and the dose's
    /// time, marked taken (with its Meals row, as the tool adds one). Throws when it can't.
    public func markTaken(medicationID: String, time: String) async throws {
        guard let snapshot = await context.snapshot(),
              let medication = snapshot.medications.first(where: { $0.id == medicationID && $0.isActive }) else {
            throw ChroniclesError.notFound("That medication isn’t in Chronicles any more.")
        }
        guard let writer = await context.writer() else { throw ChroniclesError.locked }
        let scheduledTime = String(time.prefix(5))
        guard let medID = Int(medication.id), medication.scheduleTimes.map({ String($0.prefix(5)) }).contains(scheduledTime) else {
            throw ChroniclesError.notFound("That dose isn’t on \(medication.name)’s schedule any more.")
        }
        let undo = try await writer.logDose(medicationID: medID, scheduledTime: scheduledTime, date: context.today, status: "taken", takenAt: nil)
        let meal = await addToMeals(writer, medicationID: medID, time: scheduledTime)
        await context.didWrite(WriteResult(summary: "Marked \(medication.name) (\(scheduledTime)) taken.", undo: meal.map { .all([undo, $0]) } ?? undo))
    }

    /// Chronicles' dashboard adds a "medication" Meals row for a dose with vitamins
    /// or minerals in it; Smith does the same. Returns its undo, or nil when nothing was added.
    func addToMeals(_ writer: ChroniclesWriter, medicationID: Int, time: String) async -> UndoAction? {
        let today = context.today
        let link = MedNutrients.linkKey(medicationID: medicationID, date: today, time: time)
        guard !(await context.hasDoseLink(link)), let medication = await context.medication(medicationID) else { return nil }
        let values = MedNutrients.forDose(medicationFields: medication.fields, name: medication.name)
        guard MedNutrients.hasAny(values), let topic = await context.topicID(["Meals"]), !(await context.isKeptFromAI(topic: topic)) else { return nil }
        let row = MedNutrients.mealRow(name: medication.name, dosage: medication.fields["dosage"]?.string ?? "", values: values, date: today,
                                       time: ChroniclesShapes.clockTime(context.now(), calendar: context.calendar), topicID: topic, link: link, createdAt: nil)
        guard let id = try? await writer.createEntry(content: row.content, metadata: row.metadata, now: context.now()) else { return nil }
        return .deleteEntry(id: id)
    }
}

public struct CheckHabitTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "check_habit" }
    public var description: String { "Check off a habit in Chronicles for today (or a given day)." }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "habit": ["type": "string"],
            "day": ["type": "string", "description": "YYYY-MM-DD; default today"],
            "explicit": explicitProperty,
        ], "required": ["habit", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let query = input["habit"]?.string ?? ""
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let (habit, candidates) = bestMatch(snapshot.habits.filter(\.isActive), name: \.name, query: query)
        guard let habit else {
            return candidates.isEmpty ? "No active habit matches \"\(query)\"." : "Which one? \(candidates.joined(separator: ", "))."
        }
        // The habit log is kept from AI: Smith can't read it, so it must not save over it
        if await context.hiddenFeatures().contains("habits") {
            return "They keep habits from AI in Chronicles, so you can't check one off. They can do it in Chronicles."
        }
        var day = context.today
        if let asked = input["day"]?.string {
            guard let realDay = validDay(asked) else { return "day must be a real date, YYYY-MM-DD." }
            day = realDay
        }
        guard input["explicit"]?.bool == true else { return askFirst("check off \(habit.name)") }
        guard let writer = await context.writer(), let id = Int(habit.id) else { return "Smith is locked; unlock first." }
        // Check-ins seen before: a log that doesn't come back now is not a reason to start a new one
        let undo = try await writer.checkHabit(habitID: id, day: day, logExpected: snapshot.habits.contains { !$0.log.isEmpty })
        let writeResult = WriteResult(summary: "Checked off \(habit.name)\(day == context.today ? "" : " for \(Day.short(day))").", undo: undo)
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public struct SaveNoteTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "save_note" }
    public var description: String {
        "Saves something as a Chronicles entry, in Journal or in a topic they name (e.g. Idea, Quote, Mantra), at once, with "
            + "an Undo chip on screen for 2 minutes. It works the same whether they ask for it or say something worth keeping "
            + "in passing: an idea, a plan, a decision, a thought they'll want later, something that happened. "
            + "Always ask and wait for their confirmation before saving an idea. For other entries, be proactive and "
            + "write a note capturing what they said when appropriate. "
            + "Something they sent that is to be kept as it is (a pasted chat, an article, a long message) goes through "
            + "save_message, which copies it word for word; this conversation itself through save_conversation."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "text": ["type": "string", "description": "What to save: their words, or a note capturing what they said"],
            "topic": ["type": "string", "description": "Topic name; default Journal"],
        ], "required": ["text"], "additionalProperties": false]
    }
    static let maxText = 20_000

    public func run(_ input: JSONValue) async throws -> String {
        let text = input["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return "Nothing to save." }
        guard text.count <= Self.maxText else {
            return "That's too long to write out as a note. If it's something they sent, save it word for word with save_message."
        }
        let topicName = String((input["topic"]?.string ?? "Journal").prefix(ExportParser.maxName))
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await context.topicID([topicName]) else { return "There's no \(topicName) topic in Chronicles yet." }
        if ExportParser.kind(of: topicName) != nil { return "\(topicName) has its own fields; use the matching tool instead." }
        if await context.isKeptFromAI(topic: topic) {
            return "They keep \(topicName) from AI, so you can't save there. They can add it in Chronicles."
        }
        let id = try await writer.createEntry(content: ChroniclesShapes.html(text), metadata: ["_taxonomyId": .number(Double(topic))], now: context.now())
        let writeResult = WriteResult(summary: "Saved to \(topicName).", undo: .deleteEntry(id: id))
        await context.didWrite(writeResult)
        return writeResult.summary + " (Undo is available for 2 minutes.)"
    }
}

/// Saves this conversation word for word. The app supplies the transcript itself, so it
/// is never retold, summarized or tidied by the model.
public struct SaveConversationTool: LocalTool {
    let context: ChroniclesActionContext
    /// (who said it, exactly what was said), in order.
    let transcript: @Sendable () async -> [(speaker: String, text: String)]
    public init(_ context: ChroniclesActionContext, transcript: @escaping @Sendable () async -> [(speaker: String, text: String)]) {
        self.context = context; self.transcript = transcript
    }
    public var changesData: Bool { true }
    public var name: String { "save_conversation" }
    public var description: String {
        "Save this whole conversation, exactly as it was said, word for word, as a Chronicles entry (Journal unless they "
            + "name a topic). Use this whenever they ask to save the conversation or the transcript. The app copies the "
            + "transcript itself; you don't write it."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "topic": ["type": "string", "description": "Topic name; default Journal"],
            "explicit": explicitProperty,
        ], "required": ["explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let topicName = input["topic"]?.string ?? "Journal"
        guard input["explicit"]?.bool == true else { return askFirst("save this conversation to \(topicName)") }
        let lines = await transcript().filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !lines.isEmpty else { return "There's nothing in this conversation to save yet." }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await context.topicID([topicName]) else { return "There's no \(topicName) topic in Chronicles yet." }
        if ExportParser.kind(of: topicName) != nil { return "\(topicName) has its own fields; choose another topic." }
        if await context.isKeptFromAI(topic: topic) {
            return "They keep \(topicName) from AI, so you can't save there. They can add it in Chronicles."
        }
        let text = Self.format(lines)
        let id = try await writer.createEntry(content: ChroniclesShapes.html(text), metadata: ["_taxonomyId": .number(Double(topic))], now: context.now())
        let writeResult = WriteResult(summary: "Saved the whole conversation, word for word, to \(topicName).", undo: .deleteEntry(id: id))
        await context.didWrite(writeResult)
        return writeResult.summary
    }

    /// "Speaker: what they said", one turn after another, with nothing changed.
    public static func format(_ lines: [(speaker: String, text: String)]) -> String {
        lines.map { "\($0.speaker): \($0.text.trimmingCharacters(in: .whitespacesAndNewlines))" }.joined(separator: "\n")
    }
}

/// Saves, word for word, something they sent in this conversation — above all a long paste (another
/// chat, an article, notes). The app copies their message itself, so it is never retyped, cut short
/// or summarized by the model, however long it is; past what one entry can carry it is saved in parts.
public struct SaveMessageTool: LocalTool {
    let context: ChroniclesActionContext
    /// What they sent, in order (their messages only).
    let messages: @Sendable () async -> [String]
    public init(_ context: ChroniclesActionContext, messages: @escaping @Sendable () async -> [String]) {
        self.context = context; self.messages = messages
    }
    public var changesData: Bool { true }
    public var name: String { "save_message" }
    public var description: String {
        "Saves, word for word, something they sent in this conversation as a Chronicles entry (Journal unless they name a "
            + "topic): a pasted chat from another app, an article, notes, a long message. The app copies their message "
            + "itself, however long, so you never retype it: whenever what is to be saved is something they sent, use this, "
            + "not save_note. With nothing to pick it by, their most recent long message is saved; \"all\" saves everything "
            + "they sent here, in order. Saved at once, with an Undo chip on screen for 2 minutes."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "starts_with": ["type": "string", "description": "A few words from the start of the message, to pick which one. Default: their most recent long message."],
            "all": ["type": "boolean", "description": "Everything they sent in this conversation, in order, as one entry"],
            "title": ["type": "string", "description": "A short title to put above it, e.g. \"ChatGPT: planning the move\". Optional."],
            "topic": ["type": "string", "description": "Topic name; default Journal"],
        ], "additionalProperties": false]
    }
    /// One entry carries at most this much (the server takes 5 MB a request, and the text is
    /// encrypted and sent as base64); anything longer is saved in parts.
    static let partSize = 200_000
    /// A message this long is "long" (a paste) when none is named.
    static let longMessage = 400

    public func run(_ input: JSONValue) async throws -> String {
        let sent = await messages()
        let text: String
        if input["all"]?.bool == true {
            text = sent.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        } else {
            guard let picked = Self.pick(sent, startsWith: input["starts_with"]?.string) else {
                return input["starts_with"] == nil ? "There's nothing they sent in this conversation to save yet."
                    : "None of their messages here starts with that. Give a few words from its start, or leave it out for their most recent long message."
            }
            text = picked
        }
        guard !text.isEmpty else { return "There's nothing they sent in this conversation to save yet." }
        let topicName = String((input["topic"]?.string ?? "Journal").prefix(ExportParser.maxName))
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await context.topicID([topicName]) else { return "There's no \(topicName) topic in Chronicles yet." }
        if ExportParser.kind(of: topicName) != nil { return "\(topicName) has its own fields; choose another topic." }
        if await context.isKeptFromAI(topic: topic) {
            return "They keep \(topicName) from AI, so you can't save there. They can add it in Chronicles."
        }
        let title = input["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200).description ?? ""
        let parts = Self.parts(text, size: Self.partSize)
        for (partIndex, part) in parts.enumerated() {
            let head = parts.count > 1 ? "\(title.isEmpty ? "Saved message" : title) (part \(partIndex + 1) of \(parts.count))" : title
            let body = head.isEmpty ? part : "\(head)\n\(part)"
            let id = try await writer.createEntry(content: ChroniclesShapes.html(body), metadata: ["_taxonomyId": .number(Double(topic))], now: context.now())
            await context.didWrite(WriteResult(summary: "Saved part \(partIndex + 1) to \(topicName).", undo: .deleteEntry(id: id)))
        }
        let size = text.count >= 1000 ? "\(text.count / 1000)k characters" : "\(text.count) characters"
        return parts.count > 1
            ? "Saved it word for word to \(topicName) (\(size)), in \(parts.count) entries. (Undo is available for 2 minutes.)"
            : "Saved it word for word to \(topicName) (\(size)). (Undo is available for 2 minutes.)"
    }

    /// The message to save: the one starting with these words (else containing them), most recent
    /// first; with none named, their most recent long message, else the one before this request.
    public static func pick(_ sent: [String], startsWith: String?) -> String? {
        let list = sent.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !list.isEmpty else { return nil }
        let normalized: (String) -> String = { $0.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        if let words = startsWith.map(normalized), !words.isEmpty {
            return list.last { normalized($0).hasPrefix(words) } ?? list.last { normalized($0).contains(words) }
        }
        if let long = list.last(where: { $0.count >= longMessage }) { return long }
        return list.count > 1 ? list[list.count - 2] : list[0]
    }

    /// The text in pieces of at most `size` characters, broken at a line where one falls near the end.
    public static func parts(_ text: String, size: Int) -> [String] {
        guard text.count > size, size > 0 else { return [text] }
        var pieces: [String] = []
        var rest = Substring(text)
        while rest.count > size {
            let limit = rest.index(rest.startIndex, offsetBy: size)
            let window = rest[rest.startIndex..<limit]
            // A line break in the last fifth of the piece, so a paragraph isn't split; else cut at the size
            let floor = rest.index(rest.startIndex, offsetBy: size * 4 / 5)
            let cut = window.lastIndex(of: "\n").flatMap { $0 >= floor ? $0 : nil } ?? limit
            pieces.append(String(rest[rest.startIndex..<cut]))
            rest = rest[cut...].drop(while: { $0 == "\n" })
        }
        if !rest.isEmpty { pieces.append(String(rest)) }
        return pieces
    }
}

public struct AddTaskTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "add_task" }
    public var description: String { "Add a task to Chronicles." }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "title": ["type": "string"],
            "date": ["type": "string", "description": "YYYY-MM-DD to plan it for"],
            "time": ["type": "string", "description": "HH:MM"],
            "deadline": ["type": "string", "description": "YYYY-MM-DD"],
            "priority": ["type": "string", "enum": ["urgent", "high", "medium", "low", "none"]],
            "goal": ["type": "string", "description": "A goal it belongs to, by name"],
            "explicit": explicitProperty,
        ], "required": ["title", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let title = input["title"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !title.isEmpty else { return "No task given." }
        // Checked like edit_task's: nothing the model sends is saved as it came
        var date: String?, deadline: String?, time: String?
        if let askedDate = input["date"]?.string { guard let realDate = validDay(askedDate) else { return "date must be a real date, YYYY-MM-DD." }; date = realDate }
        if let askedDeadline = input["deadline"]?.string { guard let realDeadline = validDay(askedDeadline) else { return "deadline must be a real date, YYYY-MM-DD." }; deadline = realDeadline }
        if let askedTime = input["time"]?.string { guard let checkedTime = normalTime(askedTime) else { return "time must be HH:MM (24-hour)." }; time = checkedTime }
        let priority = input["priority"]?.string.flatMap { taskPriorities.contains($0) ? $0 : nil }
        // A time with no day: the deadline's day, or today (Chronicles' editor does the same)
        if time != nil, date == nil { date = deadline ?? context.today }
        guard input["explicit"]?.bool == true else { return askFirst("add \"\(title)\" as a task") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await context.topicID(["Task", "Tasks"]) else { return "There's no Task topic in Chronicles yet." }
        if await context.isKeptFromAI(topic: topic) { return "They keep tasks from AI, so you can't add one. They can add it in Chronicles." }
        var goalID: Int?
        if let goalName = input["goal"]?.string, let snapshot = await context.snapshot() {
            goalID = bestMatch(snapshot.goals, name: \.title, query: goalName).match.flatMap { Int($0.id) }
        }
        let shape = ChroniclesShapes.task(title: title, date: date, time: time, deadline: deadline, priority: priority,
                                          goalID: goalID, topicID: topic)
        let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: context.now())
        let writeResult = WriteResult(summary: "Added the task \"\(title)\".", undo: .deleteEntry(id: id))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

/// Adds a book, movie, TV show or music to their Media journal.
public struct AddMediaTool: LocalTool {
    let context: ChroniclesActionContext
    let userMessage: String
    public init(_ context: ChroniclesActionContext, userMessage: String) {
        self.context = context
        self.userMessage = userMessage
    }
    public var changesData: Bool { true }
    public var name: String { "add_media" }
    public var description: String {
        "Adds a book, movie, TV show or music to their Media journal in Chronicles, saved at once, with an Undo chip on screen "
            + "for 2 minutes. Use only when their latest message asks to save that title as media or to their reading or watch list. "
            + "Use a shelf when stated (current, want, done, paused, didn't finish). Fill in the creator, year and genre when certain; "
            + "leave out what you don't. A rating or notes only from what they told you. Something already there is changed "
            + "with update_media."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "title": ["type": "string"],
            "type": ["type": "string", "enum": ["book", "movie", "tv", "music"]],
            "creator": ["type": "string", "description": "Author, director, show creator or artist"],
            "album": ["type": "string", "description": "Music: the album a song is on"],
            "season": ["type": "string", "description": "TV: which season(s), like \"Season 2\""],
            "year": ["type": "string", "description": "Year it came out, YYYY"],
            "genre": ["type": "string"],
            "shelf": ["type": "string", "enum": ["current", "want", "done", "paused", "dnf"]],
            "rating": ["type": "number", "description": "Their own rating, 0.5 to 5 in halves. Only if they gave one."],
            "progress": ["type": "integer", "description": "How far through, 0 to 100 percent"],
            "notes": ["type": "string", "description": "Their own words about it. Only if they gave some."],
        ], "required": ["title", "type"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let title = input["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return "No title given." }
        guard let type = input["type"]?.string, ["book", "movie", "tv", "music"].contains(type) else { return "type must be book, movie, tv or music." }
        guard ChroniclesWriteRequest.allowsMedia(title: title, in: userMessage) else {
            return "Not saved. This needs their direct request to save the named title as media. Continue the conversation."
        }
        let shelf = input["shelf"]?.string.flatMap { ["current", "want", "done", "paused", "dnf"].contains($0) ? $0 : nil } ?? ""
        // Halves from 0.5 to 5; anything else is no rating
        let rating = (input["rating"]?.double).map { (max(0, min(5, $0)) * 2).rounded() / 2 } ?? 0
        var progress = max(0, min(100, input["progress"]?.int ?? 0))
        if shelf == "done", progress == 0 { progress = 100 }
        let year = input["year"]?.string ?? input["year"]?.int.map(String.init) ?? ""
        func text(_ field: String) -> String { input[field]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let label = ["book": "book", "movie": "movie", "tv": "TV show", "music": "music"][type] ?? type
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await context.topicID(["Media", "Media journal", "Media library"]) else {
            return "There's no Media topic in Chronicles yet. They can open Media in Chronicles once to make it."
        }
        if await context.isKeptFromAI(topic: topic) { return "They keep their Media journal from AI, so you can't add to it. They can add it in Chronicles." }
        // Already there (the same title and kind): not added twice
        if let existing = await context.snapshot()?.media?.first(where: { $0.type == type && EntryTags.same($0.title, title) }) {
            return "\"\(existing.title)\" is already in their Media journal\(existing.shelf.isEmpty ? "" : " (\(existing.shelfLabel))"). Nothing was added; update_media changes it."
        }
        let shape = ChroniclesShapes.media(title: title, type: type, creator: text("creator"), album: text("album"), season: text("season"),
                                           year: year.trimmingCharacters(in: .whitespaces), genre: text("genre"), rating: rating,
                                           shelf: shelf, progress: progress, notes: text("notes"), topicID: topic)
        let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: context.now())
        let writeResult = WriteResult(summary: "Added the \(label) \"\(title)\" to the Media journal.", undo: .deleteEntry(id: id))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public struct SetTaskStatusTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "set_task_status" }
    public var description: String { "Mark a Chronicles task done, in progress, or back to to-do." }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "task": ["type": "string", "description": "Words from the task's title"],
            "task_id": ["type": "string", "description": "The task's id from find_tasks, when words aren't enough (two tasks with the same title)"],
            "status": ["type": "string", "enum": ["done", "in_progress", "todo"]],
            "explicit": explicitProperty,
        ], "required": ["status", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let query = input["task"]?.string ?? ""
        guard let status = input["status"]?.string, ["done", "in_progress", "todo"].contains(status) else { return "status must be done, in_progress or todo." }
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        var picked: PlanTask?
        if let wanted = input["task_id"]?.int.map(String.init) ?? input["task_id"]?.string, !wanted.isEmpty {
            picked = snapshot.tasks.first { $0.id == wanted }
            if picked == nil { return "No task has that id." }
        } else {
            let pool = status == "done" ? snapshot.tasks.filter(\.isOpen) : snapshot.tasks
            let (match, candidates) = bestMatch(pool, name: \.title, query: query)
            if match == nil {
                return candidates.isEmpty ? "No task matches \"\(query)\"."
                    : "Which one? \(candidates.joined(separator: ", ")). (find_tasks gives each one's id.)"
            }
            picked = match
        }
        guard let task = picked, let id = Int(task.id) else { return "No such task." }
        let label = status == "done" ? "done" : status == "in_progress" ? "in progress" : "to do"
        guard input["explicit"]?.bool == true else { return askFirst("mark \"\(task.title)\" \(label)") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        let before = try await writer.updateEntry(id: id) { _, metadata in ChroniclesShapes.setTaskStatus(&metadata, to: status) }
        // Undo puts back the status only, not the whole task as it was (it may have been edited since)
        let previousFields = before.metadata["_customFields"]?.object ?? [:]
        let statusKeys = ["isCompleted", "isInProgress", "isInReview", "isBacklog"]
        let writeResult = WriteResult(summary: "Marked \"\(task.title)\" \(label).",
                            undo: .restoreFields(id: id, fields: Dictionary(uniqueKeysWithValues: statusKeys.map { ($0, previousFields[$0]) })))
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public struct UpdateWellnessTool: LocalTool {
    let context: ChroniclesActionContext
    let userMessage: String
    /// Set when the person chose the values themselves on the wellness widget (not the AI): their
    /// own eating rating is taken as given, and the cycle can be set.
    let isTapOnScreen: Bool
    public init(_ context: ChroniclesActionContext, userMessage: String, isTapOnScreen: Bool = false) {
        self.context = context
        self.userMessage = userMessage
        self.isTapOnScreen = isTapOnScreen
    }
    public var changesData: Bool { true }
    public var name: String { "update_wellness" }
    public var description: String {
        "Updates their wellness check-in in Chronicles (the wellness card): mood, sleep, how rested they felt, water, stress, "
            + "and the \"Your day\" answers. Saved at once, with an Undo chip on screen for 2 minutes. It works the same whether "
            + "they ask for it or it comes up in conversation (how they slept, how the day went, a glass of water). Sets only "
            + "what they told you; everything else stays as it is. add_water adds to the day's count, so water already counted "
            + "in this conversation would be counted twice. The eating rating needs their own assessment and direct request to record it."
    }
    public var inputSchema: JSONValue {
        let scale: JSONValue = ["type": "integer", "minimum": 1, "maximum": 5]
        return ["type": "object", "properties": [
            "mood": ["type": "integer", "minimum": 1, "maximum": 5, "description": "1 very low, 2 low, 3 okay, 4 good, 5 great"],
            "sleep_hours": ["type": "number", "minimum": 0, "maximum": 14],
            "rested": ["type": "integer", "minimum": 1, "maximum": 5, "description": "How rested on waking: 1 not at all … 5 fully"],
            "water_glasses": ["type": "integer", "minimum": 0, "maximum": 20, "description": "Total glasses today"],
            "add_water": ["type": "integer", "minimum": -5, "maximum": 10, "description": "Glasses to add to today's count"],
            "stress": ["type": "integer", "minimum": 1, "maximum": 5, "description": "1 very low … 5 very high"],
            "work_day": scale, "social": scale,
            "procrastination": ["type": "integer", "minimum": 1, "maximum": 5, "description": "1 not at all … 5 all day"],
            "eating": ["type": "string", "enum": ["too_little", "just_right", "too_much"],
                       "description": "Only when they directly ask to record their own stated eating rating. Saying they ate is not a rating."],
            "woke_at_night": ["type": "boolean"], "dreamed": ["type": "boolean"],
            "day": ["type": "string", "description": "YYYY-MM-DD; default today"],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        func scale(_ field: String) -> Int? { input[field]?.int.map { max(1, min(5, $0)) } }
        var set: [String: JSONValue] = [:]
        var said: [String] = []
        if let mood = scale("mood") { set["moodScore"] = .number(Double(mood)); said.append("mood \(WellnessDay.moods[mood - 1])") }
        if let sleepHours = input["sleep_hours"]?.double { let roundedHours = (max(0, min(14, sleepHours)) * 2).rounded() / 2; set["sleepHours"] = .number(roundedHours); said.append("slept \(roundedHours.formatted())h") }
        if let rested = scale("rested") { set["sleepQuality"] = .number(Double(rested)); said.append("rested \(WellnessDay.rested[rested - 1])") }
        if let waterGlasses = input["water_glasses"]?.int { set["waterGlasses"] = .number(Double(max(0, min(20, waterGlasses)))); said.append("water \(waterGlasses)") }
        let add = input["add_water"]?.int ?? 0
        if add != 0 { said.append(add > 0 ? "\(add) more water" : "\(-add) less water") }
        if let stress = scale("stress") { set["stress"] = .number(Double(stress)); said.append("stress \(WellnessDay.stressWords[stress - 1])") }
        if let workDay = scale("work_day") { set["workDay"] = .number(Double(workDay)); said.append("work day \(WellnessDay.quality[workDay - 1])") }
        if let social = scale("social") { set["social"] = .number(Double(social)); said.append("social \(WellnessDay.quality[social - 1])") }
        if let procrastination = scale("procrastination") { set["procrastination"] = .number(Double(procrastination)); said.append("procrastinated \(WellnessDay.procrastinationWords[procrastination - 1])") }
        if let eating = input["eating"]?.string {
            guard ["too_little", "just_right", "too_much"].contains(eating),
                  isTapOnScreen || ChroniclesWriteRequest.allowsEatingRating(eating, in: userMessage) else {
                return "Not saved. They must state their own eating rating and ask to record it. Continue the conversation."
            }
            set["eating"] = .string(eating)
            said.append("ate \(eating.replacingOccurrences(of: "_", with: " "))")
        }
        if let wokeAtNight = input["woke_at_night"]?.bool { set["wokeAtNight"] = .bool(wokeAtNight); said.append(wokeAtNight ? "woke in the night" : "slept through") }
        if let dreamed = input["dreamed"]?.bool { set["dreamed"] = .bool(dreamed); said.append(dreamed ? "dreamed" : "no dreams") }
        // The cycle is set only from the widget: it isn't in the schema the AI sees
        if isTapOnScreen, let flow = input["flow"]?.string, ["", "light", "medium", "heavy"].contains(flow) {
            set["flowIntensity"] = .string(flow); set["periodToday"] = .bool(!flow.isEmpty); said.append("cycle")
        }
        guard !set.isEmpty || add != 0 else { return "Nothing to update on the wellness card." }
        let what = said.joined(separator: ", ")
        var day = context.today
        if let asked = input["day"]?.string {
            guard let realDay = validDay(asked) else { return "day must be a real date, YYYY-MM-DD." }
            day = realDay
        }
        let topic = await context.topicID(["Wellness"])
        if let topic, await context.isKeptFromAI(topic: topic) { return "They've kept Wellness from AI in Chronicles, so it can't be changed from here." }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        let undo = try await writer.saveWellness(entryID: await context.wellnessEntryID(day), day: day, set: set, addWater: add, topicID: topic)
        if case .deleteEntry(let id) = undo { await context.noteWellnessEntry(day, id) }
        let writeResult = WriteResult(summary: "Updated \(day == context.today ? "today's" : Day.short(day) + "'s") wellness card: \(what).", undo: undo)
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public struct MarkBillPaidTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "mark_bill_paid" }
    public var description: String { "Mark a bill paid in Chronicles for its next unpaid due date. You never see or say amounts." }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "bill": ["type": "string"],
            "explicit": explicitProperty,
        ], "required": ["bill", "explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let query = input["bill"]?.string ?? ""
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        // A bill marked private is found by its name like any other, but its name is never
        // said back: not among the candidates, in the question, or in what was done
        let secret = await context.privateBillIDs()
        let active = snapshot.bills.filter { !$0.paused }
        let (bill, candidates) = bestMatch(active, name: \.name, query: query)
        guard let bill else {
            if candidates.isEmpty { return "No bill matches \"\(query)\"." }
            let shown = Set(active.filter { !secret.contains($0.id) }.map(\.name))
            let named = candidates.filter(shown.contains)
            let unnamed = candidates.count - named.count
            let list = named + (unnamed == 0 ? [] : [unnamed == 1 ? "a bill they keep private" : "\(unnamed) bills they keep private"])
            return "Which one? \(list.joined(separator: ", "))."
        }
        let isSecret = secret.contains(bill.id)
        guard input["explicit"]?.bool == true else { return askFirst("mark \(isSecret ? "that bill" : bill.name) paid") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        let done = try await writer.markBillPaid(billID: bill.id, today: context.today, named: !isSecret)
        let writeResult = WriteResult(summary: done.summary, undo: done.undo)
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}

public enum ChroniclesActionTools {
    public static func all(_ context: ChroniclesActionContext, userMessage: String, earlierMessages: [String] = []) -> [LocalTool] {
        [LogMealTool(context, userMessage: userMessage, earlierMessages: earlierMessages), LogDoseTool(context), AddMedicationTool(context), UpdateMedicationTool(context), CheckHabitTool(context), SaveNoteTool(context), AddTaskTool(context), AddMediaTool(context, userMessage: userMessage), SetTaskStatusTool(context),
         EditTaskTool(context), TaskBlockersTool(context), DeleteTaskTool(context), EditPrioritiesTool(context), EditEventTool(context), TagEntryTool(context),
         MarkBillPaidTool(context), UpdateWellnessTool(context, userMessage: userMessage), ApplyPlanTool(context), UndoChangeTool(context),
         UpdateMediaTool(context, userMessage: userMessage), AddRecipeTool(context), UpdateRecipeTool(context), AddToShoppingListTool(context)]
            + EntryTools.all(context) + [WellnessHistoryTool(context)]
    }

}

/// Undoes one of Smith's own recent changes, the same as tapping its Undo pill.
public struct UndoChangeTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "undo_change" }
    public var description: String {
        "Undo a change you made in Chronicles in the last two minutes, or a plan you applied with apply_plan (the whole plan at once, while Smith has stayed unlocked). With no words, the most recent one; with words, the newest change they match."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "change": ["type": "string", "description": "Words from the change to undo, if it isn't the most recent one. Optional."],
            "explicit": explicitProperty,
        ], "required": ["explicit"], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let recent = await context.recentChanges()
        guard !recent.isEmpty else { return "Nothing you changed can still be undone here; older changes are made in Chronicles." }
        var change = recent[0]
        if let changeWords = input["change"]?.string, !changeWords.trimmingCharacters(in: .whitespaces).isEmpty {
            let (match, candidates) = bestMatch(recent, name: { $0.summary }, query: changeWords, firstOnExactTie: true)
            guard let match else {
                return candidates.isEmpty ? "No recent change matches \"\(changeWords)\". Recent changes: \(recent.map(\.summary).joined(separator: " | "))"
                                          : "Which one? \(candidates.joined(separator: " | "))"
            }
            change = match
        }
        guard input["explicit"]?.bool == true else { return askFirst("undo this: \(change.summary)") }
        return await context.undoChange(change.id)
    }
}

/// Adds a win to today's Wins list in Chronicles (starting it when there isn't one). Only with
/// their go-ahead: they asked, or said yes when the companion offered.
public struct AddWinTool: LocalTool {
    /// Adds the win (on a fresh list when the second value is true); returns what happened, in words for the model.
    let add: @Sendable (String, Bool) async -> String
    public init(add: @escaping @Sendable (String, Bool) async -> String) { self.add = add }
    public var changesData: Bool { true }
    public var name: String { "add_win" }
    public var description: String {
        "Adds a win (something they got done or are glad about) to their Wins list in Chronicles. new_list: true starts a fresh Wins list with it (the old one stays in Chronicles), only when they ask for a new list. Only when they asked or said yes."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "text": ["type": "string", "description": "The win, short, in their words."],
            "new_list": ["type": "boolean", "description": "Start a fresh Wins list with this win. Default false."],
            "explicit": explicitProperty,
        ], "required": ["text", "explicit"], "additionalProperties": false]
    }
    public static let maxLength = 200
    public func run(_ input: JSONValue) async throws -> String {
        let text = (input["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "No win given." }
        let newList = input["new_list"]?.bool == true
        guard input["explicit"]?.bool == true else {
            return askFirst(newList ? "start a new wins list with \"\(text)\"" : "add \"\(text)\" to today's wins")
        }
        return await add(String(text.prefix(Self.maxLength)), newList)
    }
}

