import Foundation

/// Health → Reports as Chronicles works it out (client/src/utils/dailyInventory.ts and
/// healthReport.ts): the daily inventory scored from the wellness check-in, Meals and Exercise;
/// the Daily Questions table with how mood or a symptom differs above and below the person's own
/// average; the habits comparison; and symptoms at a glance. Steps (synced from Apple Health into
/// the check-in) are one more question. Pure: the screen gives it the entries, topics and today.
///
/// Everything works on days. A day is "logged" when the inventory scored anything on it or a
/// symptom was logged that day; only logged days count. These are links, not causes.
public enum HealthCompare {

    // MARK: the daily inventory

    public enum Question: String, CaseIterable, Sendable {
        case day, rested, sleep, woke, dreamed, breakfast, breakfastHealth, lunch, lunchHealth, dinner, dinnerHealth
        case eating, water, steps, exercised, exerciseMinutes, work, social, procrastination, stress
    }

    public enum Answer: Equatable, Sendable {
        case number(Double)
        case yes(Bool)
        case eating(String)

        var number: Double? { if case .number(let value) = self { return value }; return nil }
    }

    public struct InventoryDay: Equatable, Sendable {
        public let date: String
        public var answers: [Question: Answer] = [:]
        /// Something on this day was scored (dreaming and steps are recorded but not scored, so
        /// a day with only those, as steps synced every day would be, isn't a logged day).
        public var scored = false
    }

    /// A wellness check-in's answers, as the report reads them (0 = not answered).
    public struct Wellness: Equatable, Sendable {
        public var date: String
        public var mood = 0, sleepQuality = 0, work = 0, social = 0, procrastination = 0, stress = 0
        public var sleepHours = 0.0, water = 0.0, steps = 0.0
        public var wokeAtNight: Bool?, dreamed: Bool?
        public var eating = ""
        public init(date: String) { self.date = date }
    }

    public struct Meal: Equatable, Sendable {
        public let day: String, mealType: String
        public let healthiness: Int?
        public init(day: String, mealType: String, healthiness: Int?) { self.day = day; self.mealType = mealType; self.healthiness = healthiness }
    }

    public static let sleepTarget = 8.0, waterTarget = 8.0, exerciseTarget = 30.0

    static let moodWords = ["Very low", "Low", "Okay", "Good", "Great"]
    static let qualityWords = ["Poor", "Fair", "OK", "Good", "Great"]
    static let restedWords = ["Not at all", "A little", "Somewhat", "Mostly", "Fully"]
    static let procrastinationWords = ["Not at all", "A little", "Some", "A lot", "All day"]
    static let stressWords = ["Very low", "Low", "Moderate", "High", "Very high"]
    static let healthyWords = ["Not at all", "A little", "Somewhat", "Mostly", "Very"]

    private static func rating(_ value: Int) -> Int? { (1...5).contains(value) ? value : nil }

    /// The days in [from, to] with anything answered (inventoryDays).
    public static func inventory(wellness: [Wellness], meals: [Meal], exercise: [(day: String, minutes: Double)],
                                 from: String, to: String) -> [String: InventoryDay] {
        var days: [String: InventoryDay] = [:]
        func inRange(_ day: String) -> Bool { day >= from && day <= to }
        func set(_ day: String, _ question: Question, _ answer: Answer, scored: Bool = true) {
            var inventoryDay = days[day] ?? InventoryDay(date: day)
            inventoryDay.answers[question] = answer
            if scored { inventoryDay.scored = true }
            days[day] = inventoryDay
        }
        for checkIn in wellness where inRange(checkIn.date) {
            let day = checkIn.date
            if let mood = rating(checkIn.mood) { set(day, .day, .number(Double(mood))) }
            if let rested = rating(checkIn.sleepQuality) { set(day, .rested, .number(Double(rested))) }
            if checkIn.sleepHours > 0 { set(day, .sleep, .number(checkIn.sleepHours)) }
            if checkIn.water > 0 { set(day, .water, .number(checkIn.water)) }
            if checkIn.steps > 0 { set(day, .steps, .number(checkIn.steps), scored: false) }
            if let woke = checkIn.wokeAtNight { set(day, .woke, .yes(woke)) }
            if let dreamed = checkIn.dreamed { set(day, .dreamed, .yes(dreamed), scored: false) }
            if ["too_little", "just_right", "too_much"].contains(checkIn.eating) { set(day, .eating, .eating(checkIn.eating)) }
            if let work = rating(checkIn.work) { set(day, .work, .number(Double(work))) }
            if let social = rating(checkIn.social) { set(day, .social, .number(Double(social))) }
            if let procrastination = rating(checkIn.procrastination) { set(day, .procrastination, .number(Double(procrastination))) }
            if let stress = rating(checkIn.stress) { set(day, .stress, .number(Double(stress))) }
        }
        // Meals: eaten or not, on days with a meal logged; how healthy, when rated
        let mealDays = Dictionary(grouping: meals.filter { inRange($0.day) && $0.mealType != "supplement" && $0.mealType != "medication" }, by: \.day)
        for (day, list) in mealDays {
            for (meal, health) in [("breakfast", Question.breakfastHealth), ("lunch", .lunchHealth), ("dinner", .dinnerHealth)] {
                let these = list.filter { $0.mealType == meal }
                set(day, Question(rawValue: meal)!, .yes(!these.isEmpty))
                let rated = these.compactMap { $0.healthiness.flatMap(rating) }
                if !rated.isEmpty { set(day, health, .number(Double(rated.reduce(0, +)) / Double(rated.count))) }
            }
        }
        // Exercise: minutes that day; "no" counts on days that answered anything else
        var minutes: [String: Double] = [:]
        for session in exercise where inRange(session.day) { minutes[session.day, default: 0] += max(0, session.minutes) }
        for day in Set(days.filter { $0.value.scored }.keys).union(minutes.keys) {
            let total = minutes[day] ?? 0
            set(day, .exercised, .yes(total > 0))
            set(day, .exerciseMinutes, .number(total))
        }
        return days
    }

    /// The wellness check-ins among the entries.
    public static func wellness(_ all: [LiveEntry]) -> [Wellness] {
        all.filter { $0.metadata["_widgetType"]?.string == "wellness-checkin" }.compactMap { entry in
            let fields = HealthLibrary.fields(entry)
            let date = HealthLibrary.string(fields["date"])
            guard Day.isValid(date) else { return nil }
            func whole(_ key: String) -> Int { HealthLibrary.number(fields[key]).flatMap { Int(safelyRounding: $0.rounded(.towardZero)) } ?? 0 }
            var checkIn = Wellness(date: date)
            checkIn.mood = whole("moodScore"); checkIn.sleepQuality = whole("sleepQuality"); checkIn.work = whole("workDay")
            checkIn.social = whole("social"); checkIn.procrastination = whole("procrastination"); checkIn.stress = whole("stress")
            checkIn.sleepHours = HealthLibrary.number(fields["sleepHours"]) ?? 0
            checkIn.water = HealthLibrary.number(fields["waterGlasses"]) ?? 0
            checkIn.steps = HealthLibrary.number(fields["steps"]) ?? 0
            checkIn.wokeAtNight = fields["wokeAtNight"]?.bool
            checkIn.dreamed = fields["dreamed"]?.bool
            checkIn.eating = fields["eating"]?.string ?? ""
            return checkIn
        }
    }

    /// Meals for the inventory: Meals rows, leaving out the ones a dose added.
    public static func meals(_ all: [LiveEntry], topics: [Int: String]) -> [Meal] {
        HealthLibrary.entries(all, topics: topics, kind: .food).filter { $0.metadata["_doseLink"] == nil }.map { entry in
            let fields = HealthLibrary.fields(entry)
            return Meal(day: HealthLibrary.day(entry, field: "consumedDate"), mealType: HealthLibrary.string(fields["mealType"]),
                        healthiness: HealthLibrary.wholeNumber(fields["healthiness"]))
        }
    }

    // MARK: scope

    /// Everything the report reads: the range, and the inventory and symptoms covering it and the last 7 days.
    public struct Scope: Sendable {
        public let today: String
        public let from: String
        public let to: String
        public let inventory: [String: InventoryDay]
        /// day → symptom key (lower-cased name) → its name and the worst severity that day
        public let symptoms: [String: [String: (name: String, severity: Int)]]

        public init(today: String, from: String, to: String, inventory: [String: InventoryDay],
                    symptoms: [String: [String: (name: String, severity: Int)]]) {
            self.today = today; self.from = from; self.to = to; self.inventory = inventory; self.symptoms = symptoms
        }
    }

    static func key(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// The report's scope from the entries Smith holds.
    public static func scope(_ all: [LiveEntry], topics: [Int: String], from: String, to: String, today: String) -> Scope {
        let start = min(from, Day.addDays(today, -6)), end = max(to, today)
        let exercise = HealthLibrary.exerciseSessions(all, topics: topics).map { (day: $0.day, minutes: $0.minutes) }
        let inventory = inventory(wellness: wellness(all), meals: meals(all, topics: topics), exercise: exercise, from: start, to: end)
        return Scope(today: today, from: from, to: to, inventory: inventory,
                     symptoms: symptomDays(HealthLibrary.symptomEvents(all, topics: topics)))
    }

    /// Symptoms by day: each named symptom's worst severity (5 when none was given).
    public static func symptomDays(_ events: [HealthLibrary.SymptomEvent]) -> [String: [String: (name: String, severity: Int)]] {
        var out: [String: [String: (name: String, severity: Int)]] = [:]
        for event in events {
            let symptomKey = key(event.name)
            guard !symptomKey.isEmpty else { continue }
            let current = out[event.day]?[symptomKey]
            out[event.day, default: [:]][symptomKey] = (current?.name ?? event.name.trimmingCharacters(in: .whitespaces),
                                                        max(current?.severity ?? 0, event.severity ?? 5))
        }
        return out
    }

    static func days(_ from: String, _ to: String) -> [String] {
        var out: [String] = [], day = from
        while day <= to && out.count < 1000 { out.append(day); day = Day.addDays(day, 1) }
        return out
    }

    static func answer(_ scope: Scope, _ day: String, _ question: Question) -> Answer? { scope.inventory[day]?.answers[question] }

    /// Days in [from, to] with something scored or a symptom.
    public static func loggedDays(_ scope: Scope, from: String, to: String) -> [String] {
        days(from, to).filter { scope.inventory[$0]?.scored == true || !(scope.symptoms[$0]?.isEmpty ?? true) }
    }

    /// How much of the range was logged (never counting days after today).
    public static func coverage(_ scope: Scope) -> (logged: Int, days: Int) {
        let end = min(scope.to, scope.today)
        guard end >= scope.from else { return (0, 0) }
        return (loggedDays(scope, from: scope.from, to: end).count, days(scope.from, end).count)
    }

    static func hasSymptom(_ scope: Scope, _ day: String, _ symptomKey: String) -> Bool { (scope.symptoms[day]?[symptomKey]?.severity ?? 0) > 0 }

    public struct RankedSymptom: Equatable, Sendable, Identifiable {
        public var id: String { key }
        public let key: String, name: String, days: Int
    }

    /// The symptoms logged in the range, most days first.
    public static func rankedSymptoms(_ scope: Scope) -> [RankedSymptom] {
        var counts: [String: (name: String, days: Int)] = [:]
        for day in days(scope.from, scope.to) {
            for (symptomKey, value) in scope.symptoms[day] ?? [:] {
                counts[symptomKey] = (counts[symptomKey]?.name ?? value.name, (counts[symptomKey]?.days ?? 0) + 1)
            }
        }
        return counts.map { RankedSymptom(key: $0.key, name: $0.value.name, days: $0.value.days) }
            .sorted { ($1.days, $0.name.lowercased()) < ($0.days, $1.name.lowercased()) }
    }

    // MARK: comparing

    /// Mood, or a symptom (by its key).
    public enum Target: Hashable, Sendable {
        case mood
        case symptom(key: String, name: String)
    }

    /// The outcome on a day: mood 1–5, or the symptom's severity (0 = none).
    static func outcome(_ scope: Scope, _ day: String, _ target: Target) -> Double? {
        switch target {
        case .mood: return answer(scope, day, .day)?.number
        case .symptom(let symptomKey, _): return Double(scope.symptoms[day]?[symptomKey]?.severity ?? 0)
        }
    }

    static func average(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
    static func half(_ value: Double) -> Double { (value * 2).rounded() / 2 }
    static func halfText(_ value: Double) -> String {
        let rounded = half(value)
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }
    static func plural(_ count: Int, _ one: String, _ many: String) -> String { count == 1 ? one : many }
    /// An acronym ("GERD") as written; anything else lower-cased.
    static func lowered(_ text: String) -> String { text == text.uppercased() ? text : text.lowercased() }
    public static func lowercasedName(_ text: String) -> String { lowered(text) }
    static func word(_ words: [String], _ value: Double) -> String? {
        let index = Int(value.rounded()) - 1
        return words.indices.contains(index) ? words[index] : nil
    }

    private static func group(_ scope: Scope, _ days: [String], _ target: Target) -> (score: Double, text: String)? {
        let values = days.compactMap { outcome(scope, $0, target) }
        guard !values.isEmpty else { return nil }
        if case .mood = target {
            let mean = average(values)
            return (mean, word(moodWords, mean) ?? "")
        }
        let yes = values.filter { $0 > 0 }.count
        return (Double(yes) / Double(values.count), "\(yes) of \(values.count)")
    }

    /// One side of a comparison: the days it counts and what happened on them.
    public struct EvidenceSide: Equatable, Sendable {
        public let label: String
        public let days: [String]
        /// "2 of 9 days", "usually good over 8 days"
        public let summary: String
        /// The days with the symptom
        public let hits: [String]
    }

    public struct Evidence: Equatable, Sendable { public let first: EvidenceSide, second: EvidenceSide }

    public enum Comparison: Equatable, Sendable {
        case ready(sentence: String, evidence: Evidence)
        case needs(String)

        public var sentence: String? { if case .ready(let sentence, _) = self { return sentence }; return nil }
    }

    private static func side(_ scope: Scope, _ label: String, _ days: [String], _ target: Target) -> EvidenceSide {
        let summary: String
        if let found = group(scope, days, target) {
            if case .mood = target { summary = "usually \(found.text.lowercased()) over \(days.count) \(plural(days.count, "day", "days"))" }
            else { summary = "\(found.text) \(plural(days.count, "day", "days"))" }
        } else { summary = "—" }
        let hits: [String]
        if case .symptom = target { hits = days.filter { (outcome(scope, $0, target) ?? 0) > 0 } } else { hits = [] }
        return EvidenceSide(label: label, days: days, summary: summary, hits: hits)
    }

    private static func sideLabel(_ text: String) -> String {
        var trimmed = text
        if trimmed.hasPrefix("days ") { trimmed.removeFirst(5) } else if trimmed.hasPrefix("day ") { trimmed.removeFirst(4) }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    /// The sentence for two sides, mood or symptom, as Chronicles words it.
    private static func finding(_ scope: Scope, first: [String], firstText: String, second: [String], secondText: String,
                                firstLabel: String, secondLabel: String, target: Target,
                                moodBetter: (Bool) -> String, symptomLess: (Bool, String) -> String) -> Comparison {
        let firstGroup = group(scope, first, target)!, secondGroup = group(scope, second, target)!
        let evidence = Evidence(first: side(scope, firstLabel, first, target), second: side(scope, secondLabel, second, target))
        switch target {
        case .symptom(_, let name):
            let symptom = lowered(name)
            if abs(firstGroup.score - secondGroup.score) < 0.15 {
                return .ready(sentence: "You get \(symptom) about as often either way.", evidence: evidence)
            }
            return .ready(sentence: symptomLess(firstGroup.score < secondGroup.score, symptom), evidence: evidence)
        case .mood:
            if abs(firstGroup.score - secondGroup.score) < 0.5 || firstGroup.text == secondGroup.text {
                return .ready(sentence: "Your mood is about the same either way.", evidence: evidence)
            }
            return .ready(sentence: moodBetter(firstGroup.score > secondGroup.score), evidence: evidence)
        }
    }

    static let minimumSide = 3

    // MARK: Daily Questions

    enum Kind { case number(unit: String), count(unit: String), minutes, yesNo, eating, scale([String]) }

    struct Spec { let kind: Kind; let high: String; let low: String }

    static func mealHealth(_ meal: String) -> Spec { Spec(kind: .scale(healthyWords), high: "days with a healthier \(meal)", low: "other days") }

    static let specs: [Question: Spec] = [
        .sleep: Spec(kind: .number(unit: "h"), high: "days with over {c} h of sleep", low: "days with {c} h or less"),
        .water: Spec(kind: .number(unit: "glasses"), high: "days with over {c} glasses of water", low: "days with {c} or fewer"),
        .steps: Spec(kind: .count(unit: "steps"), high: "days with over {c} steps", low: "days with {c} or fewer"),
        .exerciseMinutes: Spec(kind: .minutes, high: "days you exercised", low: "days you didn't"),
        .breakfast: Spec(kind: .yesNo, high: "days you ate breakfast", low: "days you didn't"),
        .lunch: Spec(kind: .yesNo, high: "days you ate lunch", low: "days you didn't"),
        .dinner: Spec(kind: .yesNo, high: "days you ate dinner", low: "days you didn't"),
        .rested: Spec(kind: .scale(restedWords), high: "days you woke more rested", low: "other days"),
        .social: Spec(kind: .scale(qualityWords), high: "days with better social time", low: "other days"),
        .day: Spec(kind: .scale(moodWords), high: "better days", low: "harder days"),
        .woke: Spec(kind: .yesNo, high: "days you woke in the night", low: "days you slept through"),
        .dreamed: Spec(kind: .yesNo, high: "days you dreamed", low: "days you didn't"),
        .eating: Spec(kind: .eating, high: "days you ate just right", low: "days you ate too much or too little"),
        .breakfastHealth: mealHealth("breakfast"), .lunchHealth: mealHealth("lunch"), .dinnerHealth: mealHealth("dinner"),
        .work: Spec(kind: .scale(qualityWords), high: "better work days", low: "other days"),
        .procrastination: Spec(kind: .scale(procrastinationWords), high: "days you procrastinated more", low: "other days"),
        .stress: Spec(kind: .scale(stressWords), high: "more stressed days", low: "calmer days"),
    ]

    static let order: [Question] = [.sleep, .water, .steps, .exerciseMinutes, .breakfast, .lunch, .dinner, .rested, .social,
                                    .day, .woke, .dreamed, .eating, .breakfastHealth, .lunchHealth, .dinnerHealth, .work, .procrastination, .stress]

    public static let labels: [Question: String] = [
        .sleep: "Sleep", .water: "Water", .steps: "Steps", .exerciseMinutes: "Exercise", .exercised: "Exercised",
        .breakfast: "Breakfast", .lunch: "Lunch", .dinner: "Dinner",
        .breakfastHealth: "Breakfast, how healthy", .lunchHealth: "Lunch, how healthy", .dinnerHealth: "Dinner, how healthy",
        .rested: "Rested", .social: "Social time", .day: "Your day", .woke: "Woke in the night", .dreamed: "Dreamed",
        .eating: "Eating", .work: "Work day", .procrastination: "Procrastination", .stress: "Stress",
    ]

    static let weekdayNames = ["Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"]

    static let eatingWords = ["too_little": "Too little", "just_right": "Just right", "too_much": "Too much"]

    /// "8,421"
    public static func countText(_ value: Double) -> String { counted(value) }

    static func counted(_ value: Double) -> String {
        let formatter = NumberFormatter(); formatter.numberStyle = .decimal; formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value.rounded())) ?? String(Int(value.rounded()))
    }

    static func formatOne(_ spec: Spec, _ value: Answer?) -> String {
        guard let value else { return "—" }
        switch (spec.kind, value) {
        case (.number(let unit), .number(let number)): return "\(halfText(number)) \(unit)"
        case (.count(let unit), .number(let number)): return "\(counted(number)) \(unit)"
        case (.minutes, .number(let number)): return number > 0 ? "\(Int(number.rounded())) min" : "None"
        case (.yesNo, .yes(let yes)): return yes ? "Yes" : "No"
        case (.eating, .eating(let eating)): return eatingWords[eating] ?? "—"
        case (.scale(let words), .number(let number)): return word(words, number) ?? "—"
        default: return "—"
        }
    }

    static func formatMany(_ spec: Spec, _ values: [Answer]) -> String {
        guard !values.isEmpty else { return "—" }
        let count = values.count
        let numbers = values.compactMap(\.number)
        switch spec.kind {
        case .number(let unit): return numbers.isEmpty ? "—" : "\(halfText(average(numbers))) \(unit)"
        case .count(let unit): return numbers.isEmpty ? "—" : "\(counted(average(numbers))) \(unit) a day"
        case .minutes:
            let mean = Int(average(numbers).rounded())
            return mean > 0 ? "\(mean) min a day" : "None"
        case .yesNo: return "\(values.filter { $0 == .yes(true) }.count) of \(count) \(plural(count, "day", "days"))"
        case .eating: return "Just right on \(values.filter { $0 == .eating("just_right") }.count) of \(count) \(plural(count, "day", "days"))"
        case .scale(let words): return numbers.isEmpty ? "—" : (word(words, average(numbers)) ?? "—")
        }
    }

    public struct QuestionRow: Equatable, Sendable, Identifiable {
        public var id: Question { question }
        public let question: Question
        public let label: String
        public let today: String
        public let week: String
        public let period: String
        /// How the compared outcome differs; nil when not comparing (or comparing a question with itself).
        public let compare: Comparison?
    }

    private static func compareQuestion(_ scope: Scope, _ question: Question, _ spec: Spec, _ logged: [String], _ target: Target) -> Comparison {
        let answered = logged.filter { answer(scope, $0, question) != nil && outcome(scope, $0, target) != nil }
        func value(_ day: String) -> Answer? { answer(scope, day, question) }
        var high: [String], low: [String], cut = ""
        switch spec.kind {
        case .yesNo:
            high = answered.filter { value($0) == .yes(true) }; low = answered.filter { value($0) == .yes(false) }
        case .minutes:
            high = answered.filter { (value($0)?.number ?? 0) > 0 }; low = answered.filter { !((value($0)?.number ?? 0) > 0) }
        case .eating:
            high = answered.filter { value($0) == .eating("just_right") }; low = answered.filter { value($0) != .eating("just_right") }
        case .count:
            let mean = average(answered.compactMap { value($0)?.number })
            cut = counted(mean)
            high = answered.filter { (value($0)?.number ?? 0) > mean }; low = answered.filter { (value($0)?.number ?? 0) <= mean }
        case .number, .scale:
            let mean = average(answered.compactMap { value($0)?.number })
            cut = halfText(mean)
            high = answered.filter { (value($0)?.number ?? 0) > mean }; low = answered.filter { (value($0)?.number ?? 0) <= mean }
        }
        let highText = spec.high.replacingOccurrences(of: "{c}", with: cut)
        let lowText = spec.low.replacingOccurrences(of: "{c}", with: cut)
        if high.count < minimumSide || low.count < minimumSide {
            let short = high.count < minimumSide ? high : low
            let missing = minimumSide - short.count
            let phrase = high.count < minimumSide ? highText : lowText
            let named = missing == 1 && phrase.hasPrefix("days") ? "day" + phrase.dropFirst(4) : phrase
            return .needs("Needs \(missing) more \(named)")
        }
        return finding(scope, first: high, firstText: highText, second: low, secondText: lowText,
                       firstLabel: sideLabel(highText), secondLabel: sideLabel(lowText), target: target,
                       moodBetter: { firstBetter in "You feel better on \(firstBetter ? highText : lowText)." },
                       symptomLess: { firstLess, symptom in "You get \(symptom) less often on \(firstLess ? highText : lowText)." })
    }

    /// One row per question answered in the range or the last 7 days.
    public static func questionRows(_ scope: Scope, target: Target?) -> [QuestionRow] {
        let week = days(Day.addDays(scope.today, -6), scope.today)
        let range = days(scope.from, scope.to)
        let logged = loggedDays(scope, from: scope.from, to: scope.to)
        return order.compactMap { question in
            guard let spec = specs[question] else { return nil }
            let rangeValues = range.compactMap { answer(scope, $0, question) }
            let weekValues = week.compactMap { answer(scope, $0, question) }
            guard !rangeValues.isEmpty || !weekValues.isEmpty else { return nil }
            let same = target == .mood && question == .day
            return QuestionRow(question: question, label: labels[question] ?? question.rawValue,
                               today: formatOne(spec, answer(scope, scope.today, question)),
                               week: formatMany(spec, weekValues), period: formatMany(spec, rangeValues),
                               compare: target == nil || same ? nil : compareQuestion(scope, question, spec, logged, target!))
        }
    }

    // MARK: habits

    public struct HabitRow: Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        /// Days ticked in the range, and times in all
        public let days: Int
        public let times: Int
        public let compare: Comparison?
    }

    /// The first day a habit was ever ticked ("" when never).
    public static func firstTicked(_ habit: Habit) -> String {
        for month in habit.log.keys.sorted() {
            guard let counts = habit.log[month] else { continue }
            for (index, character) in counts.enumerated() where (Int(String(character), radix: 36) ?? 0) > 0 {
                let day = "\(month)-\(String(format: "%02d", index + 1))"
                if Day.isValid(day) { return day }
            }
        }
        return ""
    }

    /// One row per habit ticked at least once: how often in the range, and (when comparing) how mood or
    /// the symptom differs between logged days it was ticked and the ones it wasn't, from its first tick.
    public static func habitRows(_ scope: Scope, habits: [Habit], target: Target?) -> [HabitRow] {
        let end = min(scope.to, scope.today)
        let range = days(scope.from, end)
        let logged = loggedDays(scope, from: scope.from, to: end)
        return habits.compactMap { habit -> HabitRow? in
            let since = firstTicked(habit)
            guard !since.isEmpty else { return nil }
            let counts = range.map { habit.count(on: $0) }
            var compare: Comparison?
            if let target {
                let usable = logged.filter { $0 >= since && outcome(scope, $0, target) != nil }
                let did = usable.filter { habit.count(on: $0) > 0 }, skipped = usable.filter { habit.count(on: $0) == 0 }
                let name = "“\(habit.name)”"
                if did.count < minimumSide || skipped.count < minimumSide {
                    let missing = minimumSide - (did.count < minimumSide ? did.count : skipped.count)
                    compare = .needs("Needs \(missing) more logged \(plural(missing, "day", "days")) \(did.count < minimumSide ? "with it ticked" : "without it")")
                } else {
                    compare = finding(scope, first: did, firstText: "", second: skipped, secondText: "", firstLabel: "Ticked", secondLabel: "Not ticked",
                                      target: target,
                                      moodBetter: { didBetter in "You feel better on days you \(didBetter ? "tick" : "don’t tick") \(name)." },
                                      symptomLess: { didLess, symptom in "You get \(symptom) less often on days you \(didLess ? "tick" : "don’t tick") \(name)." })
                }
            }
            return HabitRow(id: habit.id, name: habit.name, days: counts.filter { $0 > 0 }.count, times: counts.reduce(0, +), compare: compare)
        }
        .sorted { ($1.days, $0.name.lowercased()) < ($0.days, $1.name.lowercased()) }
    }

    // MARK: symptoms at a glance

    public enum Cell: String, Sendable { case unlogged, none, mild, moderate, severe }

    public static func band(_ severity: Int) -> Cell { severity <= 3 ? .mild : severity <= 6 ? .moderate : .severe }

    public struct GlanceRow: Equatable, Sendable, Identifiable {
        public var id: String { name.lowercased() }
        public let name: String
        public let days: Int
        /// "Mild", "Moderate", "Severe"
        public let usual: String
        /// The symptom it most often comes with
        public let often: String?
        public let cells: [Cell]
    }

    public struct Glance: Equatable, Sendable {
        public let rows: [GlanceRow]
        /// Each cell is a day, or a week when the range is over 62 days
        public let byWeek: Bool
        public let first: String
        public let last: String
        /// "Headache and nausea", "4 of 6 headache days"
        public let clusters: [Cluster]
    }

    public struct Cluster: Equatable, Sendable {
        public let names: String
        public let days: String
    }

    static let lift = 0.25
    static let minimumTogether = 3

    /// A grid per symptom, what each usually comes with, and the groups that land on the same days (symptomGlance).
    public static func symptomGlance(_ scope: Scope) -> Glance {
        let range = days(scope.from, scope.to)
        let logged = loggedDays(scope, from: scope.from, to: scope.to)
        let loggedSet = Set(logged)
        let ranked = rankedSymptoms(scope)
        let byWeek = range.count > 62
        let step = byWeek ? 7 : 1
        let chunks = stride(from: 0, to: range.count, by: step).map { Array(range[$0..<min(range.count, $0 + step)]) }
        func on(_ symptomKey: String) -> [String] { logged.filter { hasSymptom(scope, $0, symptomKey) } }
        func rate(_ symptomKey: String) -> Double { Double(on(symptomKey).count) / Double(max(1, logged.count)) }
        let counts = Dictionary(uniqueKeysWithValues: ranked.map { ($0.key, $0.days) })
        let names = Dictionary(uniqueKeysWithValues: ranked.map { ($0.key, $0.name) })

        func partner(_ symptomKey: String) -> String? {
            let base = on(symptomKey)
            var best: (name: String, lift: Double)?
            for other in ranked where other.key != symptomKey && other.days >= minimumTogether {
                let together = base.filter { hasSymptom(scope, $0, other.key) }.count
                let gain = Double(together) / Double(max(1, base.count)) - rate(other.key)
                if together >= minimumTogether && gain >= lift && gain > (best?.lift ?? -1) { best = (other.name, gain) }
            }
            return best?.name
        }

        let rows = ranked.map { symptom -> GlanceRow in
            let severities = on(symptom.key).compactMap { scope.symptoms[$0]?[symptom.key]?.severity }
            let usual = severities.isEmpty ? "—" : band(Int((average(severities.map(Double.init))).rounded())).rawValue.capitalized
            let cells = chunks.map { chunk -> Cell in
                guard chunk.contains(where: loggedSet.contains) else { return .unlogged }
                let worst = chunk.map { scope.symptoms[$0]?[symptom.key]?.severity ?? 0 }.max() ?? 0
                return worst > 0 ? band(worst) : .none
            }
            return GlanceRow(name: symptom.name, days: symptom.days, usual: usual,
                             often: symptom.days >= minimumTogether ? partner(symptom.key) : nil, cells: cells)
        }

        // Pairs that share days beyond chance, grown into threes where every pair holds
        let pool = ranked.filter { $0.days >= minimumTogether }
        var pairs: [(first: String, second: String, lift: Double, together: Int)] = []
        for (index, one) in pool.enumerated() {
            for other in pool[(index + 1)...] {
                let (rare, common) = one.days <= other.days ? (one, other) : (other, one)
                let base = on(rare.key)
                let together = base.filter { hasSymptom(scope, $0, common.key) }.count
                let gain = Double(together) / Double(max(1, base.count)) - rate(common.key)
                if together >= minimumTogether && gain >= lift { pairs.append((rare.key, common.key, gain, together)) }
            }
        }
        func pairKey(_ first: String, _ second: String) -> String { [first, second].sorted().joined(separator: "|") }
        let pairSet = Set(pairs.map { pairKey($0.first, $0.second) })
        var used = Set<String>()
        var clusters: [Cluster] = []
        for pair in pairs.sorted(by: { ($0.lift, $0.together) > ($1.lift, $1.together) }) {
            if clusters.count >= 5 || used.contains(pair.first) || used.contains(pair.second) { continue }
            var members = [pair.first, pair.second]
            let third = pool.map(\.key)
                .filter { candidate in !members.contains(candidate) && !used.contains(candidate) && members.allSatisfy { pairSet.contains(pairKey($0, candidate)) } }
                .sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }.first
            if let third, logged.filter({ day in (members + [third]).allSatisfy { hasSymptom(scope, day, $0) } }).count >= minimumTogether {
                members.append(third)
            }
            members.forEach { used.insert($0) }
            let base = on(members[0]).count
            let together = logged.filter { day in members.allSatisfy { hasSymptom(scope, day, $0) } }.count
            let memberNames = members.map { names[$0] ?? $0 }
            let named = memberNames.count == 2 ? "\(memberNames[0]) and \(lowered(memberNames[1]))"
                : "\(memberNames[0]), \(lowered(memberNames[1])) and \(lowered(memberNames[2]))"
            clusters.append(Cluster(names: named, days: "\(together) of \(base) \(lowered(memberNames[0])) days"))
        }
        return Glance(rows: rows, byWeek: byWeek, first: range.first ?? "", last: range.last ?? "", clusters: clusters)
    }
}
