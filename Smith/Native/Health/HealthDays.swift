import Foundation

/// One local day of Apple Health in the shape `health.readDays` hands to Chronicles
/// (docs/SMITH_REBUILD_PLAN.md, "The bridge"; Chronicles checks it in
/// services/appleHealthRecord.ts `parseReadDays`). A field with no data that day is left
/// out. Pure: the HealthKit reading is in `HealthReader`; the rules for putting samples
/// into days are here, so they can be tested without HealthKit.
nonisolated struct HealthDay: Equatable, Sendable {
    struct Workout: Equatable, Sendable {
        /// A Chronicles exercise type: walking, running, cycling, swimming, strength, yoga, breathing, cardio, other.
        var kind: String
        /// Apple's name for the activity ("Pilates"); Chronicles shows it when `kind` is "other".
        var name: String?
        var minutes: Double
        var kilocalories: Double?
        /// "HH:MM" it started.
        var start: String?
    }

    struct Dose: Equatable, Sendable {
        var name: String
        /// "taken" or "skipped".
        var status: String
        /// "HH:MM" it was logged.
        var time: String?
        /// "HH:MM" it was due, for a scheduled dose.
        var scheduledTime: String?
        /// "500 mg"
        var dose: String?
    }

    /// "yyyy-MM-dd", a local day.
    var date: String
    var steps: Double?
    var sleepMinutes: Double?
    var bedTime: String?
    var wakeTime: String?
    var waterMilliliters: Double?
    var activeEnergyKilocalories: Double?
    var workouts: [Workout] = []
    var doses: [Dose] = []
    /// Every other figure Apple Health shares, by label, with its unit ("Resting heart rate": "58 bpm").
    var metrics: [String: String] = [:]

    /// Nothing for the day: not sent.
    var isEmpty: Bool {
        steps == nil && sleepMinutes == nil && waterMilliliters == nil && activeEnergyKilocalories == nil
            && workouts.isEmpty && doses.isEmpty && metrics.isEmpty
    }

    /// The bridge's JSON. The key names are the contract's; nothing empty or non-positive is sent.
    var bridgeValue: [String: Any] {
        var value: [String: Any] = ["date": date]
        func setPositive(_ key: String, _ figure: Double?, rounded: Bool = true) {
            guard let figure, figure.isFinite, figure > 0 else { return }
            value[key] = rounded ? figure.rounded() : figure
        }
        setPositive("steps", steps)
        setPositive("sleepMinutes", sleepMinutes)
        if let bedTime { value["bedTime"] = bedTime }
        if let wakeTime { value["wakeTime"] = wakeTime }
        setPositive("waterMl", waterMilliliters)
        setPositive("activeEnergyKcal", activeEnergyKilocalories)
        let workoutValues: [[String: Any]] = workouts.compactMap { workout in
            guard workout.minutes.isFinite, workout.minutes > 0 else { return nil }
            var item: [String: Any] = ["kind": workout.kind, "minutes": workout.minutes.rounded()]
            if let name = workout.name, !name.isEmpty { item["name"] = name }
            if let kilocalories = workout.kilocalories, kilocalories.isFinite, kilocalories > 0 { item["kcal"] = kilocalories.rounded() }
            if let start = workout.start { item["start"] = start }
            return item
        }
        if !workoutValues.isEmpty { value["workouts"] = workoutValues }
        let doseValues: [[String: Any]] = doses.map { dose in
            var item: [String: Any] = ["name": dose.name, "status": dose.status]
            if let time = dose.time { item["time"] = time }
            if let scheduledTime = dose.scheduledTime { item["scheduledTime"] = scheduledTime }
            if let amount = dose.dose, !amount.isEmpty { item["dose"] = amount }
            return item
        }
        if !doseValues.isEmpty { value["doses"] = doseValues }
        if !metrics.isEmpty { value["metrics"] = metrics }
        return value
    }
}

/// The rules for turning Apple Health samples into local days. Ported from the old
/// SmithCore `AppleHealthSync` (sleep nights, overlap merging), `AppleHealthMetrics`
/// (numbers and units) and the app's `AppleHealthTypes.label`.
nonisolated enum HealthDayRules {
    /// Chronicles reads at most this many days in one call.
    static let maxDays = 400

    /// Details never sent, whatever is shared (the owner's choice: kept from Sam).
    static let withheldLabels: Set<String> = ["Age", "Biological sex", "Blood type", "Skin type", "Fitzpatrick skin type"]

    // MARK: Days

    static func posixFormatter(_ format: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }

    /// "yyyy-MM-dd" of the local day a moment falls on.
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "HH:MM", 24-hour, zero-padded.
    static func clockText(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The start of a "yyyy-MM-dd" local day; nil for anything that isn't a real day.
    static func startOfDay(_ dayText: String, calendar: Calendar = .current) -> Date? {
        let parts = dayText.split(separator: "-", omittingEmptySubsequences: false)
        guard dayText.count == 10, parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              dayKey(date, calendar: calendar) == dayText else { return nil }
        return calendar.startOfDay(for: date)
    }

    enum RangeProblem: LocalizedError, Equatable {
        case notADay(String)
        case backwards
        case tooLong

        var errorDescription: String? {
            switch self {
            case .notADay(let text): return "health.readDays needs days as yyyy-mm-dd (got \(text))"
            case .backwards: return "health.readDays needs from on or before to"
            case .tooLong: return "health.readDays reads at most \(HealthDayRules.maxDays) days at a time"
            }
        }
    }

    /// Every local day from `from` to `to`, both included, oldest first.
    static func days(from: String, to: String, calendar: Calendar = .current) throws -> [String] {
        guard let firstDay = startOfDay(from, calendar: calendar) else { throw RangeProblem.notADay(from) }
        guard let lastDay = startOfDay(to, calendar: calendar) else { throw RangeProblem.notADay(to) }
        guard firstDay <= lastDay else { throw RangeProblem.backwards }
        var days: [String] = []
        var current = firstDay
        while current <= lastDay {
            days.append(dayKey(current, calendar: calendar))
            guard days.count <= maxDays else { throw RangeProblem.tooLong }
            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }
        return days
    }

    // MARK: Sleep

    /// The day a sleep stretch counts for: the morning it ended on. Anything ending at 6 PM
    /// or later belongs to the next day, as an evening nap before that night would.
    static func sleepDay(endingAt end: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: end)
        let day = calendar.startOfDay(for: end)
        guard hour >= 18, let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { return dayKey(day, calendar: calendar) }
        return dayKey(nextDay, calendar: calendar)
    }

    struct Stretch: Equatable, Sendable {
        var start: Date
        var end: Date
    }

    /// Stretches from every source (a watch and a phone both count a night) joined where
    /// they overlap or touch, so no minute is counted twice. Oldest first.
    static func merged(_ stretches: [Stretch]) -> [Stretch] {
        let sorted = stretches.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var joined: [Stretch] = []
        for stretch in sorted {
            if let last = joined.last, stretch.start <= last.end {
                joined[joined.count - 1].end = max(last.end, stretch.end)
            } else {
                joined.append(stretch)
            }
        }
        return joined
    }

    struct Night: Equatable, Sendable {
        var minutesAsleep: Double
        /// "HH:MM" the first asleep stretch began, and the last one ended.
        var bedTime: String
        var wakeTime: String
    }

    /// Asleep stretches, by the day each night counts for.
    static func nights(_ asleepStretches: [Stretch], calendar: Calendar = .current) -> [String: Night] {
        let byDay = Dictionary(grouping: asleepStretches) { sleepDay(endingAt: $0.end, calendar: calendar) }
        return byDay.compactMapValues { stretches in
            let joined = merged(stretches)
            guard let first = joined.first, let last = joined.last else { return nil }
            let seconds = joined.reduce(0.0) { total, stretch in total + stretch.end.timeIntervalSince(stretch.start) }
            return Night(minutesAsleep: seconds / 60,
                         bedTime: clockText(first.start, calendar: calendar),
                         wakeTime: clockText(last.end, calendar: calendar))
        }
    }

    // MARK: Numbers and labels

    /// A figure as it reads: whole from 100, one decimal from 10, two below; no trailing zeros.
    static func number(_ value: Double) -> String {
        let magnitude = abs(value)
        let decimals = magnitude >= 100 ? 0 : magnitude >= 10 ? 1 : 2
        var text = String(format: "%.\(decimals)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text
    }

    /// HealthKit's unit as it reads.
    static func unitName(_ unit: String) -> String {
        switch unit {
        case "count/min": return "bpm"
        case "count": return ""
        case "degC": return "°C"
        case "degF": return "°F"
        default: return unit
        }
    }

    /// A figure with its unit ("58 bpm", "12%", "3"). HealthKit keeps percentages as fractions.
    static func figureText(_ value: Double, unit: String) -> String {
        let isPercent = unit == "%"
        let name = unitName(unit)
        let figure = number(isPercent ? value * 100 : value)
        if name.isEmpty { return figure }
        return isPercent ? figure + "%" : figure + " " + name
    }

    /// "HKQuantityTypeIdentifierHeartRateVariabilitySDNN" → "Heart rate variability SDNN"
    static func label(_ identifier: String) -> String {
        let name = identifier
            .replacingOccurrences(of: "HKQuantityTypeIdentifier", with: "")
            .replacingOccurrences(of: "HKCategoryTypeIdentifier", with: "")
            .replacingOccurrences(of: "HKCharacteristicTypeIdentifier", with: "")
        var words: [String] = []
        var currentWord = ""
        let characters = Array(name)
        for (index, character) in characters.enumerated() {
            let nextIsLower = index + 1 < characters.count && characters[index + 1].isLowercase
            if character.isUppercase, !currentWord.isEmpty, !(currentWord.last?.isUppercase ?? false) || nextIsLower {
                words.append(currentWord)
                currentWord = ""
            }
            currentWord.append(character)
        }
        if !currentWord.isEmpty { words.append(currentWord) }
        let sentence = words.enumerated().map { index, word in
            word.count > 1 && word == word.uppercased() ? word : (index == 0 ? word : word.lowercased())
        }.joined(separator: " ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }

    /// A category type's day: how often it was logged, for how long, and (symptoms) how bad at worst.
    static func categoryPhrase(timesLogged: Int, totalMinutes: Double, worstSeverity: String?) -> String {
        var parts = ["logged \(timesLogged) \(timesLogged == 1 ? "time" : "times")"]
        if totalMinutes >= 1 { parts.append("\(number(totalMinutes)) min in all") }
        if let worstSeverity { parts.append("at worst \(worstSeverity)") }
        return parts.joined(separator: ", ")
    }

    // MARK: Putting a range together

    /// The days in the range that have anything, oldest first. Each input is keyed by local day.
    static func assemble(days: [String],
                         steps: [String: Double] = [:],
                         waterMilliliters: [String: Double] = [:],
                         activeEnergyKilocalories: [String: Double] = [:],
                         nights: [String: Night] = [:],
                         workouts: [String: [HealthDay.Workout]] = [:],
                         doses: [String: [HealthDay.Dose]] = [:],
                         metrics: [String: [String: String]] = [:]) -> [HealthDay] {
        days.compactMap { day in
            let night = nights[day]
            let dayMetrics = (metrics[day] ?? [:]).filter { !withheldLabels.contains($0.key) }
            let healthDay = HealthDay(
                date: day,
                steps: positive(steps[day]),
                sleepMinutes: positive(night?.minutesAsleep),
                bedTime: night?.bedTime,
                wakeTime: night?.wakeTime,
                waterMilliliters: positive(waterMilliliters[day]),
                activeEnergyKilocalories: positive(activeEnergyKilocalories[day]),
                workouts: workouts[day] ?? [],
                doses: doses[day] ?? [],
                metrics: dayMetrics)
            return healthDay.isEmpty ? nil : healthDay
        }
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }
}
