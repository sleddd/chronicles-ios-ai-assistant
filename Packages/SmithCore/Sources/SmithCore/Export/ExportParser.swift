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

    public static func parse(_ data: Data, now: Date = Date(), timeZone: TimeZone = .current) throws -> Result {
        guard let root = try? JSONValue.parse(data) else { throw ParseError.notJSON }
        return try parse(root, now: now, timeZone: timeZone)
    }

    /// The same, from a document already in memory (the live connection builds one
    /// in the export's shape, so the same privacy filters apply to it).
    /// `timeZone`: where "today" is, and which local day an entry made at a moment belongs to.
    public static func parse(_ root: JSONValue, now: Date = Date(), timeZone: TimeZone = .current) throws -> Result {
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

        let today = Day.key(for: now, in: timeZone)
        var reading = EntryReading(snapshot: snapshot, habitLog: settings["habitLog"]?.object ?? [:],
                                   weekAgo: Day.addDays(today, -recentDays))
        for entry in root["entries"]?.array ?? [] {
            guard let id = idString(entry["id"]) else { continue }
            let metadata = entry["metadata"] ?? [:]
            // Hidden from AI (the entry's own switch or a topic on the list): never taken
            if metadata["_aiHidden"]?.bool == true { continue }
            if let entryTopic = topicNumber(metadata), keptFromAI.topics.contains(entryTopic) { continue }
            let topicID = idString(metadata["_taxonomyId"])
            let created = entry["createdAt"]?.string ?? metadata["_createdAt"]?.string ?? ""
            read(EntryFields(id: id, metadata: metadata, customFields: metadata["_customFields"] ?? [:], topicID: topicID,
                             topicName: topicID.flatMap { reading.snapshot.topics[$0] }, created: created,
                             createdDay: localDay(created, timeZone: timeZone), content: entry["content"]?.string ?? ""),
                 into: &reading)
        }
        snapshot = reading.finished()

        // Dose logs from the last 60 days.
        let cutoff = Day.addDays(today, -doseLogDays)
        for doseLog in keptFromAI.features.contains("doses") ? [] : root["medicationDoseLogs"]?.array ?? [] {
            guard let date = day(doseLog["date"]), date >= cutoff, let medicationID = idString(doseLog["medicationPostId"]) else { continue }
            snapshot.doseLogs.append(DoseLog(date: date, medicationID: medicationID,
                                             scheduledTime: DoseSchedule.clockTime(doseLog["scheduledTime"]?.string ?? ""),
                                             status: doseLog["status"]?.string ?? "pending", asNeeded: doseLog["asNeeded"]?.bool ?? false))
        }
        snapshot.doseLogs.sort { ($0.date, $0.scheduledTime) < ($1.date, $1.scheduledTime) }

        // Vision and areas.
        let goalCategories = settings["goalCategories"] ?? [:]
        let hidden = Set((goalCategories["hidden"]?.array ?? []).compactMap { $0.string?.lowercased() })
        let builtIns = ["Health", "Career", "Finances", "Relationships", "Growth", "Home"]
        let added = (goalCategories["added"]?.array ?? []).compactMap(\.string)
        let areas = goalCategories["areas"]?.object ?? [:]
        // In the order they were dragged into on Planning's Vision page; any never placed after, in the list's order
        let areaOrder = (goalCategories["areaOrder"]?.array ?? []).compactMap { $0.string?.lowercased() }
        let areaNames = (builtIns + added).filter { !hidden.contains($0.lowercased()) }.enumerated()
            .sorted { first, second in
                let rank = { (offset: Int, name: String) in areaOrder.firstIndex(of: name.lowercased()) ?? areaOrder.count + offset }
                return rank(first.offset, first.element) < rank(second.offset, second.element)
            }
            .map(\.element)
        snapshot.vision = Vision(
            overall: nonEmpty(goalCategories["vision"]),
            areas: areaNames.map { areaName in
                let area = areas[areaName.lowercased()]
                // A stock photo's id; "custom" is their own photo, which Smith can't show
                let photo = nonEmpty(area?["photo"]).flatMap { $0 == "custom" ? nil : String($0.prefix(80)) }
                return VisionArea(name: areaName, vision: nonEmpty(area?["vision"]), photo: photo,
                                  shown: area?["shown"]?.bool == true ? true : nil)
            })

        snapshot.bills = keptFromAI.features.contains("bills") ? [] : bills(from: root["finance"] ?? [:])
        return Result(snapshot: snapshot, journal: reading.journal)
    }

    /// How far back wellness check-ins and logged routine sessions are read, in days.
    static let recentDays = 7
    /// How far back dose logs are read, in days.
    static let doseLogDays = 60

    /// The local day an entry was made: a timestamp's day where they are (not UTC's), or a
    /// bare day as written. nil when it is neither.
    static func localDay(_ created: String, timeZone: TimeZone) -> String? {
        if let localDay = Day.localDay(fromISO: created, in: timeZone) { return localDay }
        let leadingDay = String(created.prefix(Day.keyLength))
        return Day.isValid(leadingDay) ? leadingDay : nil
    }

    // MARK: reading entries

    /// One entry, as each kind's reader takes it.
    struct EntryFields {
        let id: String
        let metadata: JSONValue
        let customFields: JSONValue
        let topicID: String?
        let topicName: String?
        /// When it was made, as written (ISO 8601); compared as text to find the newest.
        let created: String
        let createdDay: String?
        let content: String
    }

    /// What one pass over the entries gathers. The lists are appended to in place, and the
    /// newest priorities, wins and open shopping lists are chosen once at the end.
    struct EntryReading {
        var snapshot: ChroniclesSnapshot
        let habitLog: [String: JSONValue]
        let weekAgo: String
        var journal: [TransientJournalEntry] = []
        var routines: [Routine] = []
        var media: [MediaItem] = []
        var recipes: [RecipeRef] = []
        var allergies: [String] = []
        var routineSessions: [String: String] = [:]
        var newestPriorities: (created: String, list: PriorityList)?
        var newestWins: (created: String, list: WinsList)?
        var openShopping: [(created: String, list: ShoppingList)] = []
        var menuDays: [String: [PlannedMeal]] = [:]
        var trainingCategories: [String] = []

        init(snapshot: ChroniclesSnapshot, habitLog: [String: JSONValue], weekAgo: String) {
            self.snapshot = snapshot; self.habitLog = habitLog; self.weekAgo = weekAgo
        }

        func finished() -> ChroniclesSnapshot {
            var finishedSnapshot = snapshot
            if !routines.isEmpty { finishedSnapshot.routines = routines }
            if !media.isEmpty { finishedSnapshot.media = media }
            if !recipes.isEmpty { finishedSnapshot.recipes = recipes }
            if !allergies.isEmpty { finishedSnapshot.allergyList = allergies }
            if !routineSessions.isEmpty { finishedSnapshot.routineSessions = routineSessions }
            finishedSnapshot.priorities = newestPriorities?.list
            finishedSnapshot.wins = newestWins?.list
            let openLists = openShopping.sorted { firstList, secondList in firstList.created > secondList.created }.map(\.list)
            finishedSnapshot.shoppingLists = openLists.isEmpty ? nil : openLists
            finishedSnapshot.menuDays = menuDays.isEmpty ? nil : menuDays
            finishedSnapshot.trainingCategories = trainingCategories.isEmpty ? nil : Array(trainingCategories.prefix(maxTrainingCategories))
            return finishedSnapshot
        }
    }

    /// The most training-plan categories kept.
    static let maxTrainingCategories = 50

    /// One entry into what is gathered, by its widget or its topic's kind.
    static func read(_ entry: EntryFields, into reading: inout EntryReading) {
        let widget = entry.metadata["_widgetType"]?.string
        // Saved chats aren't used at all. Wellness check-ins: the last week's
        // numbers and choices (the wellness card), never their notes.
        if widget == "saved-chat" { return }
        // (Apple Health's day records too: its figures, filling in what the card doesn't have)
        if widget == WellnessDay.checkInWidget || widget == WellnessDay.appleHealthWidget {
            if var wellnessDay = WellnessDay(entryID: entry.id, fields: entry.customFields), wellnessDay.date >= reading.weekAgo {
                wellnessDay.fromAppleHealth = widget == WellnessDay.appleHealthWidget
                reading.snapshot.wellness.append(wellnessDay)
            }
            return
        }
        guard let entryKind = EntryKind.of(topicName: entry.topicName) else {
            // Smith's own topics (memories, letters, summaries) are neither journal nor plan data
            if isSmithTopic(entry.topicName) { return }
            readJournal(entry, into: &reading)
            return
        }
        switch entryKind {
        case .task: reading.snapshot.tasks.append(task(entry))
        case .goal: reading.snapshot.goals.append(goal(entry))
        case .milestone: reading.snapshot.milestones.append(milestone(entry))
        case .event, .meeting: if let item = calendarItem(entry, isMeeting: entryKind == .meeting) { reading.snapshot.calendar.append(item) }
        case .habit: reading.snapshot.habits.append(habit(entry, habitLog: reading.habitLog))
        case .routine: if let routine = routine(entry) { reading.routines.append(routine) }
        case .exercise: readExerciseSession(entry, into: &reading)
        case .media: reading.media.append(mediaItem(entry))
        case .recipe:
            let recipeName = name(entry.customFields["recipeName"], entry.content).trimmingCharacters(in: .whitespacesAndNewlines)
            if !recipeName.isEmpty { reading.recipes.append(RecipeRef(id: entry.id, name: recipeName)) }
        case .allergy:
            let allergen = name(entry.customFields["allergen"], entry.content).trimmingCharacters(in: .whitespacesAndNewlines)
            if !allergen.isEmpty { reading.allergies.append(allergen) }
        case .medication: reading.snapshot.medications.append(medication(entry))
        case .priorities: readPriorities(entry, into: &reading)
        case .wins: readWins(entry, into: &reading)
        case .shoppingList: readShoppingList(entry, into: &reading)
        case .menuPlan: readMenuPlan(entry, into: &reading)
        case .trainingPlan: readTrainingPlan(entry, into: &reading)
        case .food, .symptom, .wellness, .change, .timeTracking, .condition:
            return // meals, symptoms… not used here
        }
    }

    /// A text entry: the journal, or a plain topic of the person's own. Private.
    static func readJournal(_ entry: EntryFields, into reading: inout EntryReading) {
        if entry.content == "[Decryption failed]" { return }
        reading.journal.append(TransientJournalEntry(id: entry.id, day: entry.createdDay ?? "", topicIDs: entry.topicID.map { [$0] } ?? [],
                                                     text: plainText(fromHTML: entry.content), tags: EntryTags.of(entry.customFields)))
    }

    static func task(_ entry: EntryFields) -> PlanTask {
        let customFields = entry.customFields
        let status: PlanTask.Status = customFields["isCompleted"]?.bool == true ? .done
            : (customFields["isInProgress"]?.bool == true || customFields["isInReview"]?.bool == true) ? .inProgress
            : customFields["isBacklog"]?.bool == true ? .backlog : .todo
        let blockers = TaskBlocker.list(from: customFields["blockers"])
        return PlanTask(
            id: entry.id, title: name(customFields["taskDescription"], entry.content), status: status,
            scheduledDate: day(customFields["scheduledDate"]), scheduledTime: nonEmpty(customFields["scheduledTime"]),
            scheduledPart: nonEmpty(customFields["scheduledPart"]), deadline: day(customFields["deadline"]),
            deadlineTime: nonEmpty(customFields["deadlineTime"]), priority: customFields["priority"]?.string ?? "none",
            goalID: idString(customFields["parentGoalId"]), milestoneID: idString(customFields["parentMilestoneId"]),
            openChecklistItems: customFields["taskFormat"]?.string == "list"
                ? (customFields["checklist"]?.array ?? []).filter { checklistItem in checklistItem["done"]?.bool != true }.count : 0,
            createdDay: entry.createdDay, taskType: nonEmpty(customFields["taskType"]),
            blockerList: blockers.isEmpty ? nil : blockers, estimatedMinutes: estimate(customFields["estimatedMinutes"]))
    }

    static func goal(_ entry: EntryFields) -> Goal {
        let customFields = entry.customFields
        var status = customFields["goalStatus"]?.string ?? "new"
        if status == "active" || status == "archived" { status = "new" }
        return Goal(id: entry.id, title: name(customFields["goalObjective"], entry.content), status: status,
                    longTerm: customFields["goalType"]?.string == "long_term",
                    category: nonEmpty(customFields["goalCategory"]), startOn: day(customFields["startOn"]),
                    targetDate: day(customFields["targetDate"]), createdDay: entry.createdDay)
    }

    /// An estimate in whole minutes, up to a calendar week; anything else is none.
    static func estimate(_ field: JSONValue?) -> Int? {
        guard let minutes = field?.double ?? field?.string.flatMap(Double.init), minutes > 0, minutes <= 7 * 24 * 60 else { return nil }
        return Int(minutes.rounded())
    }

    static func milestone(_ entry: EntryFields) -> Milestone {
        let customFields = entry.customFields
        let status = customFields["isCompleted"]?.bool == true ? "completed" : (customFields["milestoneStatus"]?.string ?? "not_started")
        return Milestone(id: entry.id, title: name(customFields["milestoneObjective"], entry.content), status: status,
                         goalID: idString(customFields["parentGoalId"]), startOn: day(customFields["startOn"]),
                         targetDate: day(customFields["targetDate"]), createdDay: entry.createdDay)
    }

    static func calendarItem(_ entry: EntryFields, isMeeting: Bool) -> CalendarItem? {
        let customFields = entry.customFields
        guard let start = day(customFields["startDate"]) ?? entry.createdDay else { return nil }
        return CalendarItem(
            id: entry.id, isMeeting: isMeeting,
            title: name(isMeeting ? customFields["meetingName"] : (customFields["eventName"] ?? customFields["calendarTitle"]), entry.content),
            startDate: start, startTime: nonEmpty(customFields["startTime"]), endDate: day(customFields["endDate"]),
            endTime: nonEmpty(customFields["endTime"]), allDay: customFields["allDay"]?.bool ?? false,
            location: nonEmpty(customFields["location"]), attendees: isMeeting ? nonEmpty(customFields["attendees"]) : nil,
            repeatRule: RepeatRule(fields: customFields))
    }

    static func habit(_ entry: EntryFields, habitLog: [String: JSONValue]) -> Habit {
        let customFields = entry.customFields
        var log: [String: String] = [:]
        for (month, monthValue) in habitLog[entry.id]?.object ?? [:] { if let monthMarks = monthValue.string { log[month] = monthMarks } }
        return Habit(
            id: entry.id, name: name(customFields["habitName"], entry.content), targetCount: max(1, customFields["targetCount"]?.int ?? 1),
            targetPeriod: customFields["targetPeriod"]?.string ?? "day",
            days: Weekdays.parse(customFields["days"]), isActive: customFields["isActive"]?.bool != false,
            goalID: idString(customFields["parentGoalId"]), log: log)
    }

    /// The longest a routine session is counted at, in minutes (a typed "1e400" is not a length).
    static let maxRoutineMinutes = 24 * 60

    static func routine(_ entry: EntryFields) -> Routine? {
        let customFields = entry.customFields
        guard customFields["isActive"]?.bool != false else { return nil }
        let items = (customFields["items"]?.array ?? []).filter { item in !((item["name"]?.string ?? "").trimmingCharacters(in: .whitespaces).isEmpty) }
        let typedMinutes = Double((customFields["duration"]?.string ?? customFields["duration"]?.double.map { String($0) } ?? "").trimmingCharacters(in: .whitespaces)) ?? 0
        let summedMinutes = items.reduce(0.0) { total, item in total + amountMinutes(item["amount"]?.string ?? "") }
        let chosenMinutes = typedMinutes.isFinite && typedMinutes > 0 ? typedMinutes : summedMinutes
        let minutes = Int(safelyRounding: min(Double(maxRoutineMinutes), max(0, chosenMinutes))) ?? 0
        let times = (customFields["scheduleTimes"]?.array ?? []).compactMap(\.string).filter { !$0.isEmpty }
        return Routine(id: entry.id, name: nonEmpty(customFields["routineName"]) ?? String(plainText(fromHTML: entry.content).prefix(120)).ifEmpty("Exercise"),
                       exerciseType: nonEmpty(customFields["exerciseType"]) ?? "yoga",
                       minutes: minutes,
                       itemIDs: items.compactMap { item in item["id"]?.string },
                       days: Weekdays.parse(customFields["days"]),
                       times: customFields["scheduleTimes"]?.array == nil ? ["07:00"] : times,
                       trainingCategory: nonEmpty(customFields["trainingCategory"]) ?? "")
    }

    /// Only which routine slot a session was logged for (never its notes).
    static func readExerciseSession(_ entry: EntryFields, into reading: inout EntryReading) {
        guard let link = entry.metadata["_routineLink"]?.string else { return }
        let linkParts = link.split(separator: "|")
        guard linkParts.count == 3, String(linkParts[1]) >= reading.weekAgo else { return }
        reading.routineSessions[link] = entry.id
    }

    static func mediaItem(_ entry: EntryFields) -> MediaItem {
        let customFields = entry.customFields
        let rating = customFields["rating"]?.double ?? Double(customFields["rating"]?.string ?? "") ?? 0
        let progress = customFields["progress"]?.int ?? Int(customFields["progress"]?.string ?? "") ?? 0
        return MediaItem(id: entry.id, title: name(customFields["mediaTitle"], entry.content), type: nonEmpty(customFields["mediaType"]) ?? "book",
                         creator: nonEmpty(customFields["creator"]) ?? "", album: nonEmpty(customFields["album"]) ?? "",
                         season: nonEmpty(customFields["season"]) ?? "", year: nonEmpty(customFields["year"]) ?? customFields["year"]?.int.map(String.init) ?? "",
                         genre: nonEmpty(customFields["genre"]) ?? "", rating: rating.isFinite ? max(0, min(5, rating)) : 0, shelf: customFields["shelf"]?.string ?? "",
                         progress: max(0, min(100, progress)), notes: nonEmpty(customFields["notes"], max: maxText) ?? "",
                         tags: EntryTags.of(customFields))
    }

    static func medication(_ entry: EntryFields) -> Medication {
        let customFields = entry.customFields
        return Medication(
            id: entry.id, name: name(customFields["medicationName"], entry.content), dosage: String((customFields["dosage"]?.string ?? "").prefix(maxName)),
            frequency: customFields["frequency"]?.string ?? "custom",
            scheduleTimes: (customFields["scheduleTimes"]?.array ?? []).compactMap(\.string),
            isActive: customFields["isActive"]?.bool != false)
    }

    static func readPriorities(_ entry: EntryFields, into reading: inout EntryReading) {
        guard entry.created > (reading.newestPriorities?.created ?? "") else { return }
        let items = PriorityList.items(from: entry.customFields["priorities"]).map { priority in
            PriorityList.Item(text: String(priority.text.prefix(maxText)), done: priority.done, id: priority.id)
        }
        reading.newestPriorities = (entry.created, PriorityList(day: entry.createdDay ?? "", items: items, entryID: entry.id))
    }

    static func readWins(_ entry: EntryFields, into reading: inout EntryReading) {
        guard entry.created > (reading.newestWins?.created ?? "") else { return }
        let items = (entry.customFields["wins"]?.array ?? []).compactMap { win -> WinsList.Item? in
            guard let winID = win["id"]?.string, let winText = win["text"]?.string, !winText.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return .init(id: winID, text: String(winText.prefix(maxText)))
        }
        reading.newestWins = (entry.created, WinsList(entryID: entry.id, day: entry.createdDay ?? "", items: items))
    }

    static func readShoppingList(_ entry: EntryFields, into reading: inout EntryReading) {
        let items = (entry.customFields["items"]?.array ?? []).compactMap { shoppingItem -> ShoppingList.Item? in
            guard let itemID = shoppingItem["id"]?.string, let itemName = shoppingItem["name"]?.string, !itemName.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return .init(id: itemID, name: String(itemName.prefix(maxName)), category: String((shoppingItem["category"]?.string ?? "other").prefix(maxName)), checked: shoppingItem["checked"]?.bool ?? false)
        }
        // Active, as Chronicles counts it: empty, or something still to get
        guard items.isEmpty || items.contains(where: { item in !item.checked }) else { return }
        let title = plainText(fromHTML: entry.content).split(separator: "\n").first.map(String.init) ?? ""
        reading.openShopping.append((entry.created, ShoppingList(entryID: entry.id, title: title.isEmpty ? "Shopping list" : String(title.prefix(80)), items: items)))
    }

    /// Every planned day across the saved weekly menus (a later week's plan for a day wins).
    static func readMenuPlan(_ entry: EntryFields, into reading: inout EntryReading) {
        for (plannedDay, plan) in entry.customFields["days"]?.object ?? [:] where Day.isValid(plannedDay) {
            let meals = PlannedMeal.slots.compactMap { slot -> PlannedMeal? in
                let meal = plan[slot]
                let typedName = (meal?["mealName"]?.string).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
                    ?? meal?["recipeName"]?.string ?? ""
                let trimmed = typedName.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : PlannedMeal(slot: slot, name: String(trimmed.prefix(maxName)))
            }
            if !meals.isEmpty { reading.menuDays[String(plannedDay.prefix(Day.keyLength))] = meals }
        }
    }

    /// A training plan's categories' names, each once (Chronicles' categoryNames).
    static func readTrainingPlan(_ entry: EntryFields, into reading: inout EntryReading) {
        for category in entry.customFields["categories"]?.array ?? [] {
            let categoryName = (category["name"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !categoryName.isEmpty, !reading.trainingCategories.contains(where: { known in known.lowercased() == categoryName.lowercased() }) {
                reading.trainingCategories.append(String(categoryName.prefix(maxName)))
            }
        }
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

    /// Chronicles' `topicKind`: the built-in kind a topic name holds (`EntryKind`'s raw value),
    /// "smith" for Smith's own topics, nil for a text topic.
    public static func kind(of topicName: String?) -> String? {
        if let entryKind = EntryKind.of(topicName: topicName) { return entryKind.rawValue }
        return isSmithTopic(topicName) ? "smith" : nil
    }

    /// Smith's own topics (memories, letters, summaries): not journal, not plan data.
    /// (The old "Letters" name too: never summarized as journal, whoever wrote in it.)
    static func isSmithTopic(_ topicName: String?) -> Bool {
        guard let normalizedName = topicName?.trimmingCharacters(in: .whitespaces).lowercased(), !normalizedName.isEmpty else { return false }
        return SmithTopics.which(normalizedName) != nil || SmithTopics.isLegacyLetters(normalizedName)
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

    static func parseISO(_ text: String) -> Date? { Day.moment(fromISO: text) }
}

extension String {
    func ifEmpty(_ other: String) -> String { trimmingCharacters(in: .whitespaces).isEmpty ? other : self }
}
