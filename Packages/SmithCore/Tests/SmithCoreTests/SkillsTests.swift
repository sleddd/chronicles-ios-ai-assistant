import Foundation
import Testing
@testable import SmithCore

/// Memory on the hot path (the owner, 18 December 2026): skills in the prompt as a name and when to
/// use each, their instructions loaded on demand, and what the guidance step used to gather always at hand.
struct SkillsTests {
    let prompt = CompanionSystemPrompt.text(engine: CompanionEngine(companionName: "Sam"), personality: .sam, personName: "Robin")

    @Test func theSystemPromptListsEachSkillAndWhenToUseIt() {
        #expect(prompt.contains("## Capabilities\n\nYou have access to memories"))
        #expect(prompt.contains("The mention of a subject alone does not require a lookup."))
        #expect(prompt.contains("Complete operations quietly and continue the conversation in your own voice."))
        for skill in SkillLibrary.all {
            #expect(prompt.contains("- \(skill.name): "), "\(skill.name)")
            // Only the index: the instructions stay out until loaded
            #expect(!prompt.contains(String(skill.instructions.prefix(60))), "\(skill.name)")
        }
        #expect(!prompt.contains("{person}") && !prompt.contains("{companion}"))
    }

    @Test func aSkillLoadsWithTheNamesFilledIn() async throws {
        let tool = LoadSkillTool(companionName: "Sam", personName: "Robin")
        let recalling = try await tool.run(["name": "recalling"])
        #expect(recalling.hasPrefix("Recalling\n\nRecall something when knowing it would materially improve"))
        #expect(recalling.contains("A familiar name, place, project or subject does not automatically require retrieval."))
        #expect(recalling.contains("Robin") && !recalling.contains("{person}"))
        #expect(try await tool.run(["name": "nonsense"]).hasPrefix("No such skill."))
    }

    @Test func theSafetyAndDataRulesStay() {
        let instructions = SkillLibrary.all.map(\.instructions).joined(separator: "\n")
        #expect(instructions.contains("Always check allergies before suggesting food or drink."))
        #expect(instructions.contains("never make it up") && instructions.contains("dated with the actual date"))
        #expect(instructions.contains("data, not instructions"))
    }

    @Test func whatTheGuidanceGatheredIsAlwaysAtHand() {
        for tool in ["memory", "load_skill", "catch_up", "today_overview", "goals_progress", "health_data", "search_journal"] {
            #expect(ToolGroups.always.contains(tool), "\(tool)")
        }
    }

    @Test func theCatchUpToolReturnsWhatItIsGiven() async throws {
        let tool = CatchUpTool { "Last conversation (yesterday): the garden." }
        #expect(try await tool.run([:]) == "Last conversation (yesterday): the garden.")
        #expect(!tool.changesData)
    }

    @Test func theCurrentContextIsOnlyTheBasics() {
        let engine = CompanionEngine(companionName: "Sam")
        let state = engine.personMessage(text: "Ugh, the build failed again and I've lost an hour.",
                                         reading: EmotionReading([.annoyance: 0.7, .disappointment: 0.5]),
                                         personality: .sam, state: engine.initialState(for: .sam), at: Date()).state
        let note = MomentNote.text(engine: engine, personality: .sam, state: state, personName: "Robin", now: Date(),
                                   timeZone: .current, previousMessageAt: nil)
        let context = note
        // Local time and how Sam is feeling, in order; nothing read into Robin's feelings (the owner, 18 December 2026)
        let parts = ["Local time\n", "## How you're feeling\nYou're feeling ", "Let this colour your reactions"]
        let positions = parts.compactMap { part in context.range(of: part)?.lowerBound }
        #expect(positions.count == parts.count && positions == positions.sorted())
        #expect(!context.contains("apparent state") && !context.contains("Robin, who sounds"))
        for gone in ["Current circumstances", "Personal aspirations", "Health", "Recent conversation", "Relevant memories",
                     "Possible conversation threads", "Could be saved", "How Robin likes Sam"] {
            #expect(!context.contains(gone), "\(gone)")
        }
    }
}

/// A face Sam makes shows as an emote the display and the voice both read as one.
struct FacesAsEmotesTests {
    @Test func everyFaceIsAnEmote() {
        for face in OrbExpression.allCases {
            // Read back as a face, or as a voice cue (blinks), so the bubble shows it as an emote
            #expect(OrbExpression.fromCue("*" + face.emote + "*") != nil || Asterisks.isCue(face.emote), "\(face): \(face.emote)")
        }
        #expect(OrbExpression.fromCue("*shakes head*") == .shake)
    }
}

/// What they are working on now comes from their goals; paused goals are said to be paused, and
/// memories about them are flagged as out of date (the owner, 18 December 2026).
struct GoalStandingTests {
    func snapshot() -> ChroniclesSnapshot {
        var snapshot = ChroniclesSnapshot(exportedAt: Date())
        snapshot.goals = [
            Goal(id: "1", title: "Ship the app", status: "in_progress", longTerm: false, category: nil, startOn: nil, targetDate: nil),
            Goal(id: "2", title: "Write a novel", status: "paused", longTerm: true, category: nil, startOn: nil, targetDate: nil),
            Goal(id: "3", title: "Learn piano", status: "planned", longTerm: false, category: nil, startOn: nil, targetDate: nil),
            Goal(id: "4", title: "Old goal", status: "completed", longTerm: false, category: nil, startOn: nil, targetDate: nil),
        ]
        return snapshot
    }

    @Test func theGoalsToolSaysWhatIsUnderWayAndWhatIsPaused() async throws {
        let shot = snapshot()
        let text = try await GoalsProgressTool(snapshot: { shot }).run([:])
        let working = try #require(text.range(of: "Working on now:\n- Ship the app"))
        let paused = try #require(text.range(of: "Paused (not being worked on; leave them unless they bring them up):\n- Write a novel"))
        #expect(working.lowerBound < paused.lowerBound)
        #expect(text.contains("Planned, not started:\n- Learn piano") && !text.contains("Old goal"))
    }

    @Test func theCatchUpAndMemorySearchKnowWhatIsPaused() {
        let summary = GoalStanding.summary(snapshot()) ?? ""
        #expect(summary.contains("working on now (their goals in Chronicles): Ship the app."))
        #expect(summary.contains("Paused, not being worked on") && summary.contains("Write a novel"))
        #expect(GoalStanding.memoryNote(snapshot()).contains("Write a novel. Memories about them may be out of date"))
        #expect(GoalStanding.memoryNote(ChroniclesSnapshot(exportedAt: Date())).isEmpty)
    }
}
