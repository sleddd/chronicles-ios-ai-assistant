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
    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = timeZone; return c }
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
        let command = #"^(?:smith )?(?:(?:can|could|would|will) you |i d like you to |i want you to )?(?:please )?(?:log|record|add|save|update|mark|set|move|rate|put) "#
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
        let n = name(item).lowercased()
        if n == query.lowercased() { return (item, 1000) }
        return (item, words.filter { n.contains($0) }.count)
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
    let ctx: ChroniclesActionContext
    let userMessage: String
    public init(_ ctx: ChroniclesActionContext, userMessage: String) {
        self.ctx = ctx
        self.userMessage = userMessage
    }
    public var changesData: Bool { true }
    public var name: String { "log_meal" }
    public var description: String {
        "Logs something they ate or drank in Chronicles (Meals), saved at once, with an Undo chip on screen for 2 minutes. "
            + "Use a sentence from their latest message that confirms they ate or drank it or directly asks you to log it. "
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
        ], "required": ["description", "source"], "additionalProperties": false]
    }
    static let mealTypes = ["breakfast", "lunch", "dinner", "snack", "supplement"]
    static let maxIngredients = 2000

    public func run(_ input: JSONValue) async throws -> String {
        let item = input["description"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !item.isEmpty else { return "No meal given." }
        var day = ctx.today
        if let asked = input["day"]?.string {
            guard let d = validDay(asked) else { return "day must be a real date, YYYY-MM-DD." }
            guard d <= ctx.today else { return "That day hasn't come yet; only meals they've had are logged." }
            day = d
        }
        let itemWords = ChroniclesWriteRequest.words(item)
        let source = input["source"]?.string ?? ""
        guard Self.confirmsMeal(itemWords, source: source, in: userMessage) else {
            return "Not logged. No specific food or drink was confirmed. Continue the conversation without asking for a log."
        }
        guard let topic = await ctx.topicID(["Meals"]) else { return "There's no Meals topic in their Chronicles yet." }
        if await ctx.isKeptFromAI(topic: topic) { return "They keep Meals from AI, so you can't log it. They can add it in Chronicles." }
        let now = ctx.now()
        let mealType = input["meal_type"]?.string.flatMap { Self.mealTypes.contains($0) ? $0 : nil }
            ?? ChroniclesShapes.mealForNow(now, calendar: ctx.calendar)
        let reportedTime = normalTime(input["time"]?.string)
        let time = reportedTime ?? ChroniclesShapes.hhmm(now, calendar: ctx.calendar)
        let ingredients = input["ingredients"]?.string.map { String($0.prefix(Self.maxIngredients)) }
        let mealDay = day
        let receipt = try await ctx.mealLogs.save(item: itemWords, source: ChroniclesWriteRequest.words(source),
                                                  day: mealDay, mealType: mealType, loggedTime: time,
                                                  reportedTime: reportedTime) {
            let nutrients = await ctx.estimateNutrients(item, mealType, ingredients)
            try Task.checkCancellation()
            guard let writer = await ctx.writer() else { throw ChroniclesError.locked }
            let shape = ChroniclesShapes.meal(name: item, mealType: mealType, date: mealDay, time: time, ingredients: ingredients,
                                              topicID: topic, nutrients: nutrients)
            let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: now)
            let kcal = nutrients?["calories"].map { ", about \(Int($0)) calories" } ?? ""
            let when = mealDay == ctx.today ? "" : " on \(Day.short(mealDay))"
            return WriteResult(summary: "Logged \(item) for \(mealType)\(when)\(kcal).", undo: .deleteEntry(id: id))
        }
        guard let receipt else {
            return "No second entry added. This meal is already saved or is being saved. If this is a separate serving, ask when it was."
        }
        await ctx.didWrite(receipt)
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

        let request = #"^(?:smith )?(?:(?:can|could|would) you )?(?:please )?(?:log|record|add) "#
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
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        guard let snap = await ctx.snapshot() else { return "No Chronicles data yet." }
        let (med, candidates) = bestMatch(snap.medications.filter(\.isActive), name: \.name, query: query)
        guard let med else {
            return candidates.isEmpty ? "No active medication matches \"\(query)\"." : "Which one? \(candidates.joined(separator: ", "))."
        }
        guard input["explicit"]?.bool == true else { return askFirst("mark \(med.name) \(status)") }
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        guard let medID = Int(med.id) else { return "That medication can't be updated." }
        let today = ctx.today
        if med.frequency == "as_needed" || med.scheduleTimes.isEmpty {
            guard status == "taken" else { return "As-needed medications are only logged when taken." }
            let undo = try await writer.logAsNeededDose(medicationID: medID, date: today, now: ctx.now())
            let meal = await addToMeals(writer, medID: medID, time: ChroniclesShapes.hhmm(ctx.now(), calendar: ctx.calendar))
            let r = WriteResult(summary: "Logged a dose of \(med.name).", undo: meal.map { .all([undo, $0]) } ?? undo)
            await ctx.didWrite(r)
            return r.summary
        }
        let times = med.scheduleTimes.map { String($0.prefix(5)) }
        // Which times are ticked, as Chronicles has them now: what Smith holds can be a
        // moment old, and two doses logged in one answer must tick two different times
        var done = Set(snap.doseLogs.filter { $0.medicationID == med.id && $0.date == today && $0.status != "pending" }.map(\.scheduledTime))
        if let fresh = try? await writer.tickedDoseTimes(medicationID: medID, date: today) { done = fresh }
        let time = normalTime(input["time"]?.string).flatMap { t in times.contains(t) ? t : nil }
            ?? times.first { !done.contains($0) }
        guard let time else { return "\(med.name) is already ticked for today." }
        var undos = [try await writer.logDose(medicationID: medID, scheduledTime: time, date: today, status: status, takenAt: nil)]
        if status == "taken" {
            if let meal = await addToMeals(writer, medID: medID, time: time) { undos.append(meal) }
        } else if let row = await ctx.doseLinkEntryID(MedNutrients.linkKey(medicationID: medID, date: today, time: time)) {
            // Skipped after all: the Meals row the earlier tick added goes too, so the
            // day's nutrients don't count a dose that wasn't taken
            if let kept = try? await writer.deleteEntry(id: row) { undos.append(.restoreDeleted(changeID: kept)) }
        }
        let r = WriteResult(summary: "Marked \(med.name) (\(time)) \(status).", undo: undos.count == 1 ? undos[0] : .all(undos))
        await ctx.didWrite(r)
        return r.summary
    }
}

extension LogDoseTool {
    /// The Today page's tick: one scheduled dose, by the medication's id and the dose's
    /// time, marked taken (with its Meals row, as the tool adds one). Throws when it can't.
    public func markTaken(medicationID: String, time: String) async throws {
        guard let snap = await ctx.snapshot(),
              let med = snap.medications.first(where: { $0.id == medicationID && $0.isActive }) else {
            throw ChroniclesError.notFound("That medication isn’t in Chronicles any more.")
        }
        guard let writer = await ctx.writer() else { throw ChroniclesError.locked }
        let t = String(time.prefix(5))
        guard let medID = Int(med.id), med.scheduleTimes.map({ String($0.prefix(5)) }).contains(t) else {
            throw ChroniclesError.notFound("That dose isn’t on \(med.name)’s schedule any more.")
        }
        let undo = try await writer.logDose(medicationID: medID, scheduledTime: t, date: ctx.today, status: "taken", takenAt: nil)
        let meal = await addToMeals(writer, medID: medID, time: t)
        await ctx.didWrite(WriteResult(summary: "Marked \(med.name) (\(t)) taken.", undo: meal.map { .all([undo, $0]) } ?? undo))
    }

    /// Chronicles' dashboard adds a "medication" Meals row for a dose with vitamins
    /// or minerals in it; Smith does the same. Returns its undo, or nil when nothing was added.
    func addToMeals(_ writer: ChroniclesWriter, medID: Int, time: String) async -> UndoAction? {
        let today = ctx.today
        let link = MedNutrients.linkKey(medicationID: medID, date: today, time: time)
        guard !(await ctx.hasDoseLink(link)), let med = await ctx.medication(medID) else { return nil }
        let values = MedNutrients.forDose(medicationFields: med.fields, name: med.name)
        guard MedNutrients.hasAny(values), let topic = await ctx.topicID(["Meals"]), !(await ctx.isKeptFromAI(topic: topic)) else { return nil }
        let row = MedNutrients.mealRow(name: med.name, dosage: med.fields["dosage"]?.string ?? "", values: values, date: today,
                                       time: ChroniclesShapes.hhmm(ctx.now(), calendar: ctx.calendar), topicID: topic, link: link, createdAt: nil)
        guard let id = try? await writer.createEntry(content: row.content, metadata: row.metadata, now: ctx.now()) else { return nil }
        return .deleteEntry(id: id)
    }
}

public struct CheckHabitTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        guard let snap = await ctx.snapshot() else { return "No Chronicles data yet." }
        let (habit, candidates) = bestMatch(snap.habits.filter(\.isActive), name: \.name, query: query)
        guard let habit else {
            return candidates.isEmpty ? "No active habit matches \"\(query)\"." : "Which one? \(candidates.joined(separator: ", "))."
        }
        // The habit log is kept from AI: Smith can't read it, so it must not save over it
        if await ctx.hiddenFeatures().contains("habits") {
            return "They keep habits from AI in Chronicles, so you can't check one off. They can do it in Chronicles."
        }
        var day = ctx.today
        if let asked = input["day"]?.string {
            guard let d = validDay(asked) else { return "day must be a real date, YYYY-MM-DD." }
            day = d
        }
        guard input["explicit"]?.bool == true else { return askFirst("check off \(habit.name)") }
        guard let writer = await ctx.writer(), let id = Int(habit.id) else { return "Smith is locked; unlock first." }
        // Check-ins seen before: a log that doesn't come back now is not a reason to start a new one
        let undo = try await writer.checkHabit(habitID: id, day: day, logExpected: snap.habits.contains { !$0.log.isEmpty })
        let r = WriteResult(summary: "Checked off \(habit.name)\(day == ctx.today ? "" : " for \(Day.short(day))").", undo: undo)
        await ctx.didWrite(r)
        return r.summary
    }
}

public struct SaveNoteTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await ctx.topicID([topicName]) else { return "There's no \(topicName) topic in Chronicles yet." }
        if ExportParser.kind(of: topicName) != nil { return "\(topicName) has its own fields; use the matching tool instead." }
        if await ctx.isKeptFromAI(topic: topic) {
            return "They keep \(topicName) from AI, so you can't save there. They can add it in Chronicles."
        }
        let id = try await writer.createEntry(content: ChroniclesShapes.html(text), metadata: ["_taxonomyId": .number(Double(topic))], now: ctx.now())
        let r = WriteResult(summary: "Saved to \(topicName).", undo: .deleteEntry(id: id))
        await ctx.didWrite(r)
        return r.summary + " (Undo is available for 2 minutes.)"
    }
}

/// Saves this conversation word for word. The app supplies the transcript itself, so it
/// is never retold, summarized or tidied by the model.
public struct SaveConversationTool: LocalTool {
    let ctx: ChroniclesActionContext
    /// (who said it, exactly what was said), in order.
    let transcript: @Sendable () async -> [(speaker: String, text: String)]
    public init(_ ctx: ChroniclesActionContext, transcript: @escaping @Sendable () async -> [(speaker: String, text: String)]) {
        self.ctx = ctx; self.transcript = transcript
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
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await ctx.topicID([topicName]) else { return "There's no \(topicName) topic in Chronicles yet." }
        if ExportParser.kind(of: topicName) != nil { return "\(topicName) has its own fields; choose another topic." }
        if await ctx.isKeptFromAI(topic: topic) {
            return "They keep \(topicName) from AI, so you can't save there. They can add it in Chronicles."
        }
        let text = Self.format(lines)
        let id = try await writer.createEntry(content: ChroniclesShapes.html(text), metadata: ["_taxonomyId": .number(Double(topic))], now: ctx.now())
        let r = WriteResult(summary: "Saved the whole conversation, word for word, to \(topicName).", undo: .deleteEntry(id: id))
        await ctx.didWrite(r)
        return r.summary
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
    let ctx: ChroniclesActionContext
    /// What they sent, in order (their messages only).
    let messages: @Sendable () async -> [String]
    public init(_ ctx: ChroniclesActionContext, messages: @escaping @Sendable () async -> [String]) {
        self.ctx = ctx; self.messages = messages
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
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await ctx.topicID([topicName]) else { return "There's no \(topicName) topic in Chronicles yet." }
        if ExportParser.kind(of: topicName) != nil { return "\(topicName) has its own fields; choose another topic." }
        if await ctx.isKeptFromAI(topic: topic) {
            return "They keep \(topicName) from AI, so you can't save there. They can add it in Chronicles."
        }
        let title = input["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200).description ?? ""
        let parts = Self.parts(text, size: Self.partSize)
        for (i, part) in parts.enumerated() {
            let head = parts.count > 1 ? "\(title.isEmpty ? "Saved message" : title) (part \(i + 1) of \(parts.count))" : title
            let body = head.isEmpty ? part : "\(head)\n\(part)"
            let id = try await writer.createEntry(content: ChroniclesShapes.html(body), metadata: ["_taxonomyId": .number(Double(topic))], now: ctx.now())
            await ctx.didWrite(WriteResult(summary: "Saved part \(i + 1) to \(topicName).", undo: .deleteEntry(id: id)))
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
        let norm: (String) -> String = { $0.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        if let words = startsWith.map(norm), !words.isEmpty {
            return list.last { norm($0).hasPrefix(words) } ?? list.last { norm($0).contains(words) }
        }
        if let long = list.last(where: { $0.count >= longMessage }) { return long }
        return list.count > 1 ? list[list.count - 2] : list[0]
    }

    /// The text in pieces of at most `size` characters, broken at a line where one falls near the end.
    public static func parts(_ text: String, size: Int) -> [String] {
        guard text.count > size, size > 0 else { return [text] }
        var out: [String] = []
        var rest = Substring(text)
        while rest.count > size {
            let limit = rest.index(rest.startIndex, offsetBy: size)
            let window = rest[rest.startIndex..<limit]
            // A line break in the last fifth of the piece, so a paragraph isn't split; else cut at the size
            let floor = rest.index(rest.startIndex, offsetBy: size * 4 / 5)
            let cut = window.lastIndex(of: "\n").flatMap { $0 >= floor ? $0 : nil } ?? limit
            out.append(String(rest[rest.startIndex..<cut]))
            rest = rest[cut...].drop(while: { $0 == "\n" })
        }
        if !rest.isEmpty { out.append(String(rest)) }
        return out
    }
}

public struct AddTaskTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        if let v = input["date"]?.string { guard let d = validDay(v) else { return "date must be a real date, YYYY-MM-DD." }; date = d }
        if let v = input["deadline"]?.string { guard let d = validDay(v) else { return "deadline must be a real date, YYYY-MM-DD." }; deadline = d }
        if let v = input["time"]?.string { guard let t = normalTime(v) else { return "time must be HH:MM (24-hour)." }; time = t }
        let priority = input["priority"]?.string.flatMap { taskPriorities.contains($0) ? $0 : nil }
        // A time with no day: the deadline's day, or today (Chronicles' editor does the same)
        if time != nil, date == nil { date = deadline ?? ctx.today }
        guard input["explicit"]?.bool == true else { return askFirst("add \"\(title)\" as a task") }
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await ctx.topicID(["Task", "Tasks"]) else { return "There's no Task topic in Chronicles yet." }
        if await ctx.isKeptFromAI(topic: topic) { return "They keep tasks from AI, so you can't add one. They can add it in Chronicles." }
        var goalID: Int?
        if let g = input["goal"]?.string, let snap = await ctx.snapshot() {
            goalID = bestMatch(snap.goals, name: \.title, query: g).match.flatMap { Int($0.id) }
        }
        let shape = ChroniclesShapes.task(title: title, date: date, time: time, deadline: deadline, priority: priority,
                                          goalID: goalID, topicID: topic)
        let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: ctx.now())
        let r = WriteResult(summary: "Added the task \"\(title)\".", undo: .deleteEntry(id: id))
        await ctx.didWrite(r)
        return r.summary
    }
}

/// Adds a book, movie, TV show or music to their Media journal.
public struct AddMediaTool: LocalTool {
    let ctx: ChroniclesActionContext
    let userMessage: String
    public init(_ ctx: ChroniclesActionContext, userMessage: String) {
        self.ctx = ctx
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
        func text(_ k: String) -> String { input[k]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let label = ["book": "book", "movie": "movie", "tv": "TV show", "music": "music"][type] ?? type
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        guard let topic = await ctx.topicID(["Media", "Media journal", "Media library"]) else {
            return "There's no Media topic in Chronicles yet. They can open Media in Chronicles once to make it."
        }
        if await ctx.isKeptFromAI(topic: topic) { return "They keep their Media journal from AI, so you can't add to it. They can add it in Chronicles." }
        // Already there (the same title and kind): not added twice
        if let have = await ctx.snapshot()?.media?.first(where: { $0.type == type && EntryTags.same($0.title, title) }) {
            return "\"\(have.title)\" is already in their Media journal\(have.shelf.isEmpty ? "" : " (\(have.shelfLabel))"). Nothing was added; update_media changes it."
        }
        let shape = ChroniclesShapes.media(title: title, type: type, creator: text("creator"), album: text("album"), season: text("season"),
                                           year: year.trimmingCharacters(in: .whitespaces), genre: text("genre"), rating: rating,
                                           shelf: shelf, progress: progress, notes: text("notes"), topicID: topic)
        let id = try await writer.createEntry(content: shape.content, metadata: shape.metadata, now: ctx.now())
        let r = WriteResult(summary: "Added the \(label) \"\(title)\" to the Media journal.", undo: .deleteEntry(id: id))
        await ctx.didWrite(r)
        return r.summary
    }
}

public struct SetTaskStatusTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        guard let snap = await ctx.snapshot() else { return "No Chronicles data yet." }
        var picked: PlanTask?
        if let wanted = input["task_id"]?.int.map(String.init) ?? input["task_id"]?.string, !wanted.isEmpty {
            picked = snap.tasks.first { $0.id == wanted }
            if picked == nil { return "No task has that id." }
        } else {
            let pool = status == "done" ? snap.tasks.filter(\.isOpen) : snap.tasks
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
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        let before = try await writer.updateEntry(id: id) { _, meta in ChroniclesShapes.setTaskStatus(&meta, to: status) }
        // Undo puts back the status only, not the whole task as it was (it may have been edited since)
        let was = before.metadata["_customFields"]?.object ?? [:]
        let statusKeys = ["isCompleted", "isInProgress", "isInReview", "isBacklog"]
        let r = WriteResult(summary: "Marked \"\(task.title)\" \(label).",
                            undo: .restoreFields(id: id, fields: Dictionary(uniqueKeysWithValues: statusKeys.map { ($0, was[$0]) })))
        await ctx.didWrite(r)
        return r.summary
    }
}

public struct UpdateWellnessTool: LocalTool {
    let ctx: ChroniclesActionContext
    let userMessage: String
    public init(_ ctx: ChroniclesActionContext, userMessage: String) {
        self.ctx = ctx
        self.userMessage = userMessage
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
        func scale(_ k: String) -> Int? { input[k]?.int.map { max(1, min(5, $0)) } }
        var set: [String: JSONValue] = [:]
        var said: [String] = []
        if let v = scale("mood") { set["moodScore"] = .number(Double(v)); said.append("mood \(WellnessDay.moods[v - 1])") }
        if let v = input["sleep_hours"]?.double { let h = (max(0, min(14, v)) * 2).rounded() / 2; set["sleepHours"] = .number(h); said.append("slept \(h.formatted())h") }
        if let v = scale("rested") { set["sleepQuality"] = .number(Double(v)); said.append("rested \(WellnessDay.rested[v - 1])") }
        if let v = input["water_glasses"]?.int { set["waterGlasses"] = .number(Double(max(0, min(20, v)))); said.append("water \(v)") }
        let add = input["add_water"]?.int ?? 0
        if add != 0 { said.append(add > 0 ? "\(add) more water" : "\(-add) less water") }
        if let v = scale("stress") { set["stress"] = .number(Double(v)); said.append("stress \(WellnessDay.stressWords[v - 1])") }
        if let v = scale("work_day") { set["workDay"] = .number(Double(v)); said.append("work day \(WellnessDay.quality[v - 1])") }
        if let v = scale("social") { set["social"] = .number(Double(v)); said.append("social \(WellnessDay.quality[v - 1])") }
        if let v = scale("procrastination") { set["procrastination"] = .number(Double(v)); said.append("procrastinated \(WellnessDay.procrastinationWords[v - 1])") }
        if let v = input["eating"]?.string {
            guard ["too_little", "just_right", "too_much"].contains(v),
                  ChroniclesWriteRequest.allowsEatingRating(v, in: userMessage) else {
                return "Not saved. They must state their own eating rating and ask to record it. Continue the conversation."
            }
            set["eating"] = .string(v)
            said.append("ate \(v.replacingOccurrences(of: "_", with: " "))")
        }
        if let v = input["woke_at_night"]?.bool { set["wokeAtNight"] = .bool(v); said.append(v ? "woke in the night" : "slept through") }
        if let v = input["dreamed"]?.bool { set["dreamed"] = .bool(v); said.append(v ? "dreamed" : "no dreams") }
        guard !set.isEmpty || add != 0 else { return "Nothing to update on the wellness card." }
        let what = said.joined(separator: ", ")
        var day = ctx.today
        if let asked = input["day"]?.string {
            guard let d = validDay(asked) else { return "day must be a real date, YYYY-MM-DD." }
            day = d
        }
        let topic = await ctx.topicID(["Wellness"])
        if let topic, await ctx.isKeptFromAI(topic: topic) { return "They've kept Wellness from AI in Chronicles, so it can't be changed from here." }
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        let undo = try await writer.saveWellness(entryID: await ctx.wellnessEntryID(day), day: day, set: set, addWater: add, topicID: topic)
        if case .deleteEntry(let id) = undo { await ctx.noteWellnessEntry(day, id) }
        let r = WriteResult(summary: "Updated \(day == ctx.today ? "today's" : Day.short(day) + "'s") wellness card: \(what).", undo: undo)
        await ctx.didWrite(r)
        return r.summary
    }
}

public struct MarkBillPaidTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        guard let snap = await ctx.snapshot() else { return "No Chronicles data yet." }
        // A bill marked private is found by its name like any other, but its name is never
        // said back: not among the candidates, in the question, or in what was done
        let secret = await ctx.privateBillIDs()
        let active = snap.bills.filter { !$0.paused }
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
        guard let writer = await ctx.writer() else { return "Smith is locked; unlock first." }
        let done = try await writer.markBillPaid(billID: bill.id, today: ctx.today, named: !isSecret)
        let r = WriteResult(summary: done.summary, undo: done.undo)
        await ctx.didWrite(r)
        return r.summary
    }
}

public enum ChroniclesActionTools {
    public static func all(_ ctx: ChroniclesActionContext, userMessage: String) -> [LocalTool] {
        [LogMealTool(ctx, userMessage: userMessage), LogDoseTool(ctx), CheckHabitTool(ctx), SaveNoteTool(ctx), AddTaskTool(ctx), AddMediaTool(ctx, userMessage: userMessage), SetTaskStatusTool(ctx),
         EditTaskTool(ctx), TaskBlockersTool(ctx), DeleteTaskTool(ctx), EditPrioritiesTool(ctx), EditEventTool(ctx), TagEntryTool(ctx),
         MarkBillPaidTool(ctx), UpdateWellnessTool(ctx, userMessage: userMessage), ApplyPlanTool(ctx), UndoChangeTool(ctx),
         UpdateMediaTool(ctx, userMessage: userMessage), AddRecipeTool(ctx), UpdateRecipeTool(ctx), AddToShoppingListTool(ctx)]
            + EntryTools.all(ctx) + [WellnessHistoryTool(ctx)]
    }

}

/// Undoes one of Smith's own recent changes, the same as tapping its Undo pill.
public struct UndoChangeTool: LocalTool {
    let ctx: ChroniclesActionContext
    public init(_ ctx: ChroniclesActionContext) { self.ctx = ctx }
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
        let recent = await ctx.recentChanges()
        guard !recent.isEmpty else { return "Nothing you changed can still be undone here; older changes are made in Chronicles." }
        var change = recent[0]
        if let q = input["change"]?.string, !q.trimmingCharacters(in: .whitespaces).isEmpty {
            let (match, candidates) = bestMatch(recent, name: { $0.summary }, query: q, firstOnExactTie: true)
            guard let match else {
                return candidates.isEmpty ? "No recent change matches \"\(q)\". Recent changes: \(recent.map(\.summary).joined(separator: " | "))"
                                          : "Which one? \(candidates.joined(separator: " | "))"
            }
            change = match
        }
        guard input["explicit"]?.bool == true else { return askFirst("undo this: \(change.summary)") }
        return await ctx.undoChange(change.id)
    }
}
