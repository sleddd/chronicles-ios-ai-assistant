import Foundation

/// Reads a Chronicles "Export All" file (Settings → Data → Export All).
///
/// What it keeps is in `ChroniclesSnapshot`. Journal entries come out only as
/// `TransientJournalEntry` values for the on-device summarizer and must not be
/// stored. Finance is read for bill schedules only; amounts are used once to
/// work out which due dates are paid, then dropped.
public enum ExportParser {
    public enum ParseError: LocalizedError, Equatable {
        case notJSON
        case notChroniclesExport
        case missingDate

        public var errorDescription: String? {
            switch self {
            case .notJSON: return "That file isn't a JSON file."
            case .notChroniclesExport: return "That doesn't look like a Chronicles Export All file."
            case .missingDate: return "The export has no export date."
            }
        }
    }

    public struct Result: Sendable {
        public var snapshot: ChroniclesSnapshot
        /// In memory only. Summarize, then let go.
        public var journal: [TransientJournalEntry]
    }

    public static func parse(_ data: Data, now: Date = Date()) throws -> Result {
        guard let root = try? JSONValue.parse(data) else { throw ParseError.notJSON }
        return try parse(root, now: now)
    }

    /// The same, from a document already in memory (the live connection builds one
    /// in the export's shape, so the same privacy filters apply to it).
    public static func parse(_ root: JSONValue, now: Date = Date()) throws -> Result {
        guard root["app"]?.string == "chronicles", root["kind"]?.string == "full-export" else {
            throw ParseError.notChroniclesExport
        }
        guard let exportedAt = root["exportedAt"]?.string.flatMap(parseISO) else { throw ParseError.missingDate }

        var snapshot = ChroniclesSnapshot(exportedAt: exportedAt)
        var settings = root["settings"] ?? [:]
        // What the account keeps from AI in Chronicles (Settings → In-App AI) is
        // left out of an export import exactly as it is from the live connection
        let keptFromAI = ChroniclesLiveSync.keptFromAI(settings.object ?? [:])
        if keptFromAI.features.contains("habits"), case .object(var settingsFields) = settings { settingsFields["habitLog"] = nil; settings = .object(settingsFields) }
        if keptFromAI.features.contains("vision"), case .object(var settingsFields) = settings { settingsFields["goalCategories"] = nil; settings = .object(settingsFields) }
        snapshot.displayName = nonEmpty(settings["displayName"])
        let taskTypes = (settings["taskTypes"]?.array ?? []).compactMap(\.string).map { String($0.prefix(40)) }.filter { !$0.isEmpty }
        snapshot.customTaskTypes = taskTypes.isEmpty ? nil : Array(taskTypes.prefix(50))
        snapshot.timeZone = settings["timezone"]?.string

        // Topics: id → name; an entry's kind comes from its topic's name.
        for topic in root["topics"]?.array ?? [] {
            if let id = idString(topic["id"]), let name = topic["name"]?.string { snapshot.topics[id] = String(name.prefix(maxName)) }
            // Its icon: a short name of Chronicles' own (letters, digits and dashes) or nothing
            if let id = idString(topic["id"]), let icon = topic["icon"]?.string, icon.count <= 40,
               icon.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) {
                snapshot.topicIcons = (snapshot.topicIcons ?? [:]).merging([id: icon]) { _, new in new }
            }
        }

        // Each topic's own fields: only for topics that came through (none kept from AI)
        let fieldsByTopic = TopicFields.parse(settings["topicCustomFields"]).filter { topicID, _ in
            snapshot.topics[topicID] != nil && !(Int(topicID).map(keptFromAI.topics.contains) ?? true)
        }
        snapshot.topicFields = fieldsByTopic.isEmpty ? nil : fieldsByTopic

        let habitLog = settings["habitLog"]?.object ?? [:]
        var journal: [TransientJournalEntry] = []
        var newestPriorities: (created: String, list: PriorityList)?
        var newestWins: (created: String, list: WinsList)?
        var openShopping: [(created: String, list: ShoppingList)] = []
        var menuDays: [String: [PlannedMeal]] = [:]
        var trainingCategories: [String] = []

        for entry in root["entries"]?.array ?? [] {
            guard let id = idString(entry["id"]) else { continue }
            let metadata = entry["metadata"] ?? [:]
            // Hidden from AI (the entry's own switch or a topic on the list): never taken
            if metadata["_aiHidden"]?.bool == true { continue }
            if let entryTopic = topicNumber(metadata), keptFromAI.topics.contains(entryTopic) { continue }
            let customFields = metadata["_customFields"] ?? [:]
            let topicID = idString(metadata["_taxonomyId"])
            let topicName = topicID.flatMap { snapshot.topics[$0] }
            let created = entry["createdAt"]?.string ?? metadata["_createdAt"]?.string ?? ""
            let createdDay = created.count >= 10 ? String(created.prefix(10)) : nil
            let content = entry["content"]?.string ?? ""
            let widget = metadata["_widgetType"]?.string

            // Saved chats aren't used at all. Wellness check-ins: the last week's
            // numbers and choices (the wellness card), never their notes.
            if widget == "saved-chat" { continue }
            if widget == "wellness-checkin" {
                if let wellnessDay = WellnessDay(entryID: id, fields: customFields), wellnessDay.date >= Day.addDays(Day.key(for: now), -7) { snapshot.wellness.append(wellnessDay) }
                continue
            }

            switch kind(of: topicName) {
            case "task":
                let status: PlanTask.Status = customFields["isCompleted"]?.bool == true ? .done
                    : (customFields["isInProgress"]?.bool == true || customFields["isInReview"]?.bool == true) ? .inProgress
                    : customFields["isBacklog"]?.bool == true ? .backlog : .todo
                snapshot.tasks.append(PlanTask(
                    id: id, title: name(customFields["taskDescription"], content), status: status,
                    scheduledDate: day(customFields["scheduledDate"]), scheduledTime: nonEmpty(customFields["scheduledTime"]),
                    scheduledPart: nonEmpty(customFields["scheduledPart"]), deadline: day(customFields["deadline"]),
                    deadlineTime: nonEmpty(customFields["deadlineTime"]), priority: customFields["priority"]?.string ?? "none",
                    goalID: idString(customFields["parentGoalId"]), milestoneID: idString(customFields["parentMilestoneId"]),
                    openChecklistItems: customFields["taskFormat"]?.string == "list"
                        ? (customFields["checklist"]?.array ?? []).filter { $0["done"]?.bool != true }.count : 0,
                    createdDay: createdDay, taskType: nonEmpty(customFields["taskType"]),
                    blockerList: { let blockers = TaskBlocker.list(from: customFields["blockers"]); return blockers.isEmpty ? nil : blockers }()))
            case "goal":
                var status = customFields["goalStatus"]?.string ?? "new"
                if status == "active" || status == "archived" { status = "new" }
                snapshot.goals.append(Goal(id: id, title: name(customFields["goalObjective"], content), status: status,
                                       longTerm: customFields["goalType"]?.string == "long_term",
                                       category: nonEmpty(customFields["goalCategory"]), startOn: day(customFields["startOn"]),
                                       targetDate: day(customFields["targetDate"])))
            case "milestone":
                let status = customFields["isCompleted"]?.bool == true ? "completed" : (customFields["milestoneStatus"]?.string ?? "not_started")
                snapshot.milestones.append(Milestone(id: id, title: name(customFields["milestoneObjective"], content), status: status,
                                                 goalID: idString(customFields["parentGoalId"]), startOn: day(customFields["startOn"]),
                                                 targetDate: day(customFields["targetDate"])))
            case "event", "meeting":
                let meeting = kind(of: topicName) == "meeting"
                guard let start = day(customFields["startDate"]) ?? createdDay else { continue }
                snapshot.calendar.append(CalendarItem(
                    id: id, isMeeting: meeting,
                    title: name(meeting ? customFields["meetingName"] : (customFields["eventName"] ?? customFields["calendarTitle"]), content),
                    startDate: start, startTime: nonEmpty(customFields["startTime"]), endDate: day(customFields["endDate"]),
                    endTime: nonEmpty(customFields["endTime"]), allDay: customFields["allDay"]?.bool ?? false,
                    location: nonEmpty(customFields["location"]), attendees: meeting ? nonEmpty(customFields["attendees"]) : nil,
                    repeatRule: RepeatRule(fields: customFields)))
            case "habit":
                var log: [String: String] = [:]
                for (month, monthValue) in habitLog[id]?.object ?? [:] { if let monthMarks = monthValue.string { log[month] = monthMarks } }
                snapshot.habits.append(Habit(
                    id: id, name: name(customFields["habitName"], content), targetCount: max(1, customFields["targetCount"]?.int ?? 1),
                    targetPeriod: customFields["targetPeriod"]?.string ?? "day",
                    days: (customFields["days"]?.array ?? []).compactMap(\.int), isActive: customFields["isActive"]?.bool != false,
                    goalID: idString(customFields["parentGoalId"]), log: log))
            case "routine":
                guard customFields["isActive"]?.bool != false else { continue }
                let items = (customFields["items"]?.array ?? []).filter { !(($0["name"]?.string ?? "").trimmingCharacters(in: .whitespaces).isEmpty) }
                let typedMinutes = Double((customFields["duration"]?.string ?? customFields["duration"]?.double.map { String($0) } ?? "").trimmingCharacters(in: .whitespaces)) ?? 0
                let summedMinutes = items.reduce(0.0) { total, item in total + amountMinutes(item["amount"]?.string ?? "") }
                let times = (customFields["scheduleTimes"]?.array ?? []).compactMap(\.string).filter { !$0.isEmpty }
                let routine = Routine(id: id, name: nonEmpty(customFields["routineName"]) ?? String(plainText(fromHTML: content).prefix(120)).ifEmpty("Exercise"),
                                      exerciseType: nonEmpty(customFields["exerciseType"]) ?? "yoga",
                                      minutes: Int((typedMinutes > 0 ? typedMinutes : summedMinutes).rounded()),
                                      itemIDs: items.compactMap { $0["id"]?.string },
                                      days: (customFields["days"]?.array ?? []).compactMap(\.int),
                                      times: customFields["scheduleTimes"]?.array == nil ? ["07:00"] : times,
                                      trainingCategory: nonEmpty(customFields["trainingCategory"]) ?? "")
                snapshot.routines = (snapshot.routines ?? []) + [routine]
            case "exercise":
                // Only which routine slot a session was logged for (never its notes)
                if let link = metadata["_routineLink"]?.string, link.split(separator: "|").count == 3,
                   let day = link.split(separator: "|").dropFirst().first.map(String.init), day >= Day.addDays(Day.key(for: now), -7) {
                    var sessionsByLink = snapshot.routineSessions ?? [:]
                    sessionsByLink[link] = id
                    snapshot.routineSessions = sessionsByLink
                }
            case "media":
                let rating = customFields["rating"]?.double ?? Double(customFields["rating"]?.string ?? "") ?? 0
                let progress = customFields["progress"]?.int ?? Int(customFields["progress"]?.string ?? "") ?? 0
                let item = MediaItem(id: id, title: name(customFields["mediaTitle"], content), type: nonEmpty(customFields["mediaType"]) ?? "book",
                                     creator: nonEmpty(customFields["creator"]) ?? "", album: nonEmpty(customFields["album"]) ?? "",
                                     season: nonEmpty(customFields["season"]) ?? "", year: nonEmpty(customFields["year"]) ?? customFields["year"]?.int.map(String.init) ?? "",
                                     genre: nonEmpty(customFields["genre"]) ?? "", rating: max(0, min(5, rating)), shelf: customFields["shelf"]?.string ?? "",
                                     progress: max(0, min(100, progress)), notes: nonEmpty(customFields["notes"], max: maxText) ?? "",
                                     tags: EntryTags.of(customFields))
                snapshot.media = (snapshot.media ?? []) + [item]
            case "recipe":
                let recipeName = name(customFields["recipeName"], content).trimmingCharacters(in: .whitespacesAndNewlines)
                if !recipeName.isEmpty { snapshot.recipes = (snapshot.recipes ?? []) + [RecipeRef(id: id, name: recipeName)] }
            case "allergy":
                let allergen = name(customFields["allergen"], content).trimmingCharacters(in: .whitespacesAndNewlines)
                if !allergen.isEmpty { snapshot.allergyList = (snapshot.allergyList ?? []) + [allergen] }
            case "medication":
                snapshot.medications.append(Medication(
                    id: id, name: name(customFields["medicationName"], content), dosage: String((customFields["dosage"]?.string ?? "").prefix(maxName)),
                    frequency: customFields["frequency"]?.string ?? "custom",
                    scheduleTimes: (customFields["scheduleTimes"]?.array ?? []).compactMap(\.string),
                    isActive: customFields["isActive"]?.bool != false))
            case "priorities":
                let items = PriorityList.items(from: customFields["priorities"]).map { priority in
                    PriorityList.Item(text: String(priority.text.prefix(maxText)), done: priority.done, id: priority.id)
                }
                if created > (newestPriorities?.created ?? "") {
                    newestPriorities = (created, PriorityList(day: createdDay ?? "", items: items, entryID: id))
                }
            case "wins":
                let items = (customFields["wins"]?.array ?? []).compactMap { win -> WinsList.Item? in
                    guard let id = win["id"]?.string, let winText = win["text"]?.string, !winText.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                    return .init(id: id, text: String(winText.prefix(maxText)))
                }
                if created > (newestWins?.created ?? "") {
                    newestWins = (created, WinsList(entryID: id, day: createdDay ?? "", items: items))
                }
            case "shopping_list":
                let items = (customFields["items"]?.array ?? []).compactMap { shoppingItem -> ShoppingList.Item? in
                    guard let id = shoppingItem["id"]?.string, let itemName = shoppingItem["name"]?.string, !itemName.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                    return .init(id: id, name: String(itemName.prefix(maxName)), category: String((shoppingItem["category"]?.string ?? "other").prefix(maxName)), checked: shoppingItem["checked"]?.bool ?? false)
                }
                // Active, as Chronicles counts it: empty, or something still to get
                if items.isEmpty || items.contains(where: { !$0.checked }) {
                    let title = plainText(fromHTML: content).split(separator: "\n").first.map(String.init) ?? ""
                    openShopping.append((created, ShoppingList(entryID: id, title: title.isEmpty ? "Shopping list" : String(title.prefix(80)), items: items)))
                }
            case "menu_plan":
                // Every planned day across the saved weekly menus (a later week's plan for a day wins)
                for (day, plan) in customFields["days"]?.object ?? [:] where Day.isValid(day) {
                    let meals = PlannedMeal.slots.compactMap { slot -> PlannedMeal? in
                        let meal = plan[slot]
                        let name = (meal?["mealName"]?.string).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
                            ?? meal?["recipeName"]?.string ?? ""
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        return trimmed.isEmpty ? nil : PlannedMeal(slot: slot, name: String(trimmed.prefix(maxName)))
                    }
                    if !meals.isEmpty { menuDays[String(day.prefix(10))] = meals }
                }
            case nil:
                // A text entry: the journal, or a plain topic of the person's own. Private.
                let text = plainText(fromHTML: content)
                if content == "[Decryption failed]" { continue }
                journal.append(TransientJournalEntry(id: id, day: createdDay ?? "", topicIDs: topicID.map { [$0] } ?? [], text: text,
                                                     tags: EntryTags.of(customFields)))
            case "training_plan":
                // Its categories' names, each once (Chronicles' categoryNames)
                for category in customFields["categories"]?.array ?? [] {
                    let name = (category["name"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty, !trainingCategories.contains(where: { $0.lowercased() == name.lowercased() }) {
                        trainingCategories.append(String(name.prefix(maxName)))
                    }
                }
            default:
                continue // meals, symptoms, wins… not used
            }
        }
        snapshot.priorities = newestPriorities?.list
        snapshot.wins = newestWins?.list
        let openLists = openShopping.sorted { $0.created > $1.created }.map(\.list)
        snapshot.shoppingLists = openLists.isEmpty ? nil : openLists
        snapshot.menuDays = menuDays.isEmpty ? nil : menuDays
        snapshot.trainingCategories = trainingCategories.isEmpty ? nil : Array(trainingCategories.prefix(50))

        // Dose logs from the last 60 days.
        let cutoff = Day.addDays(Day.key(for: now), -60)
        for doseLog in keptFromAI.features.contains("doses") ? [] : root["medicationDoseLogs"]?.array ?? [] {
            guard let date = day(doseLog["date"]), date >= cutoff, let medicationID = idString(doseLog["medicationPostId"]) else { continue }
            snapshot.doseLogs.append(DoseLog(date: date, medicationID: medicationID,
                                         scheduledTime: String((doseLog["scheduledTime"]?.string ?? "").prefix(5)),
                                         status: doseLog["status"]?.string ?? "pending", asNeeded: doseLog["asNeeded"]?.bool ?? false))
        }
        snapshot.doseLogs.sort { ($0.date, $0.scheduledTime) < ($1.date, $1.scheduledTime) }

        // Vision and areas.
        let goalCategories = settings["goalCategories"] ?? [:]
        let hidden = Set((goalCategories["hidden"]?.array ?? []).compactMap { $0.string?.lowercased() })
        let builtIns = ["Health", "Career", "Finances", "Relationships", "Growth", "Home"]
        let added = (goalCategories["added"]?.array ?? []).compactMap(\.string)
        let areas = goalCategories["areas"]?.object ?? [:]
        snapshot.vision = Vision(
            overall: nonEmpty(goalCategories["vision"]),
            areas: (builtIns + added).filter { !hidden.contains($0.lowercased()) }.map {
                VisionArea(name: $0, vision: nonEmpty(areas[$0.lowercased()]?["vision"]))
            })

        snapshot.bills = keptFromAI.features.contains("bills") ? [] : bills(from: root["finance"] ?? [:])
        return Result(snapshot: snapshot, journal: journal)
    }

    /// Bill schedules. Reads `amountCents` only to decide whether part payments
    /// add up to a paid due date; nothing about money is kept.
    static func bills(from finance: JSONValue) -> [BillSchedule] {
        (finance["bills"]?.array ?? []).compactMap { bill in
            guard let id = idString(bill["id"]), let name = bill["name"]?.string, let dueDate = day(bill["dueDate"]),
                  let frequency = BillSchedule.Frequency(rawValue: bill["frequency"]?.string ?? "") else { return nil }
            let status = bill["status"]?.string ?? "active"
            if status == "cancelled" { return nil }
            let amountCents = bill["amountCents"]?.double ?? 0
            var byDue: [String: (full: Bool, sum: Double)] = [:]
            for payment in bill["payments"]?.array ?? [] {
                guard let forDue = day(payment["forDue"]) else { continue }
                var dueTotals = byDue[forDue] ?? (false, 0)
                if payment["partial"]?.bool == true { dueTotals.sum += payment["amountCents"]?.double ?? 0 } else { dueTotals.full = true }
                byDue[forDue] = dueTotals
            }
            let paidDues = Set(byDue.filter { $0.value.full || $0.value.sum >= amountCents }.keys)
            return BillSchedule(id: id, name: String(name.prefix(maxName)), isSubscription: bill["kind"]?.string == "subscription", frequency: frequency,
                                anchorDue: dueDate, autopay: bill["autopay"]?.bool ?? false, paused: status == "paused",
                                paidDues: paidDues)
        }
    }

    // MARK: helpers

    /// Chronicles' amountMinutes: "5 min" → 5, "90 sec" → 1.5, "1 hr" → 60; else 0.
    static func amountMinutes(_ amount: String) -> Double {
        let amountText = amount.trimmingCharacters(in: .whitespaces).lowercased()
        guard let matchRange = amountText.range(of: #"^(\d+(?:\.\d+)?)\s*(m|min|mins|minutes?|h|hr|hrs|hours?|s|sec|secs|seconds?)\b"#, options: .regularExpression) else { return 0 }
        let part = String(amountText[matchRange])
        let quantity = Double(part.prefix { $0.isNumber || $0 == "." }) ?? 0
        let unit = part.drop { $0.isNumber || $0 == "." || $0 == " " }
        if unit.hasPrefix("h") { return quantity * 60 }
        if unit.hasPrefix("s") { return quantity / 60 }
        return quantity
    }

    /// Chronicles' `topicKind`: the built-in kind a topic name holds, nil for a text topic.
    public static func kind(of topicName: String?) -> String? {
        guard let normalizedName = topicName?.trimmingCharacters(in: .whitespaces).lowercased(), !normalizedName.isEmpty else { return nil }
        let kindsByName: [String: String] = [
            "task": "task", "tasks": "task", "goal": "goal", "milestone": "milestone",
            "event": "event", "events": "event", "meeting": "meeting", "meetings": "meeting",
            "meals": "food", "medication": "medication", "symptom": "symptom", "exercise": "exercise",
            "allergy": "allergy", "shopping list": "shopping_list", "shopping lists": "shopping_list", "recipe": "recipe", "recipes": "recipe",
            "priorities": "priorities", "wins": "wins", "wellness": "wellness", "menu plan": "menu_plan",
            "change": "change", "changes": "change", "routine": "routine", "routines": "routine", "exercise routines": "routine", "exercise schedules": "routine",
            "exercise schedule": "routine", "exercise routine": "routine", "training plan": "training_plan",
            "training plans": "training_plan", "media": "media", "media journal": "media", "media library": "media",
            "habit": "habit", "habits": "habit",
        ]
        if let builtInKind = kindsByName[normalizedName] { return builtInKind }
        // Smith's own topics (memories, letters, summaries): not journal, not plan data
        // (The old "Letters" name too: never summarized as journal, whoever wrote in it)
        if SmithTopics.which(normalizedName) != nil || SmithTopics.isLegacyLetters(normalizedName) { return "smith" }
        if normalizedName.contains("time track") || normalizedName.hasPrefix("timesheet") || normalizedName == "time log" || normalizedName == "time tracker" { return "time_tracking" }
        return nil
    }

    /// The topic an entry is in, from its metadata. Chronicles saves the id as a number;
    /// a string is read too, so every reader agrees on which topic an entry belongs to.
    public static func topicNumber(_ metadata: JSONValue) -> Int? {
        metadata["_taxonomyId"]?.int ?? metadata["_taxonomyId"]?.string.flatMap(Int.init)
    }

    static func idString(_ field: JSONValue?) -> String? {
        switch field {
        case .number(let numericID)?: return Int64(exactly: numericID.rounded(.towardZero)).map { String($0) }
        case .string(let textID)? where !textID.isEmpty: return textID
        default: return nil
        }
    }

    /// The longest title, name or other one-line field kept from a file or the server.
    /// Everything here can end up in the model's context, so nothing is taken unbounded.
    static let maxName = 200
    /// The longest free-text field kept (media notes, a list item).
    static let maxText = 2000

    static func nonEmpty(_ field: JSONValue?, max: Int = maxName) -> String? {
        guard let text = field?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(max))
    }

    static func day(_ field: JSONValue?) -> String? {
        guard let text = nonEmpty(field), text.count >= 10, Day.isValid(String(text.prefix(10))) else { return nil }
        return String(text.prefix(10))
    }

    /// The entry's name field, else the first line of its text (Chronicles' display title, 70 characters).
    static func name(_ field: JSONValue?, _ html: String) -> String {
        if let fieldText = nonEmpty(field) { return fieldText }
        let first = plainText(fromHTML: html).split(separator: "\n").first.map(String.init) ?? ""
        return first.isEmpty ? "Untitled" : String(first.prefix(70))
    }

    /// TipTap HTML → plain text with line breaks.
    public static func plainText(fromHTML html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: #"<(br|/p|/h[1-6]|/li|/blockquote|/pre)\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = withoutTags(text)
        return text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Whatever tags are left taken out, and the entities Chronicles' editor writes turned
    /// back into characters. The one place this is done, for every HTML-to-text reader.
    static func withoutTags(_ html: String) -> String {
        var text = html.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        // "&amp;" last, so "&amp;lt;" stays "&lt;".
        let entities = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")]
        for (entity, character) in entities { text = text.replacingOccurrences(of: entity, with: character) }
        return text
    }

    static func parseISO(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

extension String {
    func ifEmpty(_ other: String) -> String { trimmingCharacters(in: .whitespaces).isEmpty ? other : self }
}
