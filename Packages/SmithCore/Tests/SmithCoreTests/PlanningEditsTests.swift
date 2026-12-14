import Foundation
import Testing
@testable import SmithCore

/// Planning's changes are saved in the shapes Chronicles' own forms save: new goals, milestones
/// and tasks, a changed field, a bar dragged on the roadmap, and the vision and areas.
struct PlanningEditsTests {
    @Test func aNewGoalHasChroniclesFields() {
        let shape = PlanningEdits.newGoal(title: "  Run a 10K ", area: "Health", status: "planned", longTerm: true,
                                          startOn: "2027-01-01", targetDate: "2027-13-01", notes: "Slowly", topicID: 4)
        let fields = shape.metadata["_customFields"]
        #expect(fields?["goalObjective"]?.string == "Run a 10K")
        #expect(fields?["goalType"]?.string == "long_term")
        #expect(fields?["goalStatus"]?.string == "planned")
        #expect(fields?["goalCategory"]?.string == "Health")
        #expect(fields?["startOn"]?.string == "2027-01-01")
        // Not a real day: none
        #expect(fields?["targetDate"]?.string == "")
        #expect(shape.metadata["_taxonomyId"]?.int == 4)
        #expect(shape.content == "<p>Run a 10K</p>")
    }

    @Test func aMilestoneStatusSetsItsCompletedFlag() {
        #expect(PlanningEdits.milestoneStatusFields("completed")["isCompleted"]?.bool == true)
        #expect(PlanningEdits.milestoneStatusFields("in_progress")["milestoneStatus"]?.string == "in_progress")
        #expect(PlanningEdits.milestoneStatusFields("planned")["milestoneStatus"]?.string == "not_started")
        let shape = PlanningEdits.newMilestone(title: "First 5K", goalID: "12", status: "completed", startOn: nil, targetDate: nil,
                                               notes: "", topicID: 5)
        #expect(shape.metadata["_customFields"]?["parentGoalId"]?.int == 12)
        #expect(shape.metadata["_customFields"]?["isCompleted"]?.bool == true)
    }

    @Test func aNewTaskKeepsATimeOnlyWithADay() {
        let undated = PlanningEdits.newTask(title: "Call", status: .todo, date: nil, time: "09:00", deadline: nil, priority: "none",
                                            goalID: nil, milestoneID: "3", estimatedMinutes: 30, taskType: nil, notes: "", topicID: 1)
        #expect(undated.metadata["_customFields"]?["scheduledTime"] == nil)
        #expect(undated.metadata["_customFields"]?["parentMilestoneId"]?.int == 3)
        #expect(undated.metadata["_customFields"]?["estimatedMinutes"]?.int == 30)
        let idea = PlanningEdits.newTask(title: "Paint", status: .backlog, date: "2027-02-02", time: "09:00", deadline: nil, priority: "high",
                                         goalID: nil, milestoneID: nil, estimatedMinutes: nil, taskType: nil, notes: "", topicID: 1)
        #expect(idea.metadata["_customFields"]?["scheduledTime"]?.string == "09:00")
        #expect(idea.metadata["_customFields"]?["isBacklog"]?.bool == true)
    }

    @Test func aNewNameChangesTheTextOnlyWhenItWasTheName() {
        var content = "<p>Old</p>"
        var metadata: [String: JSONValue] = ["_customFields": ["goalObjective": "Old", "notes": "Keep"]]
        let touched = PlanningEdits.edit(&content, &metadata, ["goalObjective": "New"], titleKey: "goalObjective")
        #expect(content == "<p>New</p>" && touched == ["goalObjective"])
        #expect(metadata["_customFields"]?["notes"]?.string == "Keep")
        var written = "<p>A longer note of theirs</p>"
        PlanningEdits.edit(&written, &metadata, ["goalObjective": "Newer"], titleKey: "goalObjective")
        #expect(written == "<p>A longer note of theirs</p>")
    }

    @Test func aDraggedBarMovesOrStretches() throws {
        let moved = try #require(PlanningEdits.dragged(startOn: nil, targetDate: "2027-03-01", createdDay: "2027-01-01", today: "2027-01-10", by: 7, .move))
        #expect(moved.startOn == "2027-01-08" && moved.targetDate == "2027-03-08")
        // An end never passes the other
        let start = try #require(PlanningEdits.dragged(startOn: "2027-01-01", targetDate: "2027-01-05", createdDay: nil, today: "2027-01-10", by: 30, .start))
        #expect(start.startOn == "2027-01-05" && start.targetDate == "2027-01-05")
        let end = try #require(PlanningEdits.dragged(startOn: "2027-01-10", targetDate: "2027-01-20", createdDay: nil, today: "2027-01-10", by: -30, .end))
        #expect(end.targetDate == "2027-01-10")
        // An open bar's end gives it a target date
        let open = try #require(PlanningEdits.dragged(startOn: "2027-01-10", targetDate: nil, createdDay: nil, today: "2027-01-10", by: 5, .end))
        #expect(open.targetDate != nil)
        #expect(PlanningEdits.dragged(startOn: "2027-01-10", targetDate: nil, createdDay: nil, today: "2027-01-10", by: 0, .move) == nil)
    }

    @Test func theVisionAndAreasKeepWhatTheyDontChange() throws {
        let config: JSONValue = ["added": ["Writing"], "hidden": ["Home"], "vision": "Old",
                                 "areas": ["health": ["photo": "custom", "photoImage": ["key": "k"]]]]
        let withPhoto = PlanningEdits.withArea(config, " Health ", vision: "Strong", photo: "own-12-sunset-dock")
        #expect(withPhoto["areas"]?["health"]?["photoImage"]?["key"]?.string == "k")
        #expect(withPhoto["areas"]?["health"]?["photo"]?.string == "own-12-sunset-dock")
        #expect(withPhoto["areas"]?["health"]?["vision"]?.string == "Strong")
        #expect(PlanningEdits.withVision(config, "  ")["vision"] == nil)
        // A hidden built-in one comes back; a new one is added and shown
        let home = try #require(PlanningEdits.addingArea(config, "home"))
        #expect(home["hidden"]?.array?.isEmpty == true && home["added"]?.array?.count == 1)
        let garden = try #require(PlanningEdits.addingArea(config, "  Garden   life "))
        #expect(garden["added"]?.array?.last?.string == "Garden life")
        #expect(garden["areas"]?["garden life"]?["shown"]?.bool == true)
        #expect(PlanningEdits.addingArea(config, "   ") == nil)
        #expect(PlanningEdits.withAreaOrder(config, ["Career", "Health"])["areaOrder"]?.array?.first?.string == "career")
        let hidden = PlanningEdits.withArea(garden, "Garden life", shown: false)
        #expect(hidden["areas"]?["garden life"]?["shown"] == nil)
    }
}
