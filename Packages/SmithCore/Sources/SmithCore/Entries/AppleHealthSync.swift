import Foundation

/// What Apple Health has, put into Chronicles' terms, and the rules for bringing it in. Pure: the
/// app reads HealthKit (iPhone and iPad only) and hands the figures here; what comes back is
/// written to Chronicles. Apple Health is only read, never written.
///
/// - Sleep and water go into the day's wellness check-in. Apple's figure wins at first: it fills
///   the day and keeps it up to date, until they change that value themselves (in Chronicles or
///   Smith). From then their own figure stands. What was last brought in is kept on the check-in
///   (`_appleHealth`), so every device agrees on whether a value is still Apple's.
/// - Steps go into the check-in too (a field Chronicles' check-in doesn't have yet).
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
        /// Their details (age, sex, blood type…) and Apple Health's medication list: put on today's check-in.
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

    /// The check-in's figures for Apple's: sleep to the half hour, water in whole glasses, steps whole.
    public static func checkInValues(_ figures: DayFigures) -> [String: Double] {
        var values: [String: Double] = [:]
        if let sleep = figures.sleepHours, sleep > 0 { values["sleepHours"] = min(maxSleepHours, (sleep * 2).rounded() / 2) }
        if let water = figures.waterMilliliters, water > 0 { values["waterGlasses"] = min(maxGlasses, (water / glassMilliliters).rounded()) }
        if let steps = figures.steps, steps > 0 { values["steps"] = steps.rounded() }
        return values.filter { $0.value > 0 }
    }

    /// The fields to set on a day's check-in (its current `_customFields` and `_appleHealth` given),
    /// and the new `_appleHealth` record; nil when nothing changes. A field takes Apple's figure when
    /// it is empty or still holds what Apple last brought in; a value they set themselves stays.
    public static func checkInChange(current fields: [String: JSONValue], lastBroughtIn: [String: JSONValue],
                                     figures: DayFigures) -> (set: [String: JSONValue], broughtIn: [String: JSONValue])? {
        var set: [String: JSONValue] = [:], broughtIn = lastBroughtIn
        for (field, appleValue) in checkInValues(figures) {
            let currentValue = HealthLibrary.number(fields[field]) ?? 0
            let lastValue = HealthLibrary.number(lastBroughtIn[field])
            let stillApples = currentValue == 0 || (lastValue != nil && currentValue == lastValue)
            guard stillApples else { continue }
            if currentValue != appleValue { set[field] = .number(appleValue) }
            if lastValue != appleValue { broughtIn[field] = .number(appleValue) }
        }
        // Everything else Apple Health has for the day is Apple's alone: always its latest
        if !figures.metrics.isEmpty, AppleHealthMetrics.values(.object(fields)) != figures.metrics {
            set[AppleHealthMetrics.field] = .object(figures.metrics.mapValues { .string($0) })
        }
        // Their details: kept up to date, and anything no longer read (age, sex, blood type) taken off
        let keptProfile = AppleHealthMetrics.profile(.object(fields))
        let savedKeys = Set((fields[AppleHealthMetrics.profileField]?.object ?? [:]).keys)
        if (keptProfile != figures.profile && !figures.profile.isEmpty) || !savedKeys.isDisjoint(with: AppleHealthMetrics.withheld) {
            set[AppleHealthMetrics.profileField] = .object(figures.profile.mapValues { .string($0) })
        }
        if !figures.medications.isEmpty, AppleHealthMetrics.medications(.object(fields)) != figures.medications {
            set[AppleHealthMetrics.medicationsField] = .array(figures.medications.map { .string($0) })
        }
        guard !set.isEmpty || broughtIn != lastBroughtIn else { return nil }
        return (set, broughtIn)
    }

    // MARK: one check-in a day

    /// Days with more than one check-in where Smith made the extra ones (marked `_appleHealth`):
    /// which to keep, the fields to bring over to it from the others (where it has nothing), and
    /// which to remove. Their own duplicates (none of them Smith's) are left alone.
    public struct CheckInMerge: Equatable, Sendable {
        public let keep: Int
        public let set: [String: JSONValue]
        public let broughtIn: [String: JSONValue]
        public let remove: [Int]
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

    public static func duplicateCheckIns(_ checkIns: [LiveEntry]) -> [CheckInMerge] {
        let byDay = Dictionary(grouping: checkIns.filter { $0.metadata["_widgetType"]?.string == "wellness-checkin" }) {
            $0.metadata["_customFields"]?["date"]?.string ?? ""
        }
        return byDay.filter { !$0.key.isEmpty && $0.value.count > 1 }.keys.sorted().compactMap { day -> CheckInMerge? in
            let all = byDay[day]!.sorted { $0.id < $1.id }
            let smiths = all.filter { $0.metadata["_appleHealth"] != nil }
            guard !smiths.isEmpty else { return nil }
            // Their own first (the oldest), else the oldest of Smith's
            let keeper = all.first { $0.metadata["_appleHealth"] == nil } ?? smiths[0]
            let removed = smiths.filter { $0.id != keeper.id }
            guard !removed.isEmpty else { return nil }
            let keptFields = keeper.metadata["_customFields"]?.object ?? [:]
            var set: [String: JSONValue] = [:]
            var broughtIn = keeper.metadata["_appleHealth"]?.object ?? [:]
            // The newest first, so the latest figures win
            for other in removed.reversed() {
                let otherBroughtIn = other.metadata["_appleHealth"]?.object ?? [:]
                for (field, value) in other.metadata["_customFields"]?.object ?? [:] where field != "date" && !isEmpty(value) {
                    guard isEmpty(keptFields[field]), set[field] == nil else { continue }
                    set[field] = value
                    if let apples = otherBroughtIn[field], apples == value { broughtIn[field] = apples }
                }
            }
            return CheckInMerge(keep: keeper.id, set: set, broughtIn: broughtIn, remove: removed.map(\.id))
        }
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
