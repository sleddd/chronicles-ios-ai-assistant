import Foundation

/// Which built-in kind of entry a topic holds, by its name, as Chronicles decides it
/// (client/src/utils/topicKind.ts): a task, a goal, a meal… each with a form of its own.
/// A topic of none of these kinds is a text topic (the journal, a plain topic, one with
/// only the person's own fields), which is also the only kind that takes tags.
public enum EntryKind: String, CaseIterable, Sendable {
    case task, goal, milestone, food, medication, symptom, exercise, event, meeting, allergy
    case shoppingList = "shopping_list"
    case recipe, priorities, wins, wellness
    case menuPlan = "menu_plan"
    case change, routine
    case trainingPlan = "training_plan"
    case timeTracking = "time_tracking"
    case media, habit
    /// A health condition they have (Smith's own: Chronicles treats the topic as plain text with fields).
    case condition

    /// Every topic name with a kind of its own, lower-cased. The one table: the export reader
    /// (`ExportParser.kind(of:)`), the briefing, the journal listing and the entry forms all
    /// read it, so a topic is never a task to one and journal text to another.
    private static let byTopicName: [String: EntryKind] = [
        "task": .task, "tasks": .task, "goal": .goal, "milestone": .milestone,
        "meals": .food, "medication": .medication, "symptom": .symptom,
        "exercise": .exercise, "event": .event, "events": .event, "meeting": .meeting, "meetings": .meeting,
        "allergy": .allergy, "shopping list": .shoppingList, "shopping lists": .shoppingList,
        "recipe": .recipe, "recipes": .recipe,
        "priorities": .priorities, "wins": .wins, "wellness": .wellness, "menu plan": .menuPlan,
        "changes": .change, "change": .change,
        "routine": .routine, "routines": .routine, "exercise schedule": .routine, "exercise schedules": .routine,
        "exercise routine": .routine, "exercise routines": .routine,
        "training plan": .trainingPlan, "training plans": .trainingPlan,
        "time tracking": .timeTracking,
        "media": .media, "media journal": .media, "media library": .media,
        "habit": .habit, "habits": .habit,
        "condition": .condition, "conditions": .condition,
    ]

    /// The kind a topic of this name holds, or nil for a text topic.
    public static func of(topicName: String?) -> EntryKind? {
        guard let name = topicName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty else { return nil }
        if let kind = byTopicName[name] { return kind }
        return isTimeTrackingName(name) ? .timeTracking : nil
    }

    /// Time tracking under any of its usual names ("Time tracker", "Timesheet", "Time log",
    /// "Work time tracking"…). `name` is already lower-cased.
    static func isTimeTrackingName(_ name: String) -> Bool {
        guard name.contains("time") else { return false }
        if name.contains("time track") || name.hasPrefix("timesheet") { return true }
        return name.range(of: #"^(time\s*(tracking|tracker|track|log|logs|sheet|sheets)|timesheets?|timers?)$"#, options: .regularExpression) != nil
    }

    /// The field that keeps a copy of the entry's name (its first line of text), for the kinds led by a name.
    public var nameField: String? {
        switch self {
        case .food: "mealDescription"
        case .medication: "medicationName"
        case .allergy: "allergen"
        case .goal: "goalObjective"
        case .milestone: "milestoneObjective"
        case .recipe: "recipeName"
        case .event: "eventName"
        case .meeting: "meetingName"
        case .task: "taskDescription"
        case .symptom: "symptomName"
        case .change: "changeWhat"
        case .routine: "routineName"
        case .trainingPlan: "planName"
        case .timeTracking: "activityName"
        case .media: "mediaTitle"
        case .habit: "habitName"
        case .condition: "conditionName"
        case .shoppingList, .priorities, .wins, .wellness, .menuPlan, .exercise: nil
        }
    }

    /// What the writing area asks for, for a kind led by a name.
    public var namePlaceholder: String? {
        switch self {
        case .food: "What did you eat?"
        case .medication: "Medication name, e.g. Montelukast"
        case .allergy: "Allergen, e.g. Peanuts, Pollen, Dust"
        case .goal: "What do you want to achieve?"
        case .milestone: "What does this milestone accomplish?"
        case .recipe: "What is the recipe?"
        case .event: "What is the event?"
        case .meeting: "What is the meeting?"
        case .task: "What needs doing?"
        case .symptom: "What’s going on?"
        case .change: "What changed? e.g. Cut out dairy"
        case .routine: "Exercise name, e.g. Walk"
        case .trainingPlan: "Plan name, e.g. Mt Hood"
        case .timeTracking: "What are you tracking time to?"
        case .media: "Title"
        case .habit: "What do you want to keep doing?"
        case .condition: "Condition, e.g. Asthma, Migraine, Type 2 diabetes"
        case .shoppingList, .priorities, .wins, .wellness, .menuPlan, .exercise: nil
        }
    }

    /// Kinds whose entries are their fields alone: no writing area (their text is made from the fields).
    public var hidesText: Bool {
        switch self {
        // (A shopping list has its fields and a title of its own to write)
        case .wellness, .menuPlan, .priorities, .wins, .exercise: true
        default: false
        }
    }
}
