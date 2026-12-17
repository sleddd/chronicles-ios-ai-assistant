import Foundation

/// The Health tab's reading of the entries Smith holds, as Chronicles' Health pages read them
/// (client/src/utils/foodLog.ts, symptomHistory.ts, exerciseHistory.ts, medHistory.ts,
/// healthReport.ts). Pure: the screen gives it the entries, the topics and today.
public enum HealthLibrary {
    /// The entries of one built-in kind.
    static func entries(_ all: [LiveEntry], topics: [Int: String], kind: EntryKind) -> [LiveEntry] {
        all.filter { ExportParser.topicNumber($0.metadata).flatMap { topics[$0] }.map { EntryKind.of(topicName: $0) == kind } ?? false }
    }

    static func fields(_ entry: LiveEntry) -> JSONValue { entry.metadata["_customFields"] ?? [:] }
    static func text(_ entry: LiveEntry) -> String { ExportParser.plainText(fromHTML: entry.content) }
    static func firstLine(_ entry: LiveEntry) -> String { text(entry).split(separator: "\n").first.map(String.init) ?? "" }
    static func string(_ value: JSONValue?) -> String { value.map(TopicFields.displayText)?.trimmingCharacters(in: .whitespaces) ?? "" }
    /// A field's number: finite only, held to a sane size ("1,250" is 1250, "1,5" is 1.5;
    /// "nan", "inf" and "1e400" are no number at all).
    static func number(_ value: JSONValue?) -> Double? {
        if case .number(let typedNumber)? = value { return SafeNumber.clamped(typedNumber) }
        return SafeNumber.parse(string(value))
    }

    /// The top of the 1–10 severity scale.
    static let maxSeverity = 10

    /// A field's number as a whole number, or nil.
    static func wholeNumber(_ value: JSONValue?) -> Int? { number(value).flatMap { Int(safelyRounding: $0) } }

    /// An entry's day: its own date field when it's a real day, else the local day it was made.
    static func day(_ entry: LiveEntry, field: String, timeZone: TimeZone = .current) -> String {
        let given = string(fields(entry)[field])
        if Day.isValid(given) { return given }
        if let madeDay = Day.localDay(fromISO: entry.createdAt, in: timeZone) { return madeDay }
        return String(entry.createdAt.prefix(Day.keyLength))
    }

    // MARK: meals

    public struct Nutrient: Equatable, Sendable {
        public let key: String
        public let label: String
        public let unit: String
        /// Chronicles' default goal (Vitamin D 15, B12 2.4, C 75), nil for none.
        public let goal: Double?
    }

    public static let nutrients = [
        Nutrient(key: "calories", label: "Calories", unit: "kcal", goal: nil),
        Nutrient(key: "protein", label: "Protein", unit: "g", goal: nil), Nutrient(key: "carbs", label: "Carbs", unit: "g", goal: nil),
        Nutrient(key: "fat", label: "Fat", unit: "g", goal: nil), Nutrient(key: "iron", label: "Iron", unit: "mg", goal: nil),
        Nutrient(key: "vitaminD", label: "Vitamin D", unit: "mcg", goal: 15), Nutrient(key: "vitaminB12", label: "Vitamin B12", unit: "mcg", goal: 2.4),
        Nutrient(key: "vitaminC", label: "Vitamin C", unit: "mg", goal: 75),
    ]

    public struct FoodRow: Identifiable, Equatable, Sendable {
        public let id: Int
        public let day: String
        public let time: String
        public let item: String
        /// "Breakfast"…"Medication", else "Food".
        public let meal: String
        public let mealType: String
        public let notes: String
        /// By nutrient key; nil when not given.
        public let values: [String: Double]
        /// Nutrient keys whose value the AI estimated (shown in grey italics).
        public let estimated: Set<String>
    }

    static let mealLabels = ["breakfast": "Breakfast", "lunch": "Lunch", "dinner": "Dinner", "snack": "Snack",
                             "supplement": "Supplement", "medication": "Medication"]

    /// Every meal logged, by day and time (foodRowsFrom).
    public static func foodRows(_ all: [LiveEntry], topics: [Int: String]) -> [FoodRow] {
        entries(all, topics: topics, kind: .food).map { entry in
            let fields = fields(entry)
            var values: [String: Double] = [:], estimated = Set<String>()
            for nutrient in nutrients {
                if let value = number(fields[nutrient.key]) { values[nutrient.key] = value }
                let source = fields["nutrientSource"]?[nutrient.key]?.string ?? (nutrient.key == "calories" ? fields["caloriesSource"]?.string : nil)
                if source == "ai" { estimated.insert(nutrient.key) }
            }
            let mealType = string(fields["mealType"])
            let item = text(entry).replacingOccurrences(of: "\n", with: " ")
            let time = string(fields["consumedTime"])
            return FoodRow(id: entry.id, day: day(entry, field: "consumedDate"),
                           time: time.isEmpty ? String(entry.createdAt.dropFirst(11).prefix(5)) : time,
                           item: item.isEmpty ? (string(fields["mealDescription"]).isEmpty ? "Food" : string(fields["mealDescription"])) : item,
                           meal: mealLabels[mealType] ?? "Food", mealType: mealType, notes: string(fields["notes"]),
                           values: values, estimated: estimated)
        }
        .sorted { ($0.day, $0.time) < ($1.day, $1.time) }
    }

    /// One day's totals by nutrient (only nutrients something gave a value for).
    public static func totals(_ rows: [FoodRow]) -> [String: Double] {
        var totals: [String: Double] = [:]
        for row in rows { for (key, value) in row.values { totals[key, default: 0] += value } }
        return totals
    }

    /// Whether a day reached a nutrient's goal.
    public static func goalMet(_ nutrient: Nutrient, total: Double?) -> Bool {
        guard let goal = nutrient.goal, let total else { return false }
        return total >= goal
    }

    /// "1,840", "12.5", "0.25": whole calories, else one decimal (two under one).
    public static func format(_ value: Double, key: String) -> String {
        if key == "calories" { return String(Int(safelyRounding: value) ?? 0) }
        let decimals = value < 1 ? 2 : 1
        let text = String(format: "%.\(decimals)f", value)
        return text.contains(".") ? text.replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) : text
    }

    /// Each day's totals over the last `days` days, newest first (only days with something logged).
    public static func dailyTotals(_ rows: [FoodRow], days: Int, today: String) -> [(day: String, totals: [String: Double], took: String)] {
        let start = Day.addDays(today, -(days - 1))
        let byDay = Dictionary(grouping: rows.filter { $0.day >= start && $0.day <= today }, by: \.day)
        return byDay.keys.sorted(by: >).map { day in
            let dayRows = byDay[day] ?? []
            // What was taken that day: supplements and medications, "Iron ×2, Vitamin D"
            let taken = dayRows.filter { $0.mealType == "supplement" || $0.mealType == "medication" }.map(\.item)
            let counted = Dictionary(taken.map { ($0, 1) }, uniquingKeysWith: +)
            let took = taken.reduce(into: [String]()) { names, name in if !names.contains(name) { names.append(name) } }
                .map { counted[$0, default: 1] > 1 ? "\($0) ×\(counted[$0]!)" : $0 }.joined(separator: ", ")
            return (day, totals(dayRows), took)
        }
    }

    // MARK: symptoms

    public struct SymptomEvent: Equatable, Sendable {
        public let entryID: Int
        public let name: String
        public let day: String
        public let time: String
        public let severity: Int?
        public let minutes: Int?
    }

    public struct SymptomRow: Identifiable, Equatable, Sendable {
        public var id: String { name.lowercased() }
        public let name: String
        public let times: Int
        public let days: Int
        public let average: Double?
        public let worst: Int?
        public let last: String
        /// "Usually moderate · often with Fatigue"
        public let detail: String
        public let events: [SymptomEvent]
    }

    /// One event per symptom an entry names ("Headache, Nausea" is two) (symptomEventsFrom).
    public static func symptomEvents(_ all: [LiveEntry], topics: [Int: String]) -> [SymptomEvent] {
        entries(all, topics: topics, kind: .symptom).flatMap { entry -> [SymptomEvent] in
            let fields = fields(entry)
            let named = string(fields["symptomName"]).isEmpty ? firstLine(entry) : string(fields["symptomName"])
            let severity = wholeNumber(fields["severity"]).flatMap { rated in rated >= 1 ? min(maxSeverity, rated) : nil }
            return named.split(whereSeparator: { $0 == "," || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                .map { SymptomEvent(entryID: entry.id, name: $0, day: day(entry, field: "occurredDate"), time: string(fields["occurredTime"]),
                                    severity: severity, minutes: number(fields["duration"]).flatMap { Int(safelyRounding: $0.rounded(.towardZero)) }) }
        }
    }

    /// The symptoms in a period, each with how often, on how many days, how bad on average and at
    /// worst, and when last (buildSymptomHistory). Most often first.
    public static func symptomHistory(_ events: [SymptomEvent], from start: String, to end: String, search: String = "") -> [SymptomRow] {
        let inRange = events.filter { $0.day >= start && $0.day <= end }
        let byName = Dictionary(grouping: inRange, by: { $0.name.lowercased() })
        let byEntry = Dictionary(grouping: inRange, by: \.entryID)
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return byName.values.compactMap { group -> SymptomRow? in
            let name = group[0].name
            let rated = group.compactMap(\.severity)
            let average = rated.isEmpty ? nil : (Double(rated.reduce(0, +)) / Double(rated.count) * 10).rounded() / 10
            // The symptom most often logged in the same entries
            var partners: [String: Int] = [:]
            for event in group { for other in byEntry[event.entryID] ?? [] where other.name.lowercased() != name.lowercased() { partners[other.name, default: 0] += 1 } }
            let partner = partners.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
            let detail = [average.map { "Usually \(KindForms.severityWord(Int($0.rounded())).lowercased())" }, partner.map { "often with \($0)" }]
                .compactMap { $0 }.joined(separator: " · ")
            let row = SymptomRow(name: name, times: group.count, days: Set(group.map(\.day)).count, average: average, worst: rated.max(),
                                 last: group.map(\.day).max() ?? "", detail: detail,
                                 events: group.sorted { ($0.day, $0.time) > ($1.day, $1.time) })
            guard !words.isEmpty else { return row }
            let haystack = "\(row.name) \(row.detail)".lowercased()
            return words.allSatisfy(haystack.contains) ? row : nil
        }
        .sorted { $0.times != $1.times ? $0.times > $1.times : ($0.average ?? 0) != ($1.average ?? 0) ? ($0.average ?? 0) > ($1.average ?? 0) : $0.name < $1.name }
    }

    // MARK: exercise

    public struct ExerciseSession: Equatable, Sendable {
        public let entryID: Int
        public let name: String
        public let activity: String
        public let day: String
        public let time: String
        public let minutes: Double
        public let miles: Double
    }

    public struct ExerciseRow: Identifiable, Equatable, Sendable {
        public var id: String { name.lowercased() }
        public let name: String
        public let detail: String
        public let sessions: Int
        public let days: Int
        public let minutes: Double
        public let miles: Double
        public let last: String
        public let list: [ExerciseSession]
    }

    /// Every exercise session (sessionsFrom): a routine's by its name, the rest by their activity.
    public static func exerciseSessions(_ all: [LiveEntry], topics: [Int: String]) -> [ExerciseSession] {
        entries(all, topics: topics, kind: .exercise).map { entry in
            let fields = fields(entry)
            let type = string(fields["exerciseType"])
            let activity = KindForms.exerciseTypes.first { $0.value == type }?.label ?? (type.isEmpty ? "Exercise" : type)
            let fromRoutine = entry.metadata["_routineLink"]?.string != nil
            let title = firstLine(entry).components(separatedBy: " · ").first ?? ""
            let distance = number(fields["distance"]) ?? 0
            return ExerciseSession(entryID: entry.id, name: fromRoutine && !title.isEmpty ? title : activity, activity: activity,
                                   day: day(entry, field: "performedDate"), time: string(fields["performedTime"]),
                                   minutes: number(fields["duration"]) ?? 0,
                                   miles: fields["distanceUnit"]?.string == "km" ? distance / 1.609344 : distance)
        }
    }

    /// Each exercise in a period: sessions, days, time and distance, most done first (buildExerciseHistory).
    public static func exerciseHistory(_ sessions: [ExerciseSession], from start: String, to end: String, search: String = "") -> [ExerciseRow] {
        let inRange = sessions.filter { $0.day >= start && $0.day <= end }
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return Dictionary(grouping: inRange, by: { $0.name.lowercased() }).values.compactMap { group -> ExerciseRow? in
            let activities = Dictionary(group.map { ($0.activity, 1) }, uniquingKeysWith: +)
            let common = activities.max { $0.value < $1.value }?.key ?? ""
            let row = ExerciseRow(name: group[0].name, detail: common == group[0].name ? "" : common, sessions: group.count,
                                  days: Set(group.map(\.day)).count, minutes: group.map(\.minutes).reduce(0, +),
                                  miles: group.map(\.miles).reduce(0, +), last: group.map(\.day).max() ?? "",
                                  list: group.sorted { ($0.day, $0.time) > ($1.day, $1.time) })
            guard !words.isEmpty else { return row }
            return words.allSatisfy("\(row.name) \(row.detail)".lowercased().contains) ? row : nil
        }
        .sorted { $0.sessions != $1.sessions ? $0.sessions > $1.sessions : $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.name < $1.name }
    }

    /// "18 h 30", "45 min"
    public static func duration(_ minutes: Double) -> String {
        let whole = Int(safelyRounding: minutes) ?? 0
        return whole >= 60 ? "\(whole / 60) h" + (whole % 60 == 0 ? "" : " \(whole % 60)") : "\(whole) min"
    }

    // MARK: medications and allergies

    public struct Listed: Identifiable, Equatable, Sendable {
        public let id: Int
        public let title: String
        /// Dosage · how often · Active, or severity · allergen · reaction.
        public let details: [String]
        public let created: Date
    }

    static let frequencyWords = ["once_daily": "Once daily", "twice_daily": "Twice daily", "three_daily": "Three times daily",
                                 "three_times_daily": "Three times daily", "weekly": "Weekly", "as_needed": "As needed", "custom": "Custom"]

    /// The medications, newest first, each with its dose, how often and whether it's taken now.
    public static func medications(_ all: [LiveEntry], topics: [Int: String]) -> [Listed] {
        entries(all, topics: topics, kind: .medication).map { entry in
            let fields = fields(entry)
            let name = string(fields["medicationName"]).isEmpty ? firstLine(entry) : string(fields["medicationName"])
            let frequency = string(fields["frequency"])
            return Listed(id: entry.id, title: name.isEmpty ? "Untitled" : name,
                          details: [string(fields["dosage"]), frequencyWords[frequency] ?? frequency,
                                    fields["isActive"]?.bool == false ? "Not taking now" : "Taking"].filter { !$0.isEmpty },
                          created: ExportParser.parseISO(entry.createdAt) ?? .distantPast)
        }
        .sorted { $0.created > $1.created }
    }

    /// The allergies, newest first, each with its severity and reaction.
    public static func allergies(_ all: [LiveEntry], topics: [Int: String]) -> [Listed] {
        entries(all, topics: topics, kind: .allergy).map { entry in
            let fields = fields(entry)
            let name = string(fields["allergen"]).isEmpty ? firstLine(entry) : string(fields["allergen"])
            return Listed(id: entry.id, title: name.isEmpty ? "Untitled" : name,
                          details: [severityText(fields["severity"]), string(fields["reaction"])].filter { !$0.isEmpty },
                          created: ExportParser.parseISO(entry.createdAt) ?? .distantPast)
        }
        .sorted { $0.created > $1.created }
    }

    /// The conditions they've added, newest first, each with its status and since when.
    public static func conditions(_ all: [LiveEntry], topics: [Int: String]) -> [Listed] {
        entries(all, topics: topics, kind: .condition).map { entry in
            let fields = fields(entry)
            let name = string(fields["conditionName"]).isEmpty ? firstLine(entry) : string(fields["conditionName"])
            let status = KindForms.conditionStatuses.first { $0.value == string(fields["status"]) }?.label ?? ""
            let since = string(fields["since"])
            return Listed(id: entry.id, title: name.isEmpty ? "Untitled" : name,
                          details: [status, since.isEmpty ? "" : "Since \(since)", string(fields["notes"])].filter { !$0.isEmpty },
                          created: ExportParser.parseISO(entry.createdAt) ?? .distantPast)
        }
        .sorted { $0.created > $1.created }
    }

    /// The medical changes they've noted (the Changes topic: "Cut out dairy", "Started physio"), newest first.
    public static func changes(_ all: [LiveEntry], topics: [Int: String]) -> [Listed] {
        entries(all, topics: topics, kind: .change).map { entry in
            let fields = fields(entry)
            let name = string(fields["changeWhat"]).isEmpty ? firstLine(entry) : string(fields["changeWhat"])
            return Listed(id: entry.id, title: name.isEmpty ? "Untitled" : name,
                          details: [string(fields["changeDate"]), string(fields["notes"])].filter { !$0.isEmpty },
                          created: ExportParser.parseISO(entry.createdAt) ?? .distantPast)
        }
        .sorted { $0.created > $1.created }
    }

    // MARK: medication history

    public struct MedRow: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let dosage: String
        public let taken: Int
        public let skipped: Int
        public let days: Int
        public let lastTaken: String?
        /// Newest first: day, time, and whether it was taken.
        public let doses: [(day: String, time: String, taken: Bool)]

        public static func == (left: MedRow, right: MedRow) -> Bool {
            left.id == right.id && left.taken == right.taken && left.skipped == right.skipped && left.days == right.days && left.lastTaken == right.lastTaken
        }
    }

    /// Doses taken and skipped in a period, by medication, most taken first (buildMedHistory).
    public static func medicationHistory(_ doses: [DoseLog], medications: [Listed], all: [LiveEntry], from start: String, to end: String) -> [MedRow] {
        let inRange = doses.filter { $0.date >= start && $0.date <= end && ($0.status == "taken" || $0.status == "skipped") }
        return Dictionary(grouping: inRange, by: \.medicationID).map { id, group in
            let known = medications.first { String($0.id) == id }
            let entry = all.first { String($0.id) == id }
            let taken = group.filter { $0.status == "taken" }
            return MedRow(id: id, name: known?.title ?? "Deleted medication", dosage: entry.map { string(fields($0)["dosage"]) } ?? "",
                          taken: taken.count, skipped: group.count - taken.count, days: Set(taken.map(\.date)).count,
                          lastTaken: taken.map(\.date).max(),
                          doses: group.sorted { ($0.date, $0.scheduledTime) > ($1.date, $1.scheduledTime) }.map { ($0.date, $0.scheduledTime, $0.status == "taken") })
        }
        .sorted { $0.taken != $1.taken ? $0.taken > $1.taken : $0.name < $1.name }
    }

    // MARK: report

    /// A day's wellness check-in answers.
    public struct CheckIn: Equatable, Sendable {
        public let day: String
        public let mood: Int?
        public let sleepHours: Double?
        public let stress: Int?
        public let social: Int?
    }

    static func rating(_ value: JSONValue?) -> Int? {
        number(value).flatMap { Int(safelyRounding: $0.rounded(.towardZero)) }.flatMap { (1...5).contains($0) ? $0 : nil }
    }

    /// An allergy's severity as "7/10", or "" when it has none.
    static func severityText(_ value: JSONValue?) -> String {
        number(value).flatMap { Int(safelyRounding: $0.rounded(.towardZero)) }.map { "\($0)/10" } ?? ""
    }

    /// The wellness check-ins (one entry a day, `_widgetType` wellness-checkin).
    public static func checkIns(_ all: [LiveEntry]) -> [CheckIn] {
        all.filter { $0.metadata["_widgetType"]?.string == "wellness-checkin" }.map { entry in
            let fields = fields(entry)
            let sleep = number(fields["sleepHours"]).flatMap { $0 > 0 ? $0 : nil }
            return CheckIn(day: day(entry, field: "date"), mood: rating(fields["moodScore"]), sleepHours: sleep,
                           stress: rating(fields["stress"]), social: rating(fields["social"]))
        }
    }

    public struct Report: Equatable, Sendable {
        /// Days with a check-in or a symptom, of the days in the period so far.
        public let loggedDays: Int
        public let periodDays: Int
        public let moodWord: String?
        public let sleepAverage: Double?
        public let exerciseMinutesPerDay: Double?
        public let stressWord: String?
        public let socialWord: String?
        /// Each symptom: on how many days, and its usual band (mild / moderate / severe).
        public let symptoms: [(name: String, days: Int, usual: String)]

        public static func == (left: Report, right: Report) -> Bool {
            left.loggedDays == right.loggedDays && left.periodDays == right.periodDays && left.moodWord == right.moodWord
                && left.sleepAverage == right.sleepAverage && left.exerciseMinutesPerDay == right.exerciseMinutesPerDay
                && left.symptoms.map(\.name) == right.symptoms.map(\.name)
        }
    }

    static let moodWords = WellnessDay.moods
    static let stressWords = WellnessDay.stressWords
    static let qualityWords = ["Very poor", "Poor", "Okay", "Good", "Very good"]

    static func word(_ values: [Int], _ words: [String]) -> String? {
        guard !values.isEmpty else { return nil }
        let mean = Double(values.reduce(0, +)) / Double(values.count)
        return words[max(0, min(4, Int(mean.rounded()) - 1))]
    }

    /// The report for a period: how many days were logged, the usual mood, sleep, exercise, stress
    /// and social time over the logged days, and each symptom's days and usual severity.
    public static func report(checkIns: [CheckIn], symptoms: [SymptomEvent], sessions: [ExerciseSession], from start: String, to end: String, today: String) -> Report {
        let last = min(end, today)
        let days = checkIns.filter { $0.day >= start && $0.day <= last }
        let symptomEvents = symptoms.filter { $0.day >= start && $0.day <= last }
        let logged = Set(days.map(\.day)).union(symptomEvents.map(\.day))
        var periodDays = 0
        var cursor = start
        while cursor <= last, periodDays < 4000 { periodDays += 1; cursor = Day.addDays(cursor, 1) }
        let sleeps = days.compactMap(\.sleepHours)
        let exercised = sessions.filter { $0.day >= start && $0.day <= last }.map(\.minutes).reduce(0, +)
        let bySymptom = Dictionary(grouping: symptomEvents, by: { $0.name.lowercased() }).values.map { group -> (name: String, days: Int, usual: String) in
            let rated = group.compactMap(\.severity)
            let mean = rated.isEmpty ? 5 : Int((Double(rated.reduce(0, +)) / Double(rated.count)).rounded())
            return (group[0].name, Set(group.map(\.day)).count, mean <= 3 ? "Mild" : mean <= 6 ? "Moderate" : "Severe")
        }
        .sorted { $0.days != $1.days ? $0.days > $1.days : $0.name < $1.name }
        return Report(loggedDays: logged.count, periodDays: periodDays,
                      moodWord: word(days.compactMap(\.mood), moodWords),
                      sleepAverage: sleeps.isEmpty ? nil : (sleeps.reduce(0, +) / Double(sleeps.count) * 10).rounded() / 10,
                      exerciseMinutesPerDay: logged.isEmpty ? nil : (exercised / Double(max(1, logged.count))).rounded(),
                      stressWord: word(days.compactMap(\.stress), stressWords), socialWord: word(days.compactMap(\.social), qualityWords),
                      symptoms: bySymptom)
    }

    // MARK: periods

    public enum Period: String, CaseIterable, Sendable {
        case thisMonth, lastMonth, threeMonths, thisYear
        public var title: String {
            switch self { case .thisMonth: "This month"; case .lastMonth: "Last month"; case .threeMonths: "3 months"; case .thisYear: "This year" }
        }

        /// Its first and last day (medPeriodRange).
        public func range(today: String) -> (start: String, end: String) {
            let year = today.prefix(4), month = Int(today.dropFirst(5).prefix(2)) ?? 1
            func monthStart(_ yearValue: Int, _ monthValue: Int) -> String {
                var year = yearValue, month = monthValue
                while month < 1 { month += 12; year -= 1 }
                return String(format: "%04d-%02d-01", year, month)
            }
            let yearNumber = Int(year) ?? 2026
            let thisStart = monthStart(yearNumber, month)
            let nextStart = monthStart(yearNumber + (month == 12 ? 1 : 0), month == 12 ? 1 : month + 1)
            switch self {
            case .thisMonth: return (thisStart, Day.addDays(nextStart, -1))
            case .lastMonth: return (monthStart(yearNumber, month - 1), Day.addDays(thisStart, -1))
            case .threeMonths: return (monthStart(yearNumber, month - 2), Day.addDays(nextStart, -1))
            case .thisYear: return ("\(year)-01-01", "\(year)-12-31")
            }
        }
    }

    // MARK: more of Chronicles' figures

    /// Protein, carbs and fat as shares of their calories (4, 4 and 9 kcal a gram); nil with none logged.
    public static func macroShares(_ totals: [String: Double]) -> [(key: String, label: String, grams: Double, percent: Int)]? {
        let parts = [("protein", "Protein", 4.0), ("carbs", "Carbs", 4.0), ("fat", "Fat", 9.0)].map { key, label, perGram in
            (key: key, label: label, grams: totals[key] ?? 0, kcal: (totals[key] ?? 0) * perGram)
        }
        let all = parts.map(\.kcal).reduce(0, +)
        guard all > 0 else { return nil }
        return parts.map { (key: $0.key, label: $0.label, grams: $0.grams, percent: Int(($0.kcal / all * 100).rounded())) }
    }

    /// Mood (1–5) by day across a period, the days with an answer only.
    public static func moodSeries(_ checkIns: [CheckIn], from start: String, to end: String) -> [(day: String, mood: Int)] {
        checkIns.filter { $0.day >= start && $0.day <= end }.compactMap { checkIn in checkIn.mood.map { (checkIn.day, $0) } }
            .sorted { $0.day < $1.day }
    }

    /// A tile's two lines: today's answer and the last seven days'.
    public struct TileLines: Equatable, Sendable {
        public let today: String
        public let week: String
    }

    /// Today and the last seven days for each report tile (mood, sleep, social time, exercise, stress).
    public static func tileLines(checkIns: [CheckIn], sessions: [ExerciseSession], today: String) -> [String: TileLines] {
        let weekStart = Day.addDays(today, -6)
        let todays = checkIns.first { $0.day == today }
        let week = checkIns.filter { $0.day >= weekStart && $0.day <= today }
        func average(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        let todayMinutes = sessions.filter { $0.day == today }.map(\.minutes).reduce(0, +)
        let weekMinutes = sessions.filter { $0.day >= weekStart && $0.day <= today }.map(\.minutes).reduce(0, +)
        return [
            "mood": .init(today: todays?.mood.map { moodWords[$0 - 1] } ?? "—", week: word(week.compactMap(\.mood), moodWords) ?? "—"),
            "sleep": .init(today: todays?.sleepHours.map { "\(format($0, key: "sleep")) h" } ?? "—",
                           week: average(week.compactMap(\.sleepHours)).map { "\(format(($0 * 2).rounded() / 2, key: "sleep")) h" } ?? "—"),
            "social": .init(today: todays?.social.map { qualityWords[$0 - 1] } ?? "—", week: word(week.compactMap(\.social), qualityWords) ?? "—"),
            "exercise": .init(today: "\(Int(todayMinutes)) min", week: "\(Int((weekMinutes / 7).rounded())) min/day"),
            "stress": .init(today: todays?.stress.map { stressWords[$0 - 1] } ?? "—", week: word(week.compactMap(\.stress), stressWords) ?? "—"),
        ]
    }

    /// The share of the way a tile's value is to its scale (mood, social, stress out of 5; sleep of 8 h; exercise of 30 min).
    public static func tileFill(_ key: String, checkIns: [CheckIn], report: Report) -> Double {
        switch key {
        case "sleep": return min(1, (report.sleepAverage ?? 0) / 8)
        case "exercise": return min(1, (report.exerciseMinutesPerDay ?? 0) / 30)
        default:
            let values: [Int] = key == "mood" ? checkIns.compactMap(\.mood) : key == "social" ? checkIns.compactMap(\.social) : checkIns.compactMap(\.stress)
            guard !values.isEmpty else { return 0 }
            return Double(values.reduce(0, +)) / Double(values.count) / 5
        }
    }

    /// One symptom across the last 30 days: a mark for each day (0 none or unlogged, 1 mild,
    /// 2 moderate, 3 severe), how many days, and its usual band.
    public struct GlanceRow: Identifiable, Equatable, Sendable {
        public var id: String { name.lowercased() }
        public let name: String
        public let marks: [Int]
        public let days: Int
        public let usual: String
    }

    public static func glance(_ events: [SymptomEvent], today: String) -> [GlanceRow] {
        let start = Day.addDays(today, -29)
        let days = (0..<30).map { Day.addDays(start, $0) }
        let recent = events.filter { $0.day >= start && $0.day <= today }
        func band(_ severity: Int) -> Int { severity <= 3 ? 1 : severity <= 6 ? 2 : 3 }
        return Dictionary(grouping: recent, by: { $0.name.lowercased() }).values.map { group in
            let worst = Dictionary(group.map { ($0.day, $0.severity ?? 5) }, uniquingKeysWith: max)
            let rated = group.map { $0.severity ?? 5 }
            let mean = Int((Double(rated.reduce(0, +)) / Double(rated.count)).rounded())
            return GlanceRow(name: group[0].name, marks: days.map { worst[$0].map(band) ?? 0 }, days: worst.count,
                             usual: ["", "Mild", "Moderate", "Severe"][band(mean)])
        }
        .sorted { $0.days != $1.days ? $0.days > $1.days : $0.name < $1.name }
    }

    /// Sessions, minutes and times a week over a period (exerciseReport's figures).
    public static func exerciseFigures(_ sessions: [ExerciseSession], from start: String, to end: String, today: String) -> (sessions: Int, minutes: Int, perWeek: Double) {
        let last = min(end, today)
        let inRange = sessions.filter { $0.day >= start && $0.day <= last }
        var dayCount = 0, cursor = start
        while cursor <= last, dayCount < 4000 { dayCount += 1; cursor = Day.addDays(cursor, 1) }
        let perWeek = dayCount == 0 ? 0 : (Double(Set(inRange.map(\.day)).count) / (Double(dayCount) / 7) * 10).rounded() / 10
        return (inRange.count, Int(inRange.map(\.minutes).reduce(0, +)), perWeek)
    }

    /// "Every day", "Weekdays", "Weekends", or "Mon, Wed, Fri" (describeDays).
    public static func describeDays(_ days: [Int]) -> String {
        let weekdaySet = Set(Weekdays.valid(days))
        if weekdaySet.isEmpty || weekdaySet.count == 7 { return "Every day" }
        if weekdaySet == [1, 2, 3, 4, 5] { return "Weekdays" }
        if weekdaySet == [0, 6] { return "Weekends" }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return weekdaySet.sorted().map { names[$0] }.joined(separator: ", ")
    }
}
