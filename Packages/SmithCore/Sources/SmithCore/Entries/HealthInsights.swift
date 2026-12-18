import Foundation

/// Health → Reports' AI insights: what the model reads (their conditions, allergies, medications
/// and the changes to them, symptoms, what the report found and Apple Health's figures) and the
/// insights it returns. Built only from what Smith may see (topics kept from AI never reach it),
/// and only when they ask for it.
public enum HealthInsights {

    /// Everything the insights are built from.
    public struct Profile: Equatable, Sendable {
        public var periodLabel: String
        public var conditions: [HealthLibrary.Listed] = []
        public var allergies: [HealthLibrary.Listed] = []
        public var medications: [HealthLibrary.Listed] = []
        /// Medical changes noted (the Changes topic)
        public var changes: [HealthLibrary.Listed] = []
        public var symptoms: [HealthCompare.GlanceRow] = []
        public var clusters: [HealthCompare.Cluster] = []
        /// The Daily Questions: label, the period's usual answer, and what it was found to go with
        public var questions: [(label: String, period: String, findings: [String])] = []
        /// Habits: name, days done, and what it was found to go with
        public var habits: [(name: String, days: Int, findings: [String])] = []
        /// Logged days of the period
        public var logged: (days: Int, of: Int) = (0, 0)
        /// Dated medication changes ("2026-11-02 Sertraline: dose 25 mg → 50 mg")
        public var medicationChanges: [String] = []
        /// Weekly averages ("Week of Dec 1: sleep 6.4 h, steps 7,210, …")
        public var weeks: [String] = []
        /// One line per day of the period (the most recent `maxDays`)
        public var days: [String] = []
        /// Their details from Apple Health (age, sex, blood type…) and its medication list
        public var appleProfile: [String: String] = [:]
        public var appleMedications: [String] = []

        public init(periodLabel: String) { self.periodLabel = periodLabel }

        public static func == (left: Profile, right: Profile) -> Bool { left.text == right.text }

        /// What the model is given, as plain sections.
        public var text: String {
            var sections: [String] = ["Period: \(periodLabel). Logged \(logged.days) of \(logged.of) days."]
            func list(_ heading: String, _ items: [HealthLibrary.Listed]) {
                guard !items.isEmpty else { return }
                sections.append(heading + "\n" + items.map { "- \($0.title)" + ($0.details.isEmpty ? "" : " (\($0.details.joined(separator: "; ")))") }.joined(separator: "\n"))
            }
            if !appleProfile.isEmpty {
                sections.append("About them, from Apple Health: " + appleProfile.keys.sorted().map { "\($0) \(appleProfile[$0]!)" }.joined(separator: ", ") + ".")
            }
            list("Conditions they have:", conditions)
            list("Allergies:", allergies)
            list("Medications and supplements:", medications)
            if !appleMedications.isEmpty {
                sections.append("Medications in Apple Health:\n" + appleMedications.map { "- \($0)" }.joined(separator: "\n"))
            }
            list("Medical changes they noted:", changes)
            if !medicationChanges.isEmpty {
                sections.append("Medication changes, dated:\n" + medicationChanges.map { "- \($0)" }.joined(separator: "\n"))
            }
            if !symptoms.isEmpty {
                sections.append("Symptoms in the period (days, usual severity, often with):\n" + symptoms.map { row in
                    "- \(row.name): \(row.days) \(row.days == 1 ? "day" : "days"), usually \(row.usual.lowercased())" + (row.often.map { ", often with \($0.lowercased())" } ?? "")
                }.joined(separator: "\n"))
            }
            if !clusters.isEmpty {
                sections.append("Symptoms that tend to come together:\n" + clusters.map { "- \($0.names) (\($0.days))" }.joined(separator: "\n"))
            }
            if !questions.isEmpty {
                sections.append("Daily answers (the period's usual answer, and what the report found it goes with):\n" + questions.map { row in
                    "- \(row.label): \(row.period)" + (row.findings.isEmpty ? "" : ". " + row.findings.joined(separator: " "))
                }.joined(separator: "\n"))
            }
            if !habits.isEmpty {
                sections.append("Habits (days done, and what the report found):\n" + habits.map { row in
                    "- \(row.name): \(row.days) \(row.days == 1 ? "day" : "days")" + (row.findings.isEmpty ? "" : ". " + row.findings.joined(separator: " "))
                }.joined(separator: "\n"))
            }
            if !weeks.isEmpty {
                sections.append("Weekly averages:\n" + weeks.map { "- \($0)" }.joined(separator: "\n"))
            }
            if !days.isEmpty {
                sections.append("Day by day (sleep is the night before; a field left out was not logged that day):\n" + days.joined(separator: "\n"))
            }
            return sections.joined(separator: "\n\n")
        }

        /// Whether there is anything to read insights from.
        public var isEmpty: Bool { symptoms.isEmpty && questions.isEmpty && habits.isEmpty && conditions.isEmpty }
    }

    public struct Insight: Codable, Equatable, Sendable, Identifiable {
        public var id: String { title }
        public let title: String
        public let body: String
    }

    /// The four parts, as asked for: a plain-language summary, trends and connections, uncertainties
    /// and limits, and doctor visit prep.
    public struct Result: Codable, Equatable, Sendable {
        /// Plain-language summary
        public let summary: String
        /// Active medications and conditions, and out-of-range or trending values
        public let keyFindings: [String]
        /// Multi-day patterns, gaps in the data, metrics that seem related
        public let trends: [Insight]
        /// Where missing context, reference ranges or measurement noise could change the picture
        public let uncertainties: [String]
        /// 5–7 focused questions for the next appointment
        public let questions: [String]
        /// Records to bring
        public let bring: [String]

        enum CodingKeys: String, CodingKey {
            case summary, trends, uncertainties, questions, bring
            case keyFindings = "key_findings"
        }
    }

    static let list: JSONValue = ["type": "array", "items": ["type": "string"]]

    public static let schema: JSONValue = ["type": "object", "properties": [
        "summary": ["type": "string"],
        "key_findings": list,
        "trends": ["type": "array", "items": ["type": "object", "properties": [
            "title": ["type": "string"], "body": ["type": "string"],
        ], "required": ["title", "body"], "additionalProperties": false]],
        "uncertainties": list,
        "questions": list,
        "bring": list,
    ], "required": ["summary", "key_findings", "trends", "uncertainties", "questions", "bring"], "additionalProperties": false]

    public static let instructions = """
    Act as a health-literacy research assistant (not a clinician). Review the de-identified health log and wearable \
    metrics you are given: conditions, allergies, medications and supplements with their dated changes, the medical \
    changes they noted, symptoms, habits, the report's findings, weekly averages, and a day-by-day table of sleep, water, \
    steps, exercise, mood, stress, symptoms, doses taken or skipped and habits ticked. Write to them as "you".

    Your job is to find what they can't see at a glance, not to recap. Work from the day-by-day table and the weekly \
    averages, and check, among others:
    - delayed effects: what tends to come one or two days after something (a short night, a hard workout, a high-stress \
    day, a skipped dose, low water) and what tends to come before a symptom or a low-mood day;
    - medications: symptoms or sleep on days after a skipped or late dose, and what shifted in the weeks before against \
    the weeks after each dated medication change or noted change;
    - drift: what is getting better or worse week to week;
    - rhythms: weekdays against weekends, streaks, and runs of bad days and what started them;
    - thresholds and combinations: a level of sleep, steps or water below which a symptom shows up more, and pairs \
    (short sleep with high stress) that go with worse days than either alone;
    - their conditions and medications: whether a pattern fits a known side effect of something they take or something \
    known to affect a condition they have, and anything their allergies bear on.

    1. Plain-language summary (summary, key_findings): two or three sentences on the period, then a short list of the \
    key findings: active medications and conditions, and any out-of-range or trending values.
    2. Trends & connections (trends): three to six things you found, each a short title and two to four sentences \
    giving the counts behind it ("5 of your 7 headache days came after a night under 6 hours; 3 of the 16 other days \
    did"). Each must be something the report's findings don't already say. Include gaps in the data that hide a \
    pattern (a symptom never logged with its severity, sleep missing on weekends).
    3. Uncertainties & limits (uncertainties): where missing context, reference ranges, few days, or measurement noise \
    (a phone or watch's step and sleep counts) could change the picture.
    4. Doctor visit prep: questions is 5 to 7 focused questions for their next appointment, built on what you found; \
    bring is a brief checklist of records to bring.

    Rules:
    - Only what the log shows. Never invent figures; every number you give must come from the table. A pattern on fewer \
    than three occurrences is named as tentative or left out.
    - Never restate a single figure or an average as a finding. If nothing holds up for a check, leave it out rather \
    than fill space; if too little is logged to find anything, say what to log and for how long.
    - Links, not causes: "goes with", "comes before", "lines up with", never "causes".
    - Never diagnose anything new and never tell them to start, stop or change a medication: those belong in questions.
    - Plain, direct words, as an equal. No hedging filler, no reassurance, no praise, no wellness language ("that's \
    valid", "that matters", "be gentle with yourself", "listen to your body"), and never make their life or their \
    efforts sound small.
    """

    public static func request(model: ClaudeModel, profile: Profile, names: [String] = []) -> ClaudeRequest {
        var request = ClaudeRequest(model: model, maxTokens: 8000, effort: "high", system: [SystemBlock(instructions)],
                                    messages: [["role": "user", "content": .string(deidentified(profile.text, names: names))]],
                                    jsonSchema: schema)
        request.countsRefusals = false
        return request
    }

    public static func parse(_ text: String) -> Result? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let result = try? JSONDecoder().decode(Result.self, from: Data(text[start...end].utf8)) else { return nil }
        return result
    }

    // MARK: de-identifying

    /// What is sent, with identifiers taken out: their own name (`names`: their name as Chronicles has
    /// it), a date of birth (its year kept), street addresses, medical record and insurance numbers,
    /// providers' names, phone numbers, emails, and any other long run of digits. Dates of what
    /// happened (a medication started, a change made) stay: the trends need them.
    public static func deidentified(_ text: String, names: [String]) -> String {
        var scrubbed = text
        func replace(_ pattern: String, _ template: String, caseInsensitive: Bool = true) {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return }
            scrubbed = expression.stringByReplacingMatches(in: scrubbed, range: NSRange(scrubbed.startIndex..., in: scrubbed), withTemplate: template)
        }
        // A date of birth: only its year
        let date = #"(?:\d{1,2}[/.-]\d{1,2}[/.-](\d{4})|(\d{4})-\d{1,2}-\d{1,2}|[A-Za-z]{3,9}\.? \d{1,2},? (\d{4})|\d{1,2} [A-Za-z]{3,9},? (\d{4}))"#
        replace(#"\b(DOB|D\.O\.B\.?|date of birth|birth ?date|born( on)?)\s*[:\-]?\s*"# + date, "$1 $2$3$4$5")
        // Record, insurance and other identifying numbers (an id has a digit in it)
        let identifier = #"(?=[A-Z-]*\d)[A-Z0-9][A-Z0-9-]{3,}"#
        replace(#"\b(MRN|medical record(?: number| no\.?| #)?|patient (?:id|number|no\.?)|chart (?:number|no\.?|#))\s*[:#]?\s*"# + identifier, "$1 [removed]")
        replace(#"\b((?:member|policy|group|subscriber|insurance|plan|medicare|medicaid)(?: id| number| no\.?| #)?)\s*[:#]?\s*"# + identifier, "$1 [removed]")
        replace(#"\b\d{3}-\d{2}-\d{4}\b"#, "[removed]")
        replace(#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, "[email removed]")
        replace(#"(\+?1[ .-]?)?\(?\b\d{3}\)?[ .-]\d{3}[ .-]\d{4}\b"#, "[phone removed]")
        // Street addresses (a number, capitalised words and a street word), with any unit after them
        replace(#"\b\d{1,6} (?:[A-Z][\w'.-]* ){1,4}(?:Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Lane|Ln|Drive|Dr|Court|Ct|Way|Place|Pl|Terrace|Parkway|Pkwy|Highway|Hwy|Circle|Cir)\b\.?(?:,? (?:Apt|Apartment|Suite|Ste|Unit|#)\.? ?[\w-]+)?"#,
                "[address removed]", caseInsensitive: false)
        replace(#"\bP\.? ?O\.? Box \d+"#, "[address removed]")
        // Providers: by title ("Dr. Patel", "Nurse Kim Lee") or by credentials ("Ana Ruiz, MD")
        replace(#"\b(?:Dr|DR|Doctor|Prof|Professor|Nurse|NP|PA)\.? ?[A-Z][\w'-]+(?: [A-Z][\w'-]+)?"#, "[provider]", caseInsensitive: false)
        replace(#"\b[A-Z][\w'-]+(?: [A-Z]\.?)?(?: [A-Z][\w'-]+)?,? (?:MD|M\.D\.|DO|NP|RN|PA-C|DDS|DPM|PhD)\b"#, "[provider]", caseInsensitive: false)
        // Their own name, each part of it
        for part in names.flatMap({ $0.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "-" }) }).map(String.init) where part.count >= 2 {
            replace(#"\b"# + NSRegularExpression.escapedPattern(for: part) + #"\b"#, "[name]")
        }
        // Any other long run of digits (an id of some kind; figures here are short or have commas)
        replace(#"\b\d{7,}\b"#, "[number removed]")
        return scrubbed
    }

    /// The profile from what Smith holds, for a period.
    /// The most days the table carries (a year would be too long to send; weekly averages cover it).
    public static let maxDays = 120

    public static func profile(_ all: [LiveEntry], topics: [Int: String], habits: [Habit], from: String, to: String,
                               today: String, periodLabel: String, medications: [Medication] = [], doseLogs: [DoseLog] = []) -> Profile {
        let scope = HealthCompare.scope(all, topics: topics, from: from, to: to, today: today)
        var profile = Profile(periodLabel: periodLabel)
        profile.conditions = HealthLibrary.conditions(all, topics: topics)
        profile.allergies = HealthLibrary.allergies(all, topics: topics)
        profile.medications = HealthLibrary.medications(all, topics: topics)
        profile.changes = Array(HealthLibrary.changes(all, topics: topics).prefix(20))
        let glance = HealthCompare.symptomGlance(scope)
        profile.symptoms = Array(glance.rows.prefix(15))
        profile.clusters = glance.clusters
        let coverage = HealthCompare.coverage(scope)
        profile.logged = (coverage.logged, coverage.days)
        // What each answer and habit goes with: mood, and each of the five most frequent symptoms
        let targets: [HealthCompare.Target] = [.mood] + HealthCompare.rankedSymptoms(scope).prefix(5).map { .symptom(key: $0.key, name: $0.name) }
        let byTarget = targets.map { HealthCompare.questionRows(scope, target: $0) }
        profile.questions = HealthCompare.questionRows(scope, target: nil).map { row in
            let findings = byTarget.compactMap { rows in rows.first { $0.question == row.question }?.compare?.sentence }
                .filter { !$0.contains("about the same") && !$0.contains("about as often") }
            return (row.label, row.period, findings)
        }
        profile.medicationChanges = medicationChanges(all, topics: topics)
        let end = min(to, today)
        let dayList = HealthCompare.days(max(from, Day.addDays(end, -(maxDays - 1))), end)
        let sessions = HealthLibrary.exerciseSessions(all, topics: topics)
        // Every day's check-in, Apple Health included, and what they ate
        let checkIns = WellnessDay.oneADay(all.filter { $0.metadata["_widgetType"]?.string == "wellness-checkin" }
            .compactMap { WellnessDay(entryID: String($0.id), fields: $0.metadata["_customFields"] ?? [:]) })
        let appleByDay = Dictionary(checkIns.map { ($0.date, $0.appleHealth) }, uniquingKeysWith: { first, second in first.merging(second) { _, new in new } })
        if let latest = checkIns.filter({ !$0.appleHealthProfile.isEmpty || !$0.appleHealthMedications.isEmpty }).max(by: { $0.date < $1.date }) {
            profile.appleProfile = latest.appleHealthProfile
            profile.appleMedications = latest.appleHealthMedications
        }
        let foods = Dictionary(grouping: HealthLibrary.foodRows(all, topics: topics), by: \.day).mapValues { rows in rows.map { row in
            (row.meal == "Food" ? "" : row.meal.lowercased() + ": ") + row.item } }
        profile.days = dayList.compactMap { dayLine($0, scope: scope, sessions: sessions, habits: habits, medications: medications, doseLogs: doseLogs,
                                                     foods: foods[$0] ?? [], appleHealth: appleByDay[$0] ?? [:]) }
        profile.weeks = weekLines(HealthCompare.days(from, end), scope: scope)
        let habitsByTarget = targets.map { HealthCompare.habitRows(scope, habits: habits, target: $0) }
        profile.habits = HealthCompare.habitRows(scope, habits: habits, target: nil).map { row in
            let findings = habitsByTarget.compactMap { rows in rows.first { $0.id == row.id }?.compare?.sentence }
                .filter { !$0.contains("about the same") && !$0.contains("about as often") }
            return (row.name, row.days, findings)
        }
        return profile
    }

    // MARK: the raw days

    static func one(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value) }

    /// One day: "Tue 2026-12-02 | sleep 6.5 h, rested Fair | water 5 | steps 8,421 | exercise 30 min (Running) | mood Good |
    /// stress High | symptoms: Headache 7, Nausea 3 | doses: Sertraline 08:00 taken, 20:00 skipped | habits: Walk"; nil when nothing.
    static func dayLine(_ day: String, scope: HealthCompare.Scope, sessions: [HealthLibrary.ExerciseSession], habits: [Habit],
                        medications: [Medication], doseLogs: [DoseLog], foods: [String] = [], appleHealth: [String: String] = [:]) -> String? {
        var parts: [String] = []
        let answers = scope.inventory[day]?.answers ?? [:]
        func number(_ question: HealthCompare.Question) -> Double? { answers[question]?.number }
        func word(_ question: HealthCompare.Question, _ words: [String]) -> String? { number(question).flatMap { HealthCompare.word(words, $0) } }
        var sleep: [String] = []
        if let hours = number(.sleep) { sleep.append("sleep \(one(hours)) h") }
        if let rested = word(.rested, HealthCompare.restedWords) { sleep.append("rested \(rested.lowercased())") }
        if answers[.woke] == .yes(true) { sleep.append("woke in the night") }
        if !sleep.isEmpty { parts.append(sleep.joined(separator: ", ")) }
        if let water = number(.water) { parts.append("water \(one(water)) glasses") }
        if let steps = number(.steps) { parts.append("steps \(HealthCompare.counted(steps))") }
        let todays = sessions.filter { $0.day == day }
        if !todays.isEmpty {
            parts.append("exercise " + todays.map { "\(Int($0.minutes.rounded())) min \($0.activity.lowercased())" }.joined(separator: " + "))
        }
        if let mood = word(.day, HealthCompare.moodWords) { parts.append("mood \(mood.lowercased())") }
        if let stress = word(.stress, HealthCompare.stressWords) { parts.append("stress \(stress.lowercased())") }
        if let work = word(.work, HealthCompare.qualityWords) { parts.append("work day \(work.lowercased())") }
        if let social = word(.social, HealthCompare.qualityWords) { parts.append("social \(social.lowercased())") }
        if case .eating(let eating)? = answers[.eating] { parts.append("ate \(HealthCompare.eatingWords[eating]?.lowercased() ?? eating)") }
        let meals = [("breakfast", HealthCompare.Question.breakfast), ("lunch", .lunch), ("dinner", .dinner)]
            .filter { answers[$0.1] == .yes(false) }.map { "no \($0.0)" }
        if !meals.isEmpty { parts.append(meals.joined(separator: ", ")) }
        let symptoms = (scope.symptoms[day] ?? [:]).values.sorted { $0.severity > $1.severity }.map { "\($0.name) \($0.severity)/10" }
        if !symptoms.isEmpty { parts.append("symptoms: " + symptoms.joined(separator: ", ")) }
        let names = Dictionary(medications.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let doses = doseLogs.filter { $0.date == day && $0.status != "pending" }.sorted { $0.scheduledTime < $1.scheduledTime }
            .map { "\(names[$0.medicationID] ?? "a medication") \($0.asNeeded ? "as needed" : String($0.scheduledTime.prefix(5))) \($0.status)" }
        if !doses.isEmpty { parts.append("doses: " + doses.joined(separator: ", ")) }
        let ticked = habits.filter { $0.count(on: day) > 0 }.map(\.name)
        if !ticked.isEmpty { parts.append("habits: " + ticked.joined(separator: ", ")) }
        if !foods.isEmpty { parts.append("ate: " + foods.joined(separator: "; ")) }
        if !appleHealth.isEmpty { parts.append("Apple Health: " + AppleHealthMetrics.phrases(appleHealth).joined(separator: ", ")) }
        guard !parts.isEmpty else { return nil }
        let weekday = HealthCompare.weekdayNames[Day.weekday(day) % 7]
        return "\(weekday) \(day) | " + parts.joined(separator: " | ")
    }

    /// Averages per week (Monday on), for drift over the whole period.
    static func weekLines(_ days: [String], scope: HealthCompare.Scope) -> [String] {
        var weeks: [(start: String, days: [String])] = []
        for day in days {
            if weeks.isEmpty || Day.weekday(day) == 2 { weeks.append((day, [])) }
            weeks[weeks.count - 1].days.append(day)
        }
        return weeks.compactMap { week in
            func average(_ question: HealthCompare.Question) -> Double? {
                let values = week.days.compactMap { scope.inventory[$0]?.answers[question]?.number }
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            }
            var parts: [String] = []
            if let sleep = average(.sleep) { parts.append("sleep \(String(format: "%.1f", sleep)) h") }
            if let steps = average(.steps) { parts.append("steps \(HealthCompare.counted(steps))") }
            if let water = average(.water) { parts.append("water \(String(format: "%.1f", water))") }
            if let minutes = average(.exerciseMinutes) { parts.append("exercise \(Int(minutes.rounded())) min a day") }
            if let mood = average(.day) { parts.append("mood \(String(format: "%.1f", mood))/5") }
            if let stress = average(.stress) { parts.append("stress \(String(format: "%.1f", stress))/5") }
            let symptomDays = week.days.filter { !(scope.symptoms[$0]?.isEmpty ?? true) }.count
            parts.append("\(symptomDays) of \(week.days.count) days with a symptom")
            return "Week of \(week.start): " + parts.joined(separator: ", ")
        }
    }

    /// Medication changes as Chronicles records them on each medication (`_changes`), dated, oldest first.
    static func medicationChanges(_ all: [LiveEntry], topics: [Int: String]) -> [String] {
        HealthLibrary.entries(all, topics: topics, kind: .medication).flatMap { entry -> [(String, String)] in
            let fields = HealthLibrary.fields(entry)
            let name = HealthLibrary.string(fields["medicationName"]).isEmpty ? HealthLibrary.firstLine(entry) : HealthLibrary.string(fields["medicationName"])
            return (fields["_changes"]?.array ?? []).compactMap { change in
                let date = HealthLibrary.string(change["date"])
                let kind = HealthLibrary.string(change["kind"])
                guard Day.isValid(String(date.prefix(10))), !kind.isEmpty else { return nil }
                let from = HealthLibrary.string(change["from"]), to = HealthLibrary.string(change["to"])
                let what: String
                switch kind {
                case "started": what = "started"
                case "stopped": what = "stopped"
                default: what = "\(kind) " + [from, to].filter { !$0.isEmpty }.joined(separator: " → ")
                }
                return (String(date.prefix(10)), "\(String(date.prefix(10))) \(name): \(what.trimmingCharacters(in: .whitespaces))")
            }
        }
        .sorted { $0.0 < $1.0 }.map(\.1)
    }
}
