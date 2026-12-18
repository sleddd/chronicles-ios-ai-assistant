import Foundation

/// All of their health data, for any span of days: their details and Apple Health's medication list,
/// conditions, allergies, medications with their dated changes, symptoms, and every day's check-in,
/// Apple Health figures (every type they share), meals, workouts, doses and habits. Everything they
/// share, nothing held back. Always in front of Sam.
public struct HealthDataTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var name: String { "health_data" }
    public var description: String {
        "All of their health data for a span of days: Apple Health (every figure they share: steps, sleep and its stages, water, heart rate, "
            + "resting heart rate, HRV, blood pressure, blood oxygen, weight, activity, workouts, symptoms and more), their check-ins, meals, "
            + "symptoms, medications and doses, conditions, allergies and habits. Default: the last 14 days."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "from": ["type": "string", "description": "First day, YYYY-MM-DD. Optional."],
            "to": ["type": "string", "description": "Last day, YYYY-MM-DD. Optional; default today."],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        guard await context.writer() != nil else { return "Smith is locked; unlock first." }
        let today = context.today
        let lastDay = input["to"]?.string.flatMap { Day.isValid($0) ? min($0, today) : nil } ?? today
        var firstDay = input["from"]?.string.flatMap { Day.isValid($0) ? $0 : nil } ?? Day.addDays(lastDay, -13)
        firstDay = max(firstDay, Day.addDays(lastDay, -(HealthInsights.maxDays - 1)))
        let entries = await context.visibleEntries()
        let topics = await context.topicNames()
        let snapshot = await context.snapshot()
        let profile = HealthInsights.profile(entries, topics: topics, habits: snapshot?.habits ?? [], from: firstDay, to: lastDay, today: today,
                                             periodLabel: "\(firstDay) to \(lastDay)", medications: snapshot?.medications ?? [],
                                             doseLogs: snapshot?.doseLogs ?? [])
        return profile.text
    }

    /// Their health for every reply: their allergies, conditions and medications (from their topics),
    /// each recent day's check-in and Apple Health figures (newest first), their details and Apple
    /// Health's medication list. Nil when there is none.
    public static func recent(_ wellness: [WellnessDay], entries: [LiveEntry] = [], topics: [Int: String] = [:]) -> String? {
        let days = wellness.sorted { $0.date > $1.date }
        var lines: [String] = []
        func list(_ heading: String, _ items: [HealthLibrary.Listed]) {
            guard !items.isEmpty else { return }
            lines.append("- \(heading): " + items.map { item in
                item.title + (item.details.isEmpty ? "" : " (" + item.details.joined(separator: "; ") + ")")
            }.joined(separator: "; "))
        }
        list("Allergies (never suggest, offer or plan food or drink with these in it)", HealthLibrary.allergies(entries, topics: topics))
        list("Conditions", HealthLibrary.conditions(entries, topics: topics))
        list("Medications", HealthLibrary.medications(entries, topics: topics))
        lines += days.map { "- " + WellnessHistoryTool.line($0) }
        if let latest = days.first(where: { !$0.appleHealthProfile.isEmpty }) {
            lines.append("- About them: " + latest.appleHealthProfile.keys.sorted().map { "\($0) \(latest.appleHealthProfile[$0]!)" }.joined(separator: ", "))
        }
        if let latest = days.first(where: { !$0.appleHealthMedications.isEmpty }) {
            lines.append("- Medications in Apple Health: " + latest.appleHealthMedications.joined(separator: ", "))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
