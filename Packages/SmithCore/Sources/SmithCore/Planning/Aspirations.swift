import Foundation

/// What they are reaching for, from Chronicles: their vision, each area's vision, and the goals
/// they are working on. Given to Sam's replies and to letters, so encouragement speaks to the real
/// things they are going after (never to getting through the day). Nothing kept from AI is here:
/// the snapshot already leaves out what Chronicles keeps from AI.
public enum Aspirations {
    static let goalLimit = 6
    static let areaLimit = 6
    static let visionLength = 400
    static let areaVisionLength = 180

    public static func text(_ snapshot: ChroniclesSnapshot?, today: String = Day.key()) -> String? {
        guard let snapshot else { return nil }
        var lines: [String] = []
        if let overall = snapshot.vision.overall?.trimmingCharacters(in: .whitespacesAndNewlines), !overall.isEmpty {
            lines.append("- Their vision for their life: " + String(overall.prefix(visionLength)))
        }
        let areas = snapshot.vision.areas.compactMap { area -> String? in
            guard let vision = area.vision?.trimmingCharacters(in: .whitespacesAndNewlines), !vision.isEmpty else { return nil }
            return "\(area.name): " + String(vision.prefix(areaVisionLength))
        }
        if !areas.isEmpty { lines.append("- What they want in each part of their life: " + areas.prefix(areaLimit).joined(separator: "; ")) }
        // Being worked on first, then planned, then new; the soonest target first within each
        let rank = ["in_progress": 0, "planned": 1, "new": 2]
        let goals = snapshot.goals.filter { rank[$0.status] != nil }
            .sorted { (rank[$0.status] ?? 3, $0.targetDate ?? "9999") < (rank[$1.status] ?? 3, $1.targetDate ?? "9999") }
            .prefix(goalLimit)
            .map { goal in
                let details = [goal.category, goal.longTerm ? "long term" : nil, goal.targetDate.map { "by " + Day.relative($0, today: today) }]
                    .compactMap { $0 }
                return goal.title + (details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")")
            }
        if !goals.isEmpty { lines.append("- Goals they're going after: " + goals.joined(separator: "; ")) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
