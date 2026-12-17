import Foundation

/// One control in a built-in kind's form, by the field it fills (Chronicles' names and value types).
public enum KindControl: Equatable, Sendable {
    /// Pills, one chosen: a text field.
    case chips(key: String, options: [KindOption])
    /// A task's status pills, which set its four status flags (taskFieldsForStatus).
    case taskStatus
    /// A milestone's status pills, which also set `isCompleted`.
    case milestoneStatus
    /// A date, and a time beside it when `timeKey` is given: "2026-12-10" and "14:30".
    case dateTime(caption: String?, dateKey: String, timeKey: String?)
    case text(key: String, placeholder: String)
    case longText(key: String, placeholder: String)
    /// A number, with words before it (`caption`) or after it (`unit`). `asText`: kept as text
    /// ("30"), as Chronicles keeps durations and calories.
    case number(key: String, placeholder: String, caption: String? = nil, unit: String?, asText: Bool)
    /// An amount of money, "$" before it, kept as typed ("15.99").
    case money(key: String)
    /// A 1–10 scale with its word (Mild, Moderate, Severe).
    case severity(key: String)
    case toggle(key: String, caption: String)
    /// Times of day, as many as wanted ("08:00").
    case times(key: String)
    /// Days of the week, 0 = Sunday.
    case weekdays(key: String)
    /// How many times: a − and + around the number (1 to 35).
    case counter(key: String)
    /// A list of {id, name, amount} (a routine's exercises), with a box to add one.
    case itemList(key: String, namePlaceholder: String, amountPlaceholder: String, addPlaceholder: String)
    /// A training plan's categories: each a name and the activities that count toward it.
    case trainingCategories(key: String)
    /// A training plan's phases: each a name, its weeks, and hours for each category.
    case trainingPhases(key: String, categoriesKey: String)
    /// A menu plan's week: seven days from its start, a meal for each of breakfast, lunch, dinner and snack.
    case menuWeek(weekKey: String, daysKey: String)
    /// Stars, 0 to 5 in halves.
    case rating(key: String)
    /// How far through, 0–100%, with its word ("45% read").
    case percent(key: String, verbKey: String)
    /// Tags, as the entry's own tags are added.
    case tags(key: String)
    /// Pills, one chosen or none: the chosen one tapped again clears it ("").
    case clearableChips(key: String, options: [KindOption])
    /// A list of {id, text} lines edited in place, with a box to add one: with round ticks
    /// ({id, text, done}: priorities) or without (wins).
    case checklist(key: String, noun: String, ticks: Bool)
    /// A shopping list's items: {id, name, category, checked}, each ticked off, named and filed by aisle.
    case shoppingItems(key: String)
    /// A recipe's ingredients: {id, amount, name}; "2 cups rice" added is split into the two.
    case ingredients(key: String)
    /// A recipe's method: numbered steps {id, title, text}.
    case steps(key: String)
    /// Links to other entries by id (a list's recipes, a recipe's lists): chips with ×, and the rest to link.
    case links(key: String, options: [KindOption], addLabel: String, emptyText: String)
    /// A number stepped down and up from 0 (glasses of water, hours of sleep).
    case stepper(key: String, maximum: Double, step: Double, unit: String)
    /// The mood of a wellness check-in: the 1–5 scale (moodScore) or a word beside it (moodWord), one or the other.
    case mood
    /// 1–5 as five joined buttons named by `words`; the chosen one tapped again clears it (0).
    case scale(key: String, words: [String])
    /// Yes, No, or not answered (null).
    case yesNo(key: String)
    /// An empty training plan's offer to start from the mountaineering template.
    case trainingTemplate
    /// A media item's cover, and Find cover & details (which fills the blank details too).
    case mediaCover
}

public struct KindOption: Equatable, Sendable {
    public let value: String
    public let label: String
    public init(_ value: String, _ label: String) { self.value = value; self.label = label }
}

/// When a row or control shows, by what is filled in now.
public enum KindCondition: Equatable, Sendable {
    case always
    case isTrue(String)
    case isFalse(String)
    case isNotEmpty(String)
    case equals(String, String)
    case notEquals(String, String)
    /// A list that has nothing in it yet.
    case isEmptyList(String)
    indirect case allOf([KindCondition])

    public func holds(_ values: [String: JSONValue]) -> Bool {
        switch self {
        case .always: return true
        case .isTrue(let key): return values[key]?.bool == true
        case .isFalse(let key): return values[key]?.bool != true
        case .isNotEmpty(let key): return !(values[key]?.string ?? "").isEmpty
        case .equals(let key, let expected): return values[key]?.string == expected
        case .notEquals(let key, let unwanted): return values[key]?.string != unwanted
        case .isEmptyList(let key): return (values[key]?.array ?? []).isEmpty
        case .allOf(let conditions): return conditions.allSatisfy { $0.holds(values) }
        }
    }
}

/// One row of a kind's form: its name in the label column, and its controls one under another.
public struct KindRow: Equatable, Sendable {
    public let label: String
    public let controls: [(control: KindControl, when: KindCondition)]
    public let when: KindCondition

    public init(_ label: String, when: KindCondition = .always, _ controls: [KindControl]) {
        self.label = label; self.when = when; self.controls = controls.map { ($0, .always) }
    }
    public init(_ label: String, when: KindCondition = .always, conditional controls: [(KindControl, KindCondition)]) {
        self.label = label; self.when = when; self.controls = controls.map { (control: $0.0, when: $0.1) }
    }

    public static func == (left: KindRow, right: KindRow) -> Bool {
        left.label == right.label && left.when == right.when
            && left.controls.map(\.control) == right.controls.map(\.control) && left.controls.map(\.when) == right.controls.map(\.when)
    }
}

/// The forms of Chronicles' built-in kinds, as its quick entry shows them (the
/// components/molecules/fields forms): their rows in order, and the values a new entry
/// starts with (EntryForm's defaults).
public enum KindForms {
    public static let notes = KindRow("Notes", [.longText(key: "notes", placeholder: "Additional details")])

    static let repeatOptions = [KindOption("", "Never"), KindOption("daily", "Daily"), KindOption("weekly", "Weekly"),
                                KindOption("monthly", "Monthly"), KindOption("yearly", "Yearly")]

    /// An event's or meeting's When, Repeats and Where.
    static let calendarRows: [KindRow] = [
        KindRow("When", conditional: [
            (.toggle(key: "allDay", caption: "All day"), .always),
            (.dateTime(caption: "Starts", dateKey: "startDate", timeKey: "startTime"), .isFalse("allDay")),
            (.dateTime(caption: "Starts", dateKey: "startDate", timeKey: nil), .isTrue("allDay")),
            (.dateTime(caption: "Ends", dateKey: "endDate", timeKey: "endTime"), .isFalse("allDay")),
            (.dateTime(caption: "Ends", dateKey: "endDate", timeKey: nil), .isTrue("allDay")),
        ]),
        KindRow("Repeats", conditional: [
            (.chips(key: "repeat", options: repeatOptions), .always),
            (.number(key: "repeatEvery", placeholder: "1", caption: "Every", unit: nil, asText: true), .isNotEmpty("repeat")),
            (.weekdays(key: "repeatDays"), .equals("repeat", "weekly")),
            (.dateTime(caption: "Until", dateKey: "repeatUntil", timeKey: nil), .isNotEmpty("repeat")),
        ]),
        KindRow("Where", [
            .text(key: "location", placeholder: "Venue name"),
            .text(key: "address", placeholder: "Full address"),
            .text(key: "phone", placeholder: "Contact number"),
        ]),
    ]

    /// A condition's status, as the Conditions form offers it.
    public static let conditionStatuses = [KindOption("active", "Active"), KindOption("managed", "Managed"),
                                           KindOption("remission", "In remission"), KindOption("resolved", "Resolved")]


    public static let exerciseTypes = [
        KindOption("walking", "Walking"), KindOption("running", "Running"), KindOption("cycling", "Cycling"),
        KindOption("swimming", "Swimming"), KindOption("strength", "Strength Training"), KindOption("yoga", "Yoga"),
        KindOption("balance", "Balance"), KindOption("breathing", "Breathing"), KindOption("cardio", "Cardio"), KindOption("other", "Other"),
    ]

    /// What some forms offer from the rest of their data: the recipes for a meal, and the
    /// training plans' categories for a routine or an exercise.
    public struct Context: Equatable, Sendable {
        public var recipes: [RecipeRef]
        public var trainingCategories: [String]
        /// The active shopping lists (entry id, title), for a recipe to link.
        public var shoppingLists: [KindOption]
        public init(recipes: [RecipeRef] = [], trainingCategories: [String] = [], shoppingLists: [KindOption] = []) {
            self.recipes = recipes; self.trainingCategories = trainingCategories; self.shoppingLists = shoppingLists
        }
    }

    /// The Training row, when there are training plans: the category a session counts toward.
    static func trainingRow(_ context: Context) -> [KindRow] {
        guard !context.trainingCategories.isEmpty else { return [] }
        return [KindRow("Training", [.chips(key: "trainingCategory",
                                            options: [KindOption("", "None")] + context.trainingCategories.map { KindOption($0, $0) })])]
    }

    /// A kind's rows, in order; nil for a kind whose form isn't in the quick entry yet.
    public static func rows(for kind: EntryKind, context: Context = Context()) -> [KindRow]? {
        switch kind {
        case .task:
            return [
                KindRow("Priority", [.chips(key: "priority", options: [KindOption("none", "None"), KindOption("low", "Low"),
                    KindOption("medium", "Medium"), KindOption("high", "High"), KindOption("urgent", "Urgent")])]),
                KindRow("Status", [.taskStatus]),
                KindRow("When", conditional: [
                    (.toggle(key: "allDay", caption: "All day"), .always),
                    (.dateTime(caption: "Starts", dateKey: "scheduledDate", timeKey: "scheduledTime"), .isFalse("allDay")),
                    (.dateTime(caption: "Starts", dateKey: "scheduledDate", timeKey: nil), .isTrue("allDay")),
                    (.dateTime(caption: "Deadline", dateKey: "deadline", timeKey: "deadlineTime"), .isFalse("allDay")),
                    (.dateTime(caption: "Deadline", dateKey: "deadline", timeKey: nil), .isTrue("allDay")),
                ]),
                KindRow("Time estimate", [.number(key: "estimatedMinutes", placeholder: "0", unit: "min", asText: false)]),
                notes,
            ]
        case .goal:
            return [
                KindRow("Status", [.chips(key: "goalStatus", options: [KindOption("new", "New"), KindOption("planned", "Planned"),
                    KindOption("in_progress", "In progress"), KindOption("paused", "Paused"), KindOption("completed", "Achieved")])]),
                KindRow("When", [.dateTime(caption: "Start", dateKey: "startOn", timeKey: nil), .dateTime(caption: "Target", dateKey: "targetDate", timeKey: nil)]),
                notes,
            ]
        case .milestone:
            return [
                KindRow("Status", [.milestoneStatus]),
                KindRow("When", [.dateTime(caption: "Start", dateKey: "startOn", timeKey: nil), .dateTime(caption: "Target", dateKey: "targetDate", timeKey: nil)]),
                notes,
            ]
        case .habit:
            return [
                KindRow("Target", [.counter(key: "targetCount"), .chips(key: "targetPeriod", options: [KindOption("day", "Each day"), KindOption("week", "Each week")])]),
                KindRow("Days", [.weekdays(key: "days")]),
                KindRow("Active", [.toggle(key: "isActive", caption: "Keeping this habit")]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "Why it matters, how you do it")]),
            ]
        case .food:
            return [
                KindRow("When", [
                    .chips(key: "mealType", options: [KindOption("breakfast", "Breakfast"), KindOption("lunch", "Lunch"), KindOption("dinner", "Dinner"),
                        KindOption("snack", "Snack"), KindOption("supplement", "Supplement"), KindOption("medication", "Medication")]),
                    .dateTime(caption: nil, dateKey: "consumedDate", timeKey: "consumedTime"),
                ]),
                KindRow("Calories", [.number(key: "calories", placeholder: "0", unit: "kcal", asText: true)]),
                KindRow("Ingredients", [.text(key: "ingredients", placeholder: "Comma-separated (eggs, toast, bacon)")]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "Additional notes")]),
            ]
        case .medication:
            return [
                KindRow("Dosage", [.text(key: "dosage", placeholder: "e.g. 500mg")]),
                KindRow("How often", [.chips(key: "frequency", options: [KindOption("once_daily", "Once daily"), KindOption("twice_daily", "Twice daily"),
                    KindOption("as_needed", "As needed"), KindOption("weekly", "Weekly")])]),
                KindRow("Reminders", when: .notEquals("frequency", "as_needed"), [.times(key: "scheduleTimes")]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "e.g. Take with food")]),
                KindRow("Currently taking", [.toggle(key: "isActive", caption: "Currently taking")]),
            ]
        case .symptom:
            return [
                KindRow("When", [.dateTime(caption: nil, dateKey: "occurredDate", timeKey: "occurredTime"),
                                 .number(key: "duration", placeholder: "Lasted", unit: "min", asText: true)]),
                KindRow("Severity", [.severity(key: "severity")]),
                KindRow("Impact", [.text(key: "impact", placeholder: "What did it stop you doing?")]),
                KindRow("Flare", [.toggle(key: "flare", caption: "Part of a flare")]),
                KindRow("Recovery", when: .isTrue("flare"), [.text(key: "flareRecovery", placeholder: "How long did recovery take? e.g. 3 days")]),
                KindRow("What helped", when: .isTrue("flare"), [.text(key: "flareHelped", placeholder: "Rest, heat, a medication…")]),
                notes,
            ]
        case .allergy:
            return [
                KindRow("Reaction", [.text(key: "reaction", placeholder: "e.g. Hives, Swelling, Difficulty breathing")]),
                KindRow("When", [.dateTime(caption: nil, dateKey: "occurredDate", timeKey: "occurredTime")]),
                notes,
            ]
        case .exercise:
            return [
                KindRow("Activity", [.chips(key: "exerciseType", options: exerciseTypes)]),
                KindRow("Intensity", [.chips(key: "intensity", options: [KindOption("low", "Easy"), KindOption("medium", "Medium"), KindOption("high", "Hard")])]),
                KindRow("Stats", [
                    .number(key: "duration", placeholder: "0", unit: "min", asText: true),
                    .number(key: "distance", placeholder: "0", unit: nil, asText: true),
                    .chips(key: "distanceUnit", options: [KindOption("miles", "mi"), KindOption("km", "km")]),
                    .number(key: "calories", placeholder: "0", unit: "kcal", asText: true),
                ]),
            ] + trainingRow(context) + [
                KindRow("When", [.dateTime(caption: nil, dateKey: "performedDate", timeKey: "performedTime")]),
                notes,
            ]
        case .event:
            return calendarRows + [notes]
        case .meeting:
            return [KindRow("About", [.text(key: "meetingTopic", placeholder: "What is the meeting about?"),
                                      .text(key: "attendees", placeholder: "Attendees — comma-separated names")])]
                + calendarRows + [notes]
        case .change:
            return [
                KindRow("When", [.dateTime(caption: nil, dateKey: "changeDate", timeKey: "changeTime")]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "Why, or anything to remember about it")]),
            ]
        case .condition:
            return [
                KindRow("Since", [.text(key: "since", placeholder: "When it started, e.g. 2019 or March 2024")]),
                KindRow("Status", [.clearableChips(key: "status", options: conditionStatuses)]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "Treatment, what makes it better or worse, anything to remember")]),
            ]
        case .timeTracking:
            return [KindRow("Notes", [.longText(key: "notes", placeholder: "What it's for, rates, anything to remember")])]
        case .routine:
            return [
                KindRow("Activity", [.chips(key: "exerciseType", options: exerciseTypes)]),
                KindRow("Duration", [.number(key: "duration", placeholder: "0", unit: "min", asText: true)]),
                KindRow("Days & times", [.times(key: "scheduleTimes"), .weekdays(key: "days"), .toggle(key: "isActive", caption: "On my schedule")]),
            ] + trainingRow(context) + [
                KindRow("Exercises", [.itemList(key: "items", namePlaceholder: "Exercise", amountPlaceholder: "5 min / 3 × 10",
                                                addPlaceholder: "+ Add an exercise, e.g. Pigeon pose 2 min")]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "e.g. Hold each pose for five breaths")]),
            ]
        case .trainingPlan:
            return [
                KindRow("Template", when: .allOf([.isEmptyList("categories"), .isEmptyList("phases")]), [.trainingTemplate]),
                KindRow("Active", [.toggle(key: "isActive", caption: "Active plan")]),
                KindRow("When", [.dateTime(caption: "Starts", dateKey: "startDate", timeKey: nil), .dateTime(caption: "Goal", dateKey: "eventDate", timeKey: nil)]),
                KindRow("Categories", [.trainingCategories(key: "categories")]),
                KindRow("Phases", [.trainingPhases(key: "phases", categoriesKey: "categories")]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "e.g. Route, gear, who’s climbing")]),
            ]
        case .media:
            return [
                KindRow("Type", [.chips(key: "mediaType", options: mediaTypes.map { KindOption($0.value, $0.label) })]),
                KindRow("Details", conditional: [(KindControl.mediaCover, KindCondition.always)] + mediaTypes.map { type in
                    (KindControl.text(key: "creator", placeholder: type.creator), KindCondition.equals("mediaType", type.value))
                } + [
                    (.text(key: "album", placeholder: "For a song, the album it’s on"), .equals("mediaType", "music")),
                    (.text(key: "season", placeholder: "Season 2"), .equals("mediaType", "tv")),
                    (.text(key: "year", placeholder: "Year"), .always),
                    (.text(key: "genre", placeholder: "Genre"), .always),
                    (.text(key: "link", placeholder: "A page about it — Goodreads, IMDb…"), .always),
                ]),
                KindRow("Shelf", conditional: mediaTypes.map { type in
                    (KindControl.chips(key: "shelf", options: shelves(for: type.value)), KindCondition.equals("mediaType", type.value))
                }),
                KindRow("Progress", when: .notEquals("shelf", "done"), [.percent(key: "progress", verbKey: "mediaType")]),
                KindRow("Rating", [.rating(key: "rating")]),
                KindRow("Tags", [.tags(key: "tags")]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "What did you think?")]),
            ]
        case .menuPlan:
            return [KindRow("Week starting", [.menuWeek(weekKey: "weekStart", daysKey: "days")])]
        case .recipe:
            return [
                KindRow("Description", [.text(key: "description", placeholder: "A short, appetizing one-liner…")]),
                KindRow("Details", [
                    .clearableChips(key: "category", options: recipeCategories),
                    .text(key: "cuisine", placeholder: "Cuisine, e.g. Italian"),
                    .number(key: "servings", placeholder: "4", caption: "Servings", unit: nil, asText: true),
                    .number(key: "prepTime", placeholder: "10", caption: "Prep time", unit: "min", asText: true),
                    .number(key: "cookTime", placeholder: "20", caption: "Cook time", unit: "min", asText: true),
                    .number(key: "calories", placeholder: "320", caption: "Calories", unit: "kcal", asText: true),
                ]),
                KindRow("Difficulty", [.clearableChips(key: "difficulty", options: [KindOption("easy", "Easy"), KindOption("medium", "Medium"), KindOption("hard", "Hard")])]),
                KindRow("Ingredients", [.ingredients(key: "ingredients")]),
                KindRow("Method", [.steps(key: "steps")]),
                KindRow("Shopping lists", [.links(key: "linkedShoppingListIds", options: context.shoppingLists,
                                                  addLabel: "Link a list", emptyText: "No shopping lists to link yet.")]),
            ]
        case .shoppingList:
            return [
                KindRow("Items", [.shoppingItems(key: "items")]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "General notes for this shopping list")]),
                KindRow("Recipes", [.links(key: "linkedRecipeIds", options: context.recipes.map { recipe in KindOption(recipe.id, recipe.name) },
                                           addLabel: "Link a recipe", emptyText: "No recipes yet.")]),
            ]
        case .priorities:
            return [KindRow("Priorities", [.checklist(key: "priorities", noun: "priority", ticks: true)])]
        case .wins:
            return [KindRow("Wins", [.checklist(key: "wins", noun: "win", ticks: false)])]
        case .wellness:
            return [
                KindRow("Water", [.stepper(key: "waterGlasses", maximum: 20, step: 1, unit: "glasses")]),
                KindRow("Sleep", [.stepper(key: "sleepHours", maximum: 12, step: 0.5, unit: "hours")]),
                KindRow("Mood", [.mood]),
                KindRow("Cycle", [.clearableChips(key: "flowIntensity", options: [KindOption("light", "Light"), KindOption("medium", "Medium"), KindOption("heavy", "Heavy")])]),
                KindRow("Rested when you woke", [.scale(key: "sleepQuality", words: WellnessDay.rested)]),
                KindRow("Woke in the night", [.yesNo(key: "wokeAtNight")]),
                KindRow("Did you dream?", [.yesNo(key: "dreamed")]),
                KindRow("Ate today", [.clearableChips(key: "eating", options: [KindOption("too_little", "Too little"), KindOption("just_right", "Just right"), KindOption("too_much", "Too much")])]),
                KindRow("Work day", [.scale(key: "workDay", words: WellnessDay.quality)]),
                KindRow("Social time", [.scale(key: "social", words: WellnessDay.quality)]),
                KindRow("Procrastinated", [.scale(key: "procrastination", words: WellnessDay.procrastinationWords)]),
                KindRow("Stress level", [.scale(key: "stress", words: WellnessDay.stressWords)]),
                KindRow("Notes", [.longText(key: "notes", placeholder: "Anything else about your day")]),
            ]
        }
    }

    public static let recipeCategories = [KindOption("breakfast", "Breakfast"), KindOption("lunch", "Lunch"), KindOption("dinner", "Dinner"),
                                          KindOption("snack", "Snack"), KindOption("dessert", "Dessert")]

    /// A shopping list's aisles, in the order a list is sorted by.
    public static let shoppingCategories = [
        KindOption("produce", "Produce"), KindOption("meat", "Meat"), KindOption("dairy", "Dairy"), KindOption("bakery", "Bakery"),
        KindOption("frozen", "Frozen"), KindOption("beverages", "Beverages"), KindOption("sundries", "Sundries"),
        KindOption("personal_care", "Personal Care"), KindOption("household", "Household"), KindOption("other", "Other"),
    ]

    /// The moods of a check-in as its picker shows them, low to high: the 1–5 scale, with Sick,
    /// Stressed and Calm as words beside it (6, 7, 8 in the picker; saved as the word).
    public static let moods: [(value: Int, label: String)] = [
        (8, "Sick"), (1, "Very low"), (7, "Stressed"), (2, "Low"), (3, "Okay"), (6, "Calm"), (4, "Good"), (5, "Great"),
    ]
    static let moodWords = ["calm", "stressed", "sick"]

    /// The picker's value for a check-in: its score 1–5, a word as 6–8, or 0 (Chronicles' moodOf).
    public static func mood(of fields: [String: JSONValue]) -> Int {
        let score = fields["moodScore"]?.int ?? 0
        if (1...5).contains(score) { return score }
        return fields["moodWord"]?.string.flatMap { word in moodWords.firstIndex(of: word) }.map { index in 6 + index } ?? 0
    }

    /// What is kept for a picker value: the score or the word, the other cleared (Chronicles' moodFields).
    public static func moodFields(_ value: Int) -> [String: JSONValue] {
        if (1...5).contains(value) { return ["moodScore": .number(Double(value)), "moodWord": ""] }
        let word = moodWords.indices.contains(value - 6) ? moodWords[value - 6] : ""
        return ["moodScore": 0, "moodWord": .string(word)]
    }

    /// "2 cups rice" as amount "2 cups" and name "rice"; words with no amount in front are all name
    /// (Chronicles' splitIngredient).
    public static func splitIngredient(_ text: String) -> (amount: String, name: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^((?:\d+(?:[./]\d+)?|[¼½¾⅓⅔⅛])(?:\s*(?:-|to)\s*\d+(?:[./]\d+)?)?(?:\s+(?:cups?|c|tbsps?|tablespoons?|tsps?|teaspoons?|g|grams?|kg|ml|l|liters?|litres?|oz|ounces?|lbs?|pounds?|cloves?|pinch(?:es)?|cans?|slices?|pieces?|handfuls?|sprigs?|bunch(?:es)?|sticks?|large|medium|small))?)\s+(.+)$"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = expression.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let amountRange = Range(match.range(at: 1), in: trimmed), let nameRange = Range(match.range(at: 2), in: trimmed) else {
            return ("", trimmed)
        }
        return (String(trimmed[amountRange]).trimmingCharacters(in: .whitespaces), String(trimmed[nameRange]).trimmingCharacters(in: .whitespaces))
    }

    /// What a new entry of this kind starts with (EntryForm's defaults; Meals' meal by the hour).
    public static func defaults(for kind: EntryKind, now: Date = Date()) -> [String: JSONValue] {
        switch kind {
        case .task: return ["isInProgress": false, "isCompleted": false, "isAutoMigrating": false, "isBacklog": true,
                            "parentGoalId": .null, "parentMilestoneId": .null, "priority": "none", "deadline": ""]
        case .goal: return ["goalType": "short_term", "goalStatus": "new", "targetDate": ""]
        case .milestone: return ["milestoneStatus": "not_started", "targetDate": "", "isCompleted": false, "parentGoalId": .null]
        case .habit: return ["targetCount": 1, "targetPeriod": "day", "days": [], "isActive": true, "parentGoalId": .null]
        case .food: return ["mealType": .string(ChroniclesShapes.mealForNow(now)), "consumedDate": "", "consumedTime": "", "ingredients": "", "calories": "", "notes": ""]
        case .medication: return ["dosage": "", "frequency": "once_daily", "scheduleTimes": ["08:00"], "isActive": true, "notes": ""]
        case .symptom: return ["symptomName": "", "severity": 5, "occurredDate": "", "occurredTime": "", "duration": "", "notes": ""]
        case .allergy: return ["allergen": "", "severity": 5, "reaction": "", "occurredDate": "", "occurredTime": "", "notes": ""]
        case .exercise: return ["exerciseType": "running", "duration": "", "intensity": "medium", "distance": "", "distanceUnit": "miles",
                                "calories": "", "performedDate": "", "performedTime": "", "notes": ""]
        case .event: return ["startDate": "", "startTime": "", "endDate": "", "endTime": "", "location": "", "address": "", "phone": "", "notes": ""]
        case .meeting: return ["startDate": "", "startTime": "", "endDate": "", "endTime": "", "meetingTopic": "", "attendees": "",
                               "location": "", "address": "", "phone": "", "notes": ""]
        case .change: return ["changeWhat": "", "changeDate": "", "notes": ""]
        case .condition: return ["conditionName": "", "since": "", "status": "active", "notes": ""]
        case .timeTracking: return ["activityName": "", "notes": ""]
        case .routine: return ["exerciseType": "yoga", "scheduleTimes": ["07:00"], "duration": "", "items": [], "days": [], "isActive": true, "notes": ""]
        case .trainingPlan: return ["startDate": "", "eventDate": "", "categories": [], "phases": [], "isActive": true, "notes": ""]
        case .media: return ["mediaTitle": "", "mediaType": "book", "creator": "", "album": "", "season": "", "year": "", "genre": "",
                             "rating": 0, "shelf": "", "progress": 0, "notes": "", "link": "", "cover": .null]
        case .menuPlan: return ["weekStart": .string(Day.key(for: now)), "days": [:]]
        case .recipe: return ["description": "", "category": "", "servings": "", "prepTime": "", "cookTime": "", "calories": "",
                              "difficulty": "", "cuisine": "", "ingredients": [], "steps": [], "instructions": "", "linkedShoppingListIds": []]
        case .shoppingList: return ["items": [], "notes": "", "linkedRecipeIds": []]
        case .priorities: return ["priorities": []]
        case .wins: return ["wins": []]
        case .wellness: return ["date": .string(Day.key(for: now)), "waterGlasses": 0, "waterGoal": 8, "moodScore": 0, "sleepHours": 0,
                                "sleepQuality": 0, "periodToday": false, "flowIntensity": ""]
        }
    }

    /// A task's status from its flags, and the flags for a status (Chronicles' taskFieldsForStatus).
    public static let taskStatuses = [KindOption("backlog", "Idea / Backlog"), KindOption("todo", "Planned"),
                                      KindOption("in_progress", "In progress"), KindOption("done", "Completed")]

    public static func taskStatus(_ values: [String: JSONValue]) -> String {
        if values["isCompleted"]?.bool == true { return "done" }
        if values["isInProgress"]?.bool == true || values["isInReview"]?.bool == true { return "in_progress" }
        if values["isBacklog"]?.bool == true { return "backlog" }
        return "todo"
    }

    public static func taskFields(for status: String) -> [String: JSONValue] {
        ["isBacklog": .bool(status == "backlog"), "isInProgress": .bool(status == "in_progress"),
         "isInReview": false, "isCompleted": .bool(status == "done")]
    }

    /// Media's types: their names, and what their maker is called.
    public static let mediaTypes: [(value: String, label: String, creator: String, verb: String)] = [
        ("book", "Book", "Author", "read"), ("movie", "Movie", "Director", "watch"),
        ("tv", "TV show", "Creator", "watch"), ("music", "Music", "Artist", "listen"),
    ]

    /// A media type's shelves, named for it ("Reading", "Want to watch", "Listened"…).
    public static func shelves(for type: String) -> [KindOption] {
        let verb = mediaTypes.first { $0.value == type }?.verb ?? "read"
        let doing = ["read": "Reading", "watch": "Watching", "listen": "Listening"][verb] ?? "Reading"
        let done = ["read": "Read", "watch": "Watched", "listen": "Listened"][verb] ?? "Read"
        return [KindOption("current", doing), KindOption("want", "Want to \(verb)"), KindOption("done", done),
                KindOption("paused", "Paused"), KindOption("dnf", "Didn’t finish")]
    }

    /// "45% read", "45% watched" for a media type.
    public static func progressWord(_ percent: Int, type: String) -> String {
        let verb = mediaTypes.first { $0.value == type }?.verb ?? "read"
        return "\(max(0, min(100, percent)))% \(["read": "read", "watch": "watched", "listen": "listened"][verb] ?? "read")"
    }

    /// The activities' short names in a training category ("Strength" for Strength Training).
    public static func shortActivity(_ option: KindOption) -> String { option.value == "strength" ? "Strength" : option.label }

    /// Chronicles' mountaineering template: five categories, four six-week phases, the first with its hours.
    public static func mountaineeringTemplate(newID: () -> String = { UUID().uuidString.lowercased() }) -> [String: JSONValue] {
        let categories: [(name: String, types: [String])] = [
            ("Aerobic", ["walking", "running", "cycling", "swimming", "cardio"]), ("Leg & glute", ["strength"]),
            ("Core stability", ["yoga"]), ("Ankle mobility & balance", ["balance"]), ("Anaerobic power", []),
        ]
        let categoryIDs = categories.map { _ in newID() }
        let firstPhaseHours = ["5", "2", "1.5", "1", "0.5"]
        let categoryValues: [JSONValue] = zip(categoryIDs, categories).map { id, category in
            ["id": .string(id), "name": .string(category.name), "exerciseTypes": .array(category.types.map { .string($0) })]
        }
        let phaseValues: [JSONValue] = (1...4).map { number in
            var targets: [String: JSONValue] = [:]
            if number == 1 { for (id, hours) in zip(categoryIDs, firstPhaseHours) { targets[id] = .string(hours) } }
            return ["id": .string(newID()), "name": .string("Phase \(number)"), "weeks": "6", "targets": .object(targets)]
        }
        return ["categories": .array(categoryValues), "phases": .array(phaseValues)]
    }

    /// A menu plan's meals, in order.
    public static let mealSlots = [KindOption("breakfast", "Breakfast"), KindOption("lunch", "Lunch"), KindOption("dinner", "Dinner"), KindOption("snack", "Snack")]

    public static let milestoneStatuses = [KindOption("not_started", "Not started"), KindOption("in_progress", "In progress"), KindOption("completed", "Done")]

    /// "Mild", "Moderate" or "Severe" for a 1–10 severity.
    public static func severityWord(_ severity: Int) -> String { severity <= 3 ? "Mild" : severity <= 6 ? "Moderate" : "Severe" }

    /// "Running · 30 min · 3 mi": an exercise entry's text, made from its fields (exerciseSummary).
    public static func exerciseSummary(_ fields: [String: JSONValue]) -> String {
        func text(_ key: String) -> String {
            guard let value = fields[key] else { return "" }
            return TopicFields.displayText(value).trimmingCharacters(in: .whitespaces)
        }
        let type = fields["exerciseType"]?.string ?? ""
        let label = exerciseTypes.first { $0.value == type }?.label ?? type
        let unit = fields["distanceUnit"]?.string == "km" ? "km" : "mi"
        return [label, text("duration").isEmpty ? "" : "\(text("duration")) min", text("distance").isEmpty ? "" : "\(text("distance")) \(unit)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
