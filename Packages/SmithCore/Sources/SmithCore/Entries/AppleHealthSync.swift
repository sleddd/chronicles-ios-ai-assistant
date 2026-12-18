import Foundation

/// What Apple Health has, put into Chronicles' terms, and the rules for bringing it in. Pure: the
/// app reads HealthKit (iPhone and iPad only) and hands the figures here; what comes back is
/// written to Chronicles. Apple Health is only read, never written.
///
/// - Each day's figures (sleep, water, steps and every other type they share, their details and
///   Apple Health's medication list) go into a day record of Apple Health's own
///   (`WellnessDay.appleHealthWidget`, in the Apple Health topic), one a day. The wellness card is
///   never touched: only they and Sam, in a conversation, change it. Wherever a day is read, the
///   card's own figures stand and Apple's fill in what the card doesn't have.
/// - Workouts become Exercise entries, each once (tagged `_appleHealthID`).
/// - Doses taken or skipped in Apple Health tick the matching medication in Chronicles.
public enum AppleHealthSync {

    /// One day's figures from Apple Health. Sleep is the night that ended that morning, as the
    /// check-in's "hours slept" is.
    public struct DayFigures: Equatable, Sendable {
        public let day: String
        public var sleepHours: Double?
        public var waterMilliliters: Double?
        public var steps: Double?
        /// Every other figure for the day, by label, with its unit ("Resting heart rate": "58 bpm").
        public var metrics: [String: String]
        /// Their details (age, sex, blood type…) and Apple Health's medication list: put on today's record.
        public var profile: [String: String]
        public var medications: [String]
        public init(day: String, sleepHours: Double? = nil, waterMilliliters: Double? = nil, steps: Double? = nil,
                    metrics: [String: String] = [:], profile: [String: String] = [:], medications: [String] = []) {
            self.day = day; self.sleepHours = sleepHours; self.waterMilliliters = waterMilliliters; self.steps = steps
            self.metrics = metrics; self.profile = profile; self.medications = medications
        }
    }

    /// A glass, as Chronicles counts water: 8 US fluid ounces.
    public static let glassMilliliters = 236.588
    /// The check-in's hours slept: half hours, up to 12.
    public static let maxSleepHours = 12.0
    public static let maxGlasses = 20.0

    /// Apple's figures in the check-in's terms: sleep to the half hour, water in whole glasses, steps whole.
    public static func checkInValues(_ figures: DayFigures) -> [String: Double] {
        var values: [String: Double] = [:]
        if let sleep = figures.sleepHours, sleep > 0 { values["sleepHours"] = min(maxSleepHours, (sleep * 2).rounded() / 2) }
        if let water = figures.waterMilliliters, water > 0 { values["waterGlasses"] = min(maxGlasses, (water / glassMilliliters).rounded()) }
        if let steps = figures.steps, steps > 0 { values["steps"] = steps.rounded() }
        return values.filter { $0.value > 0 }
    }

    // MARK: the day record

    /// The day record's fields (shaped like a check-in's, so it reads the same way); nil when Apple
    /// Health has nothing for the day.
    public static func dayRecordFields(_ figures: DayFigures) -> [String: JSONValue]? {
        var fields: [String: JSONValue] = checkInValues(figures).mapValues { .number($0) }
        if !figures.metrics.isEmpty { fields[AppleHealthMetrics.field] = .object(figures.metrics.mapValues { .string($0) }) }
        let profile = figures.profile.filter { !AppleHealthMetrics.withheld.contains($0.key) }
        if !profile.isEmpty { fields[AppleHealthMetrics.profileField] = .object(profile.mapValues { .string($0) }) }
        if !figures.medications.isEmpty { fields[AppleHealthMetrics.medicationsField] = .array(figures.medications.map { .string($0) }) }
        guard !fields.isEmpty else { return nil }
        fields["date"] = .string(figures.day)
        return fields
    }

    /// The day record's text, as it reads in Chronicles: the day, then each figure on a line.
    public static func dayRecordText(_ fields: [String: JSONValue]) -> String {
        guard let day = WellnessDay(entryID: "", fields: .object(fields)) else { return "Apple Health" }
        var lines = ["Apple Health, \(day.date)"]
        if day.sleepHours > 0 { lines.append("Sleep \(day.sleepHours.formatted()) h") }
        if day.water > 0 { lines.append("Water \(day.water) glass\(day.water == 1 ? "" : "es")") }
        if day.steps > 0 { lines.append("Steps \(Int(day.steps.rounded()))") }
        lines += AppleHealthMetrics.phrases(day.appleHealth)
        if !day.appleHealthMedications.isEmpty { lines.append("Medications in Apple Health: " + day.appleHealthMedications.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    /// The day records to remove: one a day is kept (the oldest), so a day never has two.
    public static func extraDayRecords(_ records: [LiveEntry]) -> [Int] {
        let byDay = Dictionary(grouping: records.filter { $0.metadata["_widgetType"]?.string == WellnessDay.appleHealthWidget }) {
            $0.metadata["_customFields"]?["date"]?.string ?? ""
        }
        return byDay.values.flatMap { sameDay in sameDay.sorted { $0.id < $1.id }.dropFirst().map(\.id) }.sorted()
    }

    // MARK: the wellness card, given back

    /// Fields only Apple Health ever put on a wellness card (Chronicles' card has none of them).
    static let appleOnlyFields: Set<String> = ["steps", AppleHealthMetrics.field, AppleHealthMetrics.profileField, AppleHealthMetrics.medicationsField]

    /// A wellness card an earlier sync wrote on (it carries `_appleHealth`), put back as theirs:
    /// Apple's figures taken off, their own answers kept (and any from a duplicate brought over).
    public struct CardRepair: Equatable, Sendable {
        public let id: Int
        /// Their own answers brought over from a duplicate, and Apple's sleep or water taken back to 0.
        public let set: [String: JSONValue]
        /// Fields that were Apple Health's alone, taken off.
        public let clear: [String]
    }

    static func isEmpty(_ value: JSONValue?) -> Bool {
        switch value {
        case nil, .null?: return true
        case .string(let text)?: return text.trimmingCharacters(in: .whitespaces).isEmpty
        case .number(let number)?: return number == 0
        case .bool(let flag)?: return !flag
        case .array(let list)?: return list.isEmpty
        case .object(let object)?: return object.isEmpty
        }
    }

    /// What they (or Sam, in a conversation) put on a card: every answer but the day, the water goal,
    /// Apple's own fields, and a sleep or water figure that is still the one Apple brought in.
    static func theirAnswers(_ card: LiveEntry) -> [String: JSONValue] {
        let broughtIn = card.metadata["_appleHealth"]?.object ?? [:]
        return (card.metadata["_customFields"]?.object ?? [:]).filter { field, value in
            guard field != "date", field != "waterGoal", !appleOnlyFields.contains(field), !isEmpty(value) else { return false }
            if let apples = HealthLibrary.number(broughtIn[field]), HealthLibrary.number(value) == apples { return false }
            return true
        }
    }

    /// Wellness cards with nothing on them at all (no answer, no note, none of Apple's figures): the
    /// ones to remove. Every one on a day other than today; today's too when another card has
    /// something on it, else all but the oldest (the one they may be starting in Chronicles).
    public static func emptyCards(_ checkIns: [LiveEntry], today: String) -> [Int] {
        let cards = checkIns.filter { $0.metadata["_widgetType"]?.string == WellnessDay.checkInWidget }
        func isEmptyCard(_ card: LiveEntry) -> Bool {
            let fields = card.metadata["_customFields"]?.object ?? [:]
            let answered = fields.contains { field, value in field != "date" && field != "waterGoal" && !isEmpty(value) }
            return !answered && ExportParser.plainText(fromHTML: card.content).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let byDay = Dictionary(grouping: cards) { $0.metadata["_customFields"]?["date"]?.string ?? "" }
        var remove: [Int] = []
        for (day, sameDay) in byDay {
            let empties = sameDay.filter(isEmptyCard).sorted { $0.id < $1.id }
            guard !empties.isEmpty else { continue }
            let keepOne = day == today && empties.count == sameDay.count
            remove += (keepOne ? Array(empties.dropFirst()) : empties).map(\.id)
        }
        return remove.sorted()
    }

    /// The cards to put back and the ones to remove. A card an earlier sync wrote on keeps only their
    /// own answers. One with none of theirs (made by a sync, or a duplicate of one) is removed: its
    /// figures are in Apple Health's day record now. Where a day has two cards with their answers and
    /// a sync wrote on one of them, that one's answers go onto the other (where it has none) and it is
    /// removed. Cards no sync touched are never changed.
    public static func cardRepairs(_ checkIns: [LiveEntry]) -> (repairs: [CardRepair], remove: [Int]) {
        let cards = checkIns.filter { $0.metadata["_widgetType"]?.string == WellnessDay.checkInWidget }
        let byDay = Dictionary(grouping: cards) { $0.metadata["_customFields"]?["date"]?.string ?? "" }
        var repairs: [CardRepair] = [], remove: [Int] = []
        for day in byDay.keys.sorted() {
            let sameDay = byDay[day]!.sorted { $0.id < $1.id }
            let touched = sameDay.filter { $0.metadata["_appleHealth"] != nil }
            guard !touched.isEmpty else { continue }
            // Apple's alone: removed
            let applesOnly = touched.filter { theirAnswers($0).isEmpty }
            remove += applesOnly.map(\.id)
            let theirs = sameDay.filter { card in !applesOnly.contains { $0.id == card.id } }
            guard !theirs.isEmpty else { continue }
            // The one kept: their own card (never touched), else the oldest
            let keeper = theirs.first { $0.metadata["_appleHealth"] == nil } ?? theirs[0]
            let keptFields = keeper.metadata["_customFields"]?.object ?? [:]
            var set: [String: JSONValue] = [:]
            // Touched duplicates with answers of theirs: brought over (the newest first), then removed
            for duplicate in theirs.filter({ $0.id != keeper.id && $0.metadata["_appleHealth"] != nil }).reversed() {
                for (field, value) in theirAnswers(duplicate) where isEmpty(keptFields[field]) && set[field] == nil { set[field] = value }
                remove.append(duplicate.id)
            }
            if keeper.metadata["_appleHealth"] != nil {
                // Apple's sleep and water taken back off (unless they changed them), its own fields cleared
                let broughtIn = keeper.metadata["_appleHealth"]?.object ?? [:]
                for field in ["sleepHours", "waterGlasses"] where set[field] == nil {
                    if let apples = HealthLibrary.number(broughtIn[field]), HealthLibrary.number(keptFields[field]) == apples { set[field] = .number(0) }
                }
                repairs.append(CardRepair(id: keeper.id, set: set, clear: appleOnlyFields.filter { keptFields[$0] != nil }.sorted()))
            } else if !set.isEmpty {
                repairs.append(CardRepair(id: keeper.id, set: set, clear: []))
            }
        }
        return (repairs, remove.sorted())
    }

    // MARK: sleep

    /// Hours asleep from the asleep stretches Apple Health holds (from every source: a watch and a
    /// phone both count a night): overlaps counted once.
    public static func asleepHours(_ stretches: [(start: Date, end: Date)]) -> Double {
        let sorted = stretches.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var total: TimeInterval = 0
        var current: (start: Date, end: Date)?
        for stretch in sorted {
            if let open = current, stretch.start <= open.end {
                current = (open.start, max(open.end, stretch.end))
            } else {
                if let open = current { total += open.end.timeIntervalSince(open.start) }
                current = stretch
            }
        }
        if let open = current { total += open.end.timeIntervalSince(open.start) }
        return total / 3600
    }

    /// The day a sleep stretch counts for: the morning it ended on (anything ending after 6 PM
    /// belongs to the next day's check-in, as an evening nap before that night would).
    public static func sleepDay(endingAt end: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: end)
        let day = Day.key(for: end, in: calendar.timeZone)
        return hour >= 18 ? Day.addDays(day, 1) : day
    }

    // MARK: workouts

    public struct Workout: Equatable, Sendable {
        /// Apple Health's id for it
        public let id: String
        public let start: Date
        public let minutes: Double
        /// Chronicles' exerciseType ("walking", "strength", "other"…)
        public let exerciseType: String
        /// Apple's own name for the activity when Chronicles has no type for it ("Pilates")
        public let activityName: String
        public let miles: Double?
        public let calories: Double?
        public init(id: String, start: Date, minutes: Double, exerciseType: String, activityName: String, miles: Double?, calories: Double?) {
            self.id = id; self.start = start; self.minutes = minutes; self.exerciseType = exerciseType
            self.activityName = activityName; self.miles = miles; self.calories = calories
        }
    }

    /// The Exercise entry for a workout: its title and metadata (with the Exercise topic).
    public static func exerciseEntry(_ workout: Workout, exerciseTopicID: Int, timeZone: TimeZone = .current) -> (content: String, metadata: JSONValue) {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        var fields: [String: JSONValue] = [
            "exerciseType": .string(workout.exerciseType),
            "duration": .string(String(Int(workout.minutes.rounded()))),
            "intensity": "medium",
            "performedDate": .string(Day.key(for: workout.start, in: timeZone)),
            "performedTime": .string(formatter.string(from: workout.start)),
            "notes": "From Apple Health",
        ]
        if let miles = workout.miles, miles > 0 {
            fields["distance"] = .string(String(format: "%.2f", miles)); fields["distanceUnit"] = "miles"
        }
        if let calories = workout.calories, calories > 0 {
            fields["calories"] = .string(String(Int(calories.rounded()))); fields["caloriesSource"] = "appleHealth"
        }
        let title = KindForms.exerciseTypes.first { $0.value == workout.exerciseType && workout.exerciseType != "other" }?.label ?? workout.activityName
        let metadata: JSONValue = ["_taxonomyId": .number(Double(exerciseTopicID)), "_appleHealthID": .string(workout.id),
                                   "_customFields": .object(fields)]
        return (ChroniclesShapes.html("\(title) · \(Int(workout.minutes.rounded())) min"), metadata)
    }

    // MARK: doses

    public struct Dose: Equatable, Sendable {
        public let id: String
        /// The medication's name in Apple Health (its nickname, else its name)
        public let medicationName: String
        /// When it was due, if it was scheduled
        public let scheduled: Date?
        /// When it was logged
        public let logged: Date
        public let taken: Bool
        public init(id: String, medicationName: String, scheduled: Date?, logged: Date, taken: Bool) {
            self.id = id; self.medicationName = medicationName; self.scheduled = scheduled; self.logged = logged; self.taken = taken
        }
    }

    /// Where a dose goes in Chronicles: which medication, which day and scheduled time (nil:
    /// an as-needed dose, its own record).
    public struct DoseTick: Equatable, Sendable {
        public let medicationID: Int
        public let day: String
        public let scheduledTime: String?
        public let status: String
        /// "1:35 PM"
        public let takenAt: String?
    }

    static func nameKey(_ name: String) -> String {
        name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The Chronicles medication an Apple Health name stands for: the same name, else one whose
    /// name starts the other ("Vitamin D" and "Vitamin D3 2000 IU"). Only active ones; nil when
    /// none, or when it could be more than one.
    public static func medication(named name: String, in medications: [Medication]) -> Medication? {
        let wanted = nameKey(name)
        guard !wanted.isEmpty else { return nil }
        let active = medications.filter(\.isActive)
        if let exact = active.first(where: { nameKey($0.name) == wanted }) { return exact }
        let close = active.filter { medication in
            let theirs = nameKey(medication.name)
            return !theirs.isEmpty && (theirs.hasPrefix(wanted) || wanted.hasPrefix(theirs))
        }
        return close.count == 1 ? close[0] : nil
    }

    /// "HH:MM" minutes since midnight.
    static func minutes(_ time: String) -> Int? {
        let parts = time.prefix(5).split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
    }

    /// The Chronicles tick for an Apple Health dose. A scheduled medication takes the time of its
    /// own schedule nearest when the dose was due (or logged); as-needed ones are their own record.
    public static func tick(_ dose: Dose, medications: [Medication], timeZone: TimeZone = .current) -> DoseTick? {
        guard let medication = medication(named: dose.medicationName, in: medications), let medicationID = Int(medication.id) else { return nil }
        let when = dose.scheduled ?? dose.logged
        let day = Day.key(for: when, in: timeZone)
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone
        formatter.dateFormat = "h:mm a"
        let takenAt = dose.taken ? formatter.string(from: dose.logged) : nil
        let times = medication.scheduleTimes.filter { minutes($0) != nil }
        if medication.frequency == "as_needed" || times.isEmpty {
            // Skipping a dose that wasn't due has nothing to mark
            return dose.taken ? DoseTick(medicationID: medicationID, day: day, scheduledTime: nil, status: "taken", takenAt: takenAt) : nil
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        let due = calendar.component(.hour, from: when) * 60 + calendar.component(.minute, from: when)
        let nearest = times.min { abs((minutes($0) ?? 0) - due) < abs((minutes($1) ?? 0) - due) }!
        return DoseTick(medicationID: medicationID, day: day, scheduledTime: String(nearest.prefix(5)),
                        status: dose.taken ? "taken" : "skipped", takenAt: takenAt)
    }
}
