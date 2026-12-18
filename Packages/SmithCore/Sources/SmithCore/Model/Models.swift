import Foundation

// What Smith keeps from Chronicles. Only the fields Smith needs: no task or
// event notes, no finance amounts, no journal text, no wellness notes.

public struct PlanTask: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case backlog, todo, inProgress, done }
    public var id: String
    public var title: String
    public var status: Status
    public var scheduledDate: String?
    public var scheduledTime: String?
    /// "morning" / "noon" / "night"
    public var scheduledPart: String?
    public var deadline: String?
    public var deadlineTime: String?
    /// urgent / high / medium / low / none
    public var priority: String
    public var goalID: String?
    public var milestoneID: String?
    public var openChecklistItems: Int
    public var createdDay: String?
    /// Chronicles' task type ("Regular task", "Small victory" or one of their own), nil when unset.
    public var taskType: String? = nil
    /// What's in the way ("Blocked by"). Optional so a snapshot saved before blockers were read still opens.
    public var blockerList: [TaskBlocker]? = nil
    /// How long it's expected to take, in minutes (Chronicles' estimate), nil when it has none.
    public var estimatedMinutes: Int? = nil

    public var isOpen: Bool { status != .done }
    public var priorityRank: Int { ["urgent": 0, "high": 1, "medium": 2, "low": 3][priority] ?? 4 }
    public var blockers: [TaskBlocker] { blockerList ?? [] }

    /// The blockers still in the way: notes, and tasks that are still open. A task
    /// that is done, or isn't there any more, no longer blocks (Chronicles' rule).
    public func openBlockers(in tasks: [PlanTask]) -> [TaskBlocker] {
        blockers.filter { blocker in
            guard let blockingTaskID = blocker.taskID else { return true }
            return tasks.first { $0.id == blockingTaskID }?.isOpen ?? false
        }
    }

    /// "Get passport", "waiting on Dana's reply": each open blocker in words.
    public func blockerWords(in tasks: [PlanTask]) -> [String] {
        openBlockers(in: tasks).map { blocker in
            blocker.note ?? tasks.first { $0.id == blocker.taskID }?.title ?? "another task"
        }
    }
}

/// One "Blocked by" line on a task: another task (cleared once it's done) or a short note.
public struct TaskBlocker: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var taskID: String?
    public var note: String?
    public init(id: String = UUID().uuidString.lowercased(), taskID: String? = nil, note: String? = nil) {
        self.id = id; self.taskID = taskID; self.note = note
    }

    /// The same blocker in a fresh read: by id, else by what it is. A blocker Chronicles
    /// saved without an id gets a new one on every read, so the id alone can miss it.
    public func same(_ other: TaskBlocker) -> Bool {
        if id == other.id { return true }
        if let blockingTaskID = taskID { return other.taskID == blockingTaskID }
        if let lowercasedNote = note?.lowercased() { return other.note?.lowercased() == lowercasedNote }
        return false
    }

    public static let maxPerTask = 10
    public static let maxNote = 200

    /// A note made tidy, the way Chronicles keeps it: one line, single spaces, at most 200 characters.
    public static func cleanNote(_ raw: String) -> String {
        let oneLine = raw.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
        return String(oneLine.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxNote))
    }

    /// The blockers in a task's fields (`blockers`): each valid one once, at most 10.
    public static func list(from blockersField: JSONValue?) -> [TaskBlocker] {
        var blockers: [TaskBlocker] = []
        for item in blockersField?.array ?? [] {
            guard blockers.count < maxPerTask else { break }
            let id = item["id"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString.lowercased()
            if let taskNumber = item["taskId"]?.int ?? item["taskId"]?.string.flatMap(Int.init) {
                let blockingTaskID = String(taskNumber)
                if !blockers.contains(where: { $0.taskID == blockingTaskID }) { blockers.append(TaskBlocker(id: id, taskID: blockingTaskID)) }
            } else if let raw = item["note"]?.string {
                let note = cleanNote(raw)
                if !note.isEmpty, !blockers.contains(where: { $0.note?.lowercased() == note.lowercased() }) { blockers.append(TaskBlocker(id: id, note: note)) }
            }
        }
        return blockers
    }

    /// As Chronicles stores it: `{ id, taskId }` or `{ id, note }`.
    public var json: JSONValue {
        if let blockingTaskID = taskID, let taskNumber = Int(blockingTaskID) { return ["id": .string(id), "taskId": .number(Double(taskNumber))] }
        return ["id": .string(id), "note": .string(note ?? "")]
    }
}

public struct Goal: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// new / planned / in_progress / paused / completed
    public var status: String
    public var longTerm: Bool
    public var category: String?
    public var startOn: String?
    public var targetDate: String?
    /// The day it was made: where its bar on the roadmap starts when it has no start date.
    public var createdDay: String? = nil
}

public struct Milestone: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// not_started / planned / in_progress / completed
    public var status: String
    public var goalID: String?
    public var startOn: String?
    public var targetDate: String?
    /// The day it was made: where its bar on the roadmap starts when it has no start date.
    public var createdDay: String? = nil
}

public struct CalendarItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var isMeeting: Bool
    public var title: String
    public var startDate: String
    public var startTime: String?
    public var endDate: String?
    public var endTime: String?
    public var allDay: Bool
    public var location: String?
    public var attendees: String?
    public var repeatRule: RepeatRule?
}

public struct Habit: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var targetCount: Int
    /// "day" / "week"
    public var targetPeriod: String
    /// 0 = Sunday; empty = any day
    public var days: [Int]
    public var isActive: Bool
    public var goalID: String?
    /// "YYYY-MM" → one base-36 count per day (Chronicles' `habitLog`).
    public var log: [String: String]

    /// Check-ins recorded on a day.
    public func count(on day: String) -> Int {
        guard let (_, _, dayOfMonth) = Day.parse(day), let month = log[String(day.prefix(7))] else { return 0 }
        let dayCounts = Array(month)
        guard dayOfMonth - 1 < dayCounts.count else { return 0 }
        return Int(String(dayCounts[dayOfMonth - 1]), radix: 36) ?? 0
    }

    /// The most recent day with a check-in, on or before `today`, looking back up to a year.
    public func lastDone(before today: String) -> String? {
        var checkedDay = today
        for _ in 0..<366 {
            if count(on: checkedDay) > 0 { return checkedDay }
            checkedDay = Day.addDays(checkedDay, -1)
        }
        return nil
    }

    public func isScheduled(on day: String) -> Bool {
        targetPeriod != "day" || Weekdays.includes(days, day)
    }
}

/// An exercise routine (Chronicles' Exercise Routine topic): a row on each day's
/// checklist at each of its times. Ticking it logs an Exercise entry for that slot.
public struct Routine: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var exerciseType: String
    /// Minutes for a full session (typed, else the sum of the "N min" items)
    public var minutes: Int
    public var itemIDs: [String]
    /// 0 = Sunday; empty = every day
    public var days: [Int]
    public var times: [String]
    public var trainingCategory: String

    public func runs(on day: String) -> Bool { Weekdays.includes(days, day) }

    /// Chronicles' routineLinkKey: "<routineId>|<date>|<HH:MM>".
    public func linkKey(day: String, time: String) -> String {
        let shortTime = String(time.prefix(5))
        return "\(id)|\(day)|\(shortTime.count == 4 ? "0" + shortTime : shortTime)"
    }

    static let typeLabels = ["walking": "Walking", "running": "Running", "cycling": "Cycling", "swimming": "Swimming",
                             "strength": "Strength Training", "yoga": "Yoga", "balance": "Balance", "breathing": "Breathing",
                             "cardio": "Cardio", "other": "Other"]

    /// Chronicles' sessionFields for a full session.
    public func sessionFields(day: String, time: String) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [
            "exerciseType": .string(exerciseType), "duration": .string(minutes > 0 ? String(minutes) : ""),
            "intensity": "medium", "distance": "", "distanceUnit": "miles", "calories": "",
            "performedDate": .string(day), "performedTime": .string(String(time.prefix(5))), "notes": "",
            "routineId": .number(Double(Int(id) ?? 0)), "routineItemsDone": .array(itemIDs.map { .string($0) }),
        ]
        if !trainingCategory.isEmpty { fields["trainingCategory"] = .string(trainingCategory) }
        return fields
    }

    /// Chronicles' sessionTitle: "Morning yoga · Yoga · 30 min".
    public var sessionTitle: String {
        [name, Self.typeLabels[exerciseType] ?? exerciseType, minutes > 0 ? "\(minutes) min" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One of their recipes: its entry id and name, nothing else.
public struct RecipeRef: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// A book, movie, TV show or album from their Media journal (no cover image, no link).
public struct MediaItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// book / movie / tv / music
    public var type: String
    public var creator: String
    public var album: String
    public var season: String
    public var year: String
    public var genre: String
    /// 0 = unrated, else 0.5 … 5
    public var rating: Double
    /// current / want / done / paused / dnf, "" = no shelf
    public var shelf: String
    /// 0–100
    public var progress: Int
    public var notes: String
    public var tags: [String]

    /// "Reading" / "Want to watch" / "Listened" — Chronicles' shelf names for the type.
    public var shelfLabel: String {
        let verb = type == "book" ? "read" : type == "music" ? "listen" : "watch"
        switch shelf {
        case "current": return verb == "read" ? "Reading" : verb == "listen" ? "Listening" : "Watching"
        case "want": return "Want to \(verb)"
        case "done": return verb == "read" ? "Read" : verb == "listen" ? "Listened" : "Watched"
        case "paused": return "Paused"
        case "dnf": return "Didn't finish"
        default: return "No shelf"
        }
    }
}

public struct Medication: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var dosage: String
    /// once_daily / twice_daily / … / as_needed / custom
    public var frequency: String
    public var scheduleTimes: [String]
    public var isActive: Bool
}

public struct DoseLog: Codable, Equatable, Sendable {
    public var date: String
    public var medicationID: String
    /// "HH:MM"
    public var scheduledTime: String
    /// taken / skipped / pending
    public var status: String
    public var asNeeded: Bool
}

public struct PriorityList: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var text: String
        public var done: Bool
        /// Chronicles' id for the item (kept so a rewrite doesn't lose it).
        public var id: String? = nil
        public init(text: String, done: Bool, id: String? = nil) { self.text = text; self.done = done; self.id = id }
        /// The same item in a fresh read of the list: by Chronicles' id, else (an item
        /// saved without one) by its words.
        public func same(_ other: Item) -> Bool {
            if let id, let otherID = other.id { return id == otherID }
            return text == other.text
        }
        /// Stable while the list changes around it (for the Today page's checkboxes).
        public var key: String { id ?? "text:" + text }
    }
    /// The list as Smith reads it: numbered, in order, done ones marked.
    public static func text(_ items: [Item]) -> String {
        guard !items.isEmpty else { return "Priorities list: empty." }
        let open = items.filter { !$0.done }.count
        return "Priorities list (\(items.count) items, \(open) not done):\n"
            + items.enumerated().map { "\($0.offset + 1). \($0.element.text)\($0.element.done ? " (done)" : "")" }.joined(separator: "\n")
    }

    /// The items in a Priorities entry's fields (`priorities`), as Chronicles saves them.
    public static func items(from prioritiesField: JSONValue?) -> [Item] {
        (prioritiesField?.array ?? []).compactMap { itemJSON in
            guard let itemText = itemJSON["text"]?.string, !itemText.isEmpty else { return nil }
            return Item(text: itemText, done: itemJSON["done"]?.bool ?? false, id: itemJSON["id"]?.string)
        }
    }

    public var day: String
    public var items: [Item]
    /// The Priorities entry this list is (the newest one, which Chronicles' dashboard shows).
    public var entryID: String? = nil
}

/// The Wins list Chronicles' dashboard shows: its newest Wins entry (it carries over midnight).
public struct WinsList: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var id: String
        public var text: String
        public init(id: String = UUID().uuidString.lowercased(), text: String) { self.id = id; self.text = text }
    }
    public var entryID: String
    public var day: String
    public var items: [Item]

    /// The list as Smith reads it.
    public static func text(_ items: [Item]) -> String {
        guard !items.isEmpty else { return "Wins list: empty." }
        return "Wins list (\(items.count)):\n" + items.map { win in "- " + win.text }.joined(separator: "\n")
    }
}

/// One meal planned on a day in a weekly menu: which meal of the day, and what.
public struct PlannedMeal: Codable, Equatable, Sendable {
    /// breakfast / lunch / dinner / snack
    public var slot: String
    public var name: String
    public init(slot: String, name: String) { self.slot = slot; self.name = name }

    /// The meals of a day in the order Chronicles shows them.
    public static let slots = ["breakfast", "lunch", "dinner", "snack"]
    public var slotTitle: String { slot.prefix(1).uppercased() + slot.dropFirst() }
}

/// A shopping list that's still active: empty, or with something still to get (Chronicles' rule).
public struct ShoppingList: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var category: String
        public var checked: Bool
        public init(id: String = UUID().uuidString.lowercased(), name: String, category: String = "other", checked: Bool = false) {
            self.id = id; self.name = name; self.category = category; self.checked = checked
        }
    }
    public var entryID: String
    public var title: String
    public var items: [Item]
}

public struct VisionArea: Codable, Equatable, Sendable {
    public var name: String
    public var vision: String?
    /// The header photo chosen for it in Chronicles: one of its wallpapers, by id. Nil for none, or for
    /// their own photo (which stays encrypted in Chronicles).
    public var photo: String? = nil
    /// Made on Planning's Vision page, so it shows there even before it has a goal.
    public var shown: Bool? = nil
    public init(name: String, vision: String?, photo: String? = nil, shown: Bool? = nil) {
        self.name = name; self.vision = vision; self.photo = photo; self.shown = shown
    }
}

public struct Vision: Codable, Equatable, Sendable {
    public var overall: String?
    public var areas: [VisionArea]
}

/// Everything Smith keeps from one Chronicles export (journal text excluded — see `journal`).
/// One day's wellness check-in (Chronicles' wellness card), without its notes.
public struct WellnessDay: Codable, Equatable, Sendable {
    public var entryID: String
    public var date: String
    public var mood = 0              // 1–5, 0 = not set
    public var sleepHours = 0.0
    public var sleepQuality = 0      // how rested, 1–5
    public var water = 0
    public var waterGoal = 8
    public var stress = 0            // 1 very low – 5 very high
    public var workDay = 0           // 1–5
    public var social = 0            // 1–5
    public var procrastination = 0   // 1 not at all – 5 all day
    public var eating: String?       // too_little | just_right | too_much
    public var wokeAtNight: Bool?
    public var dreamed: Bool?
    /// The cycle today, as Chronicles keeps it: "" (none), "light", "medium" or "heavy" (older days may say "spotting"); nil when not set.
    public var flowIntensity: String?
    /// From Apple Health (its own day record, `appleHealthWidget`; older syncs put them on the check-in):
    /// steps (0 = none), and every other figure it has for the day (`AppleHealthMetrics`).
    public var steps = 0.0
    public var appleHealth: [String: String] = [:]
    /// Their details from Apple Health (age, sex, blood type…) and its medication list, as last synced.
    public var appleHealthProfile: [String: String] = [:]
    public var appleHealthMedications: [String] = []
    /// Read from Apple Health's day record, not from their wellness card.
    public var fromAppleHealth = false

    /// Chronicles' wellness card, written only by them or by Sam in a conversation.
    public static let checkInWidget = "wellness-checkin"
    /// Apple Health's figures for a day: an entry of their own, so a sync never touches the card.
    public static let appleHealthWidget = "apple-health-day"

    public init(entryID: String, date: String) { self.entryID = entryID; self.date = date }

    /// A wellness card or an Apple Health day record as a day's figures; nil for any other entry.
    public static func of(_ entry: LiveEntry) -> WellnessDay? {
        let widget = entry.metadata["_widgetType"]?.string
        guard widget == checkInWidget || widget == appleHealthWidget,
              var day = WellnessDay(entryID: String(entry.id), fields: entry.metadata["_customFields"] ?? [:]) else { return nil }
        day.fromAppleHealth = widget == appleHealthWidget
        return day
    }

    /// Every day's figures among the entries, one a day: their card first, Apple Health filling in.
    public static func read(_ entries: [LiveEntry]) -> [WellnessDay] { oneADay(entries.compactMap(of)) }

    public init?(entryID: String, fields customFields: JSONValue) {
        guard let date = customFields["date"]?.string, Day.isValid(date) else { return nil }
        self.init(entryID: entryID, date: String(date.prefix(10)))
        mood = customFields["moodScore"]?.int ?? 0
        sleepHours = customFields["sleepHours"]?.double ?? 0
        sleepQuality = customFields["sleepQuality"]?.int ?? 0
        water = customFields["waterGlasses"]?.int ?? 0
        waterGoal = customFields["waterGoal"]?.int ?? 8
        stress = customFields["stress"]?.int ?? 0
        workDay = customFields["workDay"]?.int ?? 0
        social = customFields["social"]?.int ?? 0
        procrastination = customFields["procrastination"]?.int ?? 0
        eating = customFields["eating"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        wokeAtNight = customFields["wokeAtNight"]?.bool
        dreamed = customFields["dreamed"]?.bool
        flowIntensity = customFields["flowIntensity"]?.string
        steps = customFields["steps"]?.double ?? 0
        appleHealth = AppleHealthMetrics.values(customFields)
        appleHealthProfile = AppleHealthMetrics.profile(customFields)
        appleHealthMedications = AppleHealthMetrics.medications(customFields)
    }

    enum CodingKeys: String, CodingKey {
        case entryID, date, mood, sleepHours, sleepQuality, water, waterGoal, stress, workDay, social, procrastination
        case eating, wokeAtNight, dreamed, flowIntensity, steps, appleHealth, appleHealthProfile, appleHealthMedications, fromAppleHealth
    }

    /// Read leniently: a copy saved before a field existed (steps, the Apple Health figures) still opens,
    /// that field simply empty. Only the day itself is required.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entryID = try container.decode(String.self, forKey: .entryID)
        date = try container.decode(String.self, forKey: .date)
        mood = try container.decodeIfPresent(Int.self, forKey: .mood) ?? 0
        sleepHours = try container.decodeIfPresent(Double.self, forKey: .sleepHours) ?? 0
        sleepQuality = try container.decodeIfPresent(Int.self, forKey: .sleepQuality) ?? 0
        water = try container.decodeIfPresent(Int.self, forKey: .water) ?? 0
        waterGoal = try container.decodeIfPresent(Int.self, forKey: .waterGoal) ?? 8
        stress = try container.decodeIfPresent(Int.self, forKey: .stress) ?? 0
        workDay = try container.decodeIfPresent(Int.self, forKey: .workDay) ?? 0
        social = try container.decodeIfPresent(Int.self, forKey: .social) ?? 0
        procrastination = try container.decodeIfPresent(Int.self, forKey: .procrastination) ?? 0
        eating = try container.decodeIfPresent(String.self, forKey: .eating)
        wokeAtNight = try container.decodeIfPresent(Bool.self, forKey: .wokeAtNight)
        dreamed = try container.decodeIfPresent(Bool.self, forKey: .dreamed)
        flowIntensity = try container.decodeIfPresent(String.self, forKey: .flowIntensity)
        steps = try container.decodeIfPresent(Double.self, forKey: .steps) ?? 0
        appleHealth = try container.decodeIfPresent([String: String].self, forKey: .appleHealth) ?? [:]
        appleHealthProfile = try container.decodeIfPresent([String: String].self, forKey: .appleHealthProfile) ?? [:]
        appleHealthMedications = try container.decodeIfPresent([String].self, forKey: .appleHealthMedications) ?? []
        fromAppleHealth = try container.decodeIfPresent(Bool.self, forKey: .fromAppleHealth) ?? false
    }

    /// One check-in per day: a day with more than one card (made in two places) is read as one, the
    /// newer card's answers over the older's, so there's only ever one figure for a day. Apple Health's
    /// day record only fills in: their card's sleep, water and steps stand, Apple's figures where the
    /// card has none, and every other Apple Health figure from the record.
    public static func oneADay(_ days: [WellnessDay]) -> [WellnessDay] {
        let byDate = Dictionary(grouping: days, by: \.date)
        return byDate.values.map { entries in
            let byID = { (first: WellnessDay, second: WellnessDay) in (Int(first.entryID) ?? 0) < (Int(second.entryID) ?? 0) }
            let cards = entries.filter { !$0.fromAppleHealth }.sorted(by: byID)
            let apple = entries.filter(\.fromAppleHealth).sorted(by: byID)
            var merged = cards.first ?? apple[0]
            for card in cards.dropFirst() {
                if card.mood > 0 { merged.mood = card.mood }
                if card.sleepHours > 0 { merged.sleepHours = card.sleepHours }
                if card.sleepQuality > 0 { merged.sleepQuality = card.sleepQuality }
                if card.water > 0 { merged.water = card.water }
                merged.waterGoal = card.waterGoal
                if card.stress > 0 { merged.stress = card.stress }
                if card.workDay > 0 { merged.workDay = card.workDay }
                if card.social > 0 { merged.social = card.social }
                if card.procrastination > 0 { merged.procrastination = card.procrastination }
                if card.eating != nil { merged.eating = card.eating }
                if card.wokeAtNight != nil { merged.wokeAtNight = card.wokeAtNight }
                if card.dreamed != nil { merged.dreamed = card.dreamed }
                if card.flowIntensity != nil { merged.flowIntensity = card.flowIntensity }
                if card.steps > 0 { merged.steps = card.steps }
                merged.appleHealth.merge(card.appleHealth) { _, newer in newer }
                if !card.appleHealthProfile.isEmpty { merged.appleHealthProfile = card.appleHealthProfile }
                if !card.appleHealthMedications.isEmpty { merged.appleHealthMedications = card.appleHealthMedications }
            }
            // (With no card, the first record is already the day; the rest only fill in)
            for record in cards.isEmpty ? Array(apple.dropFirst()) : apple {
                if merged.sleepHours == 0 { merged.sleepHours = record.sleepHours }
                if merged.water == 0 { merged.water = record.water }
                if merged.steps == 0 { merged.steps = record.steps }
                merged.appleHealth.merge(record.appleHealth) { _, newer in newer }
                if !record.appleHealthProfile.isEmpty { merged.appleHealthProfile = record.appleHealthProfile }
                if !record.appleHealthMedications.isEmpty { merged.appleHealthMedications = record.appleHealthMedications }
            }
            merged.fromAppleHealth = cards.isEmpty
            return merged
        }
        .sorted { $0.date > $1.date }
    }

    /// The check-in as the quick entry's form holds it (Chronicles' field names): only what has been answered.
    public var formFields: [String: JSONValue] {
        var fields: [String: JSONValue] = [:]
        if water > 0 { fields["waterGlasses"] = .number(Double(water)) }
        if sleepHours > 0 { fields["sleepHours"] = .number(sleepHours) }
        if mood > 0 { fields["moodScore"] = .number(Double(mood)) }
        if sleepQuality > 0 { fields["sleepQuality"] = .number(Double(sleepQuality)) }
        if stress > 0 { fields["stress"] = .number(Double(stress)) }
        if workDay > 0 { fields["workDay"] = .number(Double(workDay)) }
        if social > 0 { fields["social"] = .number(Double(social)) }
        if procrastination > 0 { fields["procrastination"] = .number(Double(procrastination)) }
        if let eating, !eating.isEmpty { fields["eating"] = .string(eating) }
        if let wokeAtNight { fields["wokeAtNight"] = .bool(wokeAtNight) }
        if let dreamed { fields["dreamed"] = .bool(dreamed) }
        if let flowIntensity, !flowIntensity.isEmpty { fields["flowIntensity"] = .string(flowIntensity) }
        return fields
    }

    static let moods = ["Very low", "Low", "Okay", "Good", "Great"]
    static let quality = ["Poor", "Fair", "OK", "Good", "Great"]
    static let rested = ["Not at all", "A little", "Somewhat", "Mostly", "Fully"]
    static let stressWords = ["Very low", "Low", "Moderate", "High", "Very high"]
    static let procrastinationWords = ["Not at all", "A little", "Some", "A lot", "All day"]

    /// What's filled in, in words ("mood Good; slept 7h, rested Mostly; water 3 of 8 …").
    public var line: String {
        func word(_ score: Int, _ words: [String]) -> String? { (1...5).contains(score) ? words[score - 1] : nil }
        var summaryParts: [String] = []
        if let moodWord = word(mood, Self.moods) { summaryParts.append("mood \(moodWord)") }
        if sleepHours > 0 { summaryParts.append("slept \(sleepHours.formatted())h") }
        if let restedWord = word(sleepQuality, Self.rested) { summaryParts.append("felt rested: \(restedWord)") }
        summaryParts.append("water \(water) of \(waterGoal) glasses")
        if let stressWord = word(stress, Self.stressWords) { summaryParts.append("stress \(stressWord)") }
        if let workDayWord = word(workDay, Self.quality) { summaryParts.append("work day \(workDayWord)") }
        if let socialWord = word(social, Self.quality) { summaryParts.append("social time \(socialWord)") }
        if let procrastinationWord = word(procrastination, Self.procrastinationWords) { summaryParts.append("procrastinated \(procrastinationWord)") }
        if let eatingRating = eating { summaryParts.append("ate \(eatingRating.replacingOccurrences(of: "_", with: " "))") }
        if let woke = wokeAtNight { summaryParts.append(woke ? "woke in the night" : "slept through") }
        if let didDream = dreamed { summaryParts.append(didDream ? "remembers dreaming" : "no dreams remembered") }
        return summaryParts.joined(separator: "; ")
    }
}

public struct ChroniclesSnapshot: Codable, Equatable, Sendable {
    public var exportedAt: Date
    public var displayName: String?
    public var timeZone: String?
    public var tasks: [PlanTask] = []
    public var goals: [Goal] = []
    public var milestones: [Milestone] = []
    public var calendar: [CalendarItem] = []
    public var habits: [Habit] = []
    public var medications: [Medication] = []
    /// The last 60 days only.
    public var doseLogs: [DoseLog] = []
    public var priorities: PriorityList?
    public var vision = Vision(overall: nil, areas: [])
    public var bills: [BillSchedule] = []
    /// Topic id → name, for the "never mention" picker and journal topics.
    public var topics: [String: String] = [:]
    /// Each topic's icon as Chronicles names it ("brain", "book"…), when it has one.
    public var topicIcons: [String: String]? = nil
    /// Each topic's own fields (Chronicles: Topics → a topic → Fields), by topic id, for the quick entry.
    public var topicFields: [String: [TopicField]]? = nil
    /// The categories across the training plans, for a routine's or exercise's Training row.
    public var trainingCategories: [String]? = nil
    /// Wellness check-ins from the last week: the numbers and choices only (never the notes).
    public var wellness: [WellnessDay] = []
    /// From the Allergy topic: what they're allergic to, as they wrote it ("Eggs", "Coffee").
    /// Optional so a snapshot saved before this was read still opens.
    public var allergyList: [String]?
    public var allergies: [String] { allergyList ?? [] }
    /// Today's wins, and every active shopping list, newest first (optional, so older saved snapshots still open).
    public var wins: WinsList?
    public var shoppingLists: [ShoppingList]?
    /// The meals planned in their weekly menus (Kitchen → Menu Plan), by day (YYYY-MM-DD).
    public var menuDays: [String: [PlannedMeal]]?
    /// Exercise routines, and the sessions logged from them in the last week (link key → entry id).
    public var routines: [Routine]?
    /// Their Media journal: books, movies, TV and music, with their notes.
    public var media: [MediaItem]?
    /// Their recipes, by name only (optional, so older saved snapshots still open).
    public var recipes: [RecipeRef]?
    public var routineSessions: [String: String]?
    /// The task types they've added in Chronicles (the built-in two aren't listed). Optional for older snapshots.
    public var customTaskTypes: [String]?
    /// Every task type to offer: Chronicles' built-in ones, then theirs.
    public var taskTypes: [String] {
        var types: [String] = []
        for typeName in ["Regular task", "Small victory"] + (customTaskTypes ?? []) {
            let clean = typeName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !clean.isEmpty, !types.contains(where: { $0.lowercased() == clean.lowercased() }) { types.append(clean) }
        }
        return types
    }

    public init(exportedAt: Date) { self.exportedAt = exportedAt }
}
