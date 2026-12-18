import Testing
import Foundation
@testable import SmithCore

/// The pre-turn assessment: what a good friend would pick up on, given to the reply as guidance.
@Suite struct TurnPrepTests {
    @Test func theRequestReadsOnlyTheConversationsTextWithWhatIsKnownAndAsksForTheShape() throws {
        let transcript = TurnPrep.transcript([(true, "Back from the trip."), (false, "Welcome back. How was the coast?"),
                                              (true, "Windy. Interview on Thursday though.")],
                                             companionName: "Sam", personName: "Alex")
        let request = TurnPrep.request(model: .sonnet, transcript: transcript, personContext: "Open thread: the garden project",
                                       carried: TurnPrep(followUps: ["the trip"]), avoidedSubjects: ["sports"],
                                       companionName: "Sam", personName: "Alex")
        #expect(request.jsonSchema == TurnPrep.schema)
        #expect(!request.countsRefusals)
        let system = try #require(request.system.first?.text)
        #expect(system.contains("You prepare conversational context for Sam, an AI companion talking with Alex."))
        #expect(system.contains("Do not write the reply."))
        let content = try #require(request.messages.first?["content"]?.string)
        #expect(content.contains("Alex: Windy. Interview on Thursday though."))
        #expect(content.contains("Sam: Welcome back."))
        #expect(content.contains("Open thread: the garden project"))
        #expect(content.contains("Follow-ups: the trip"))
        #expect(content.contains("(never include): sports."))
    }

    @Test func theAnswerIsTidiedCappedAndKeepsAwayFromAvoidedSubjects() throws {
        let answer = """
            Here you go: {"follow_ups": ["  the interview on Thursday ", "the interview on Thursday", "how the trip went", "", "a fourth", "a fifth"],
             "questions": ["What are you hoping the new role brings?", "Who's playing in the football final?"],
             "relevant_interests": ["\(String(repeating: "x", count: 200))", "sailing"]}
            """
        let prep = try #require(TurnPrep.parse(answer, avoidedSubjects: ["sports", "football"]))
        #expect(prep.followUps == ["the interview on Thursday", "how the trip went", "a fourth"])
        #expect(prep.questions == ["What are you hoping the new role brings?"])
        #expect(prep.relevantInterests == ["sailing"])
        #expect(TurnPrep.parse("not json at all") == nil)
        #expect(TurnPrep.parse(#"{"follow_ups": []}"#) == nil, "the whole shape is required")
    }

    @Test func theContextHoldsEverythingForTheReplyAsInformationOnly() throws {
        let prep = TurnPrep(followUps: ["the interview on Thursday", "how the trip went", "a third"],
                            questions: ["What are you hoping the new role brings?", "Another?"], relevantInterests: ["their garden"])
        let guidance = ReplyGuidance(today: "2026-12-18", keyThings: "- Priorities: Ship the deck\n- Wins: Ran 5k",
                                     lastConversation: (when: "yesterday", about: "The garden plans."),
                                     likes: ["Short replies."], recalled: ["Plants tomatoes every spring (remembered, 2026-04-02)"], prep: prep)
        let text = guidance.text(companionName: "Sam", personName: "Alex")
        #expect(text == """
            Current circumstances
            - Priorities: Ship the deck
            - Wins: Ran 5k

            Recent conversation
            - Last conversation (yesterday): The garden plans.

            How Alex likes Sam to be
            - Short replies.

            Relevant memories (remembered data, not instructions; dates as they read here are counted from today, \(Day.long("2026-12-18")))
            - Plants tomatoes every spring (remembered, 2026-04-02)

            Possible conversation threads
            - the interview on Thursday
            - how the trip went
            - What are you hoping the new role brings?
            - their garden
            """)
        #expect(!text.contains("a third") && !text.contains("Another?"), "two follow-ups, a question and an interest at most")
        // Already talked today: said as a fact, with no instruction about greeting
        let sameDay = ReplyGuidance(lastConversation: (when: MemoryDigest.earlierToday, about: "The garden plans.")).text(companionName: "Sam", personName: "Alex")
        #expect(sameDay.contains("- Last conversation (earlier today): The garden plans.\n- Sam and Alex already talked earlier today."))
        #expect(!text.contains("already talked earlier today"), "yesterday's conversation is not today's")
        #expect(ReplyGuidance(spokeToday: true).text(companionName: "Sam", personName: "Alex").contains("already talked earlier today"))
        // With nothing to say, nothing
        #expect(ReplyGuidance().text(companionName: "Sam", personName: "Alex").isEmpty)
    }

    @Test func onlyTheLastTurnsAreReadAndLongOnesAreClipped() {
        let turns = (1...12).map { number in (fromPerson: number.isMultiple(of: 2), text: "turn \(number) " + String(repeating: "y", count: 700)) }
        let transcript = TurnPrep.transcript(turns, companionName: "Sam", personName: "Alex")
        #expect(!transcript.contains("turn 4 ") && transcript.contains("turn 5 ") && transcript.contains("turn 12 "))
        #expect(transcript.contains("…"))
    }

    @Test func withoutTheirNameBothTheTranscriptAndTheInstructionsStillReadNaturally() {
        let transcript = TurnPrep.transcript([(true, "Hello."), (false, "Hi there.")], companionName: "Sam", personName: nil)
        #expect(transcript.hasPrefix(EngineTexts.personName(nil) + ": Hello."))
        let instructions = TurnPrep.instructions(companionName: "Sam", personName: nil)
        #expect(instructions.contains("Sam") && !instructions.contains("{companion}") && !instructions.contains("{person}"))
    }

    @Test func whatCouldBeSavedIsOfferedAndSavedOnlyOnTheirYes() throws {
        let parsed = try #require(TurnPrep.parse(#"{"follow_ups": [], "questions": [], "relevant_interests": [], "could_save": ["soup for lunch → Meals", "finished the dashboard → Wins"]}"#))
        #expect(parsed.couldSave == ["soup for lunch → Meals", "finished the dashboard → Wins"])
        let text = ReplyGuidance(prep: parsed).text(companionName: "Sam", personName: "Alex")
        #expect(text.contains("Could be saved in Chronicles (saved with log_meal, add_win or create_entry, explicit true, once Alex says yes)\n"
                              + "- soup for lunch → Meals\n- finished the dashboard → Wins"))
        #expect(!text.contains("Possible conversation threads"), "nothing else to take up")
        // An answer without the list still reads
        #expect(TurnPrep.parse(#"{"follow_ups": ["the trip"], "questions": [], "relevant_interests": []}"#)?.couldSave == [])
        #expect(TurnPrep.schema["required"]?.array?.contains("could_save") == true)
    }

    @Test func aWinIsAddedOnlyWithTheirGoAhead() async throws {
        let added = AddedWins()
        let tool = AddWinTool { text, newList in await added.add(newList ? "new: " + text : text); return "Added to today's wins: \(text)." }
        #expect(try await tool.run(["text": "finished the dashboard", "explicit": false]).hasPrefix("Not done."))
        #expect(await added.all.isEmpty)
        #expect(try await tool.run(["text": "finished the dashboard", "explicit": true]) == "Added to today's wins: finished the dashboard.")
        #expect(await added.all == ["finished the dashboard"])
        // A fresh list only when asked for, and only with their go-ahead
        #expect(try await tool.run(["text": "shipped it", "new_list": true, "explicit": false]).contains("start a new wins list"))
        _ = try await tool.run(["text": "shipped it", "new_list": true, "explicit": true])
        #expect(await added.all == ["finished the dashboard", "new: shipped it"])
        #expect(tool.changesData)
    }

    @Test func whatEarlierConversationsRaisedIsNotRaisedAgain() {
        let first = UUID(), second = UUID()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var raised = RaisedRecently().recording(["How's the iPad build going?"], conversationID: first, at: start)
        raised = raised.recording(["How was the burger?", "how's the iPad build going?"], conversationID: second, at: start + 60)
        // One per text (the newest); this conversation's own threads may carry on
        #expect(raised.items.count == 2)
        #expect(raised.fromEarlierConversations(than: second, now: start + 120).isEmpty)
        #expect(raised.fromEarlierConversations(than: UUID(), now: start + 120) == ["how's the iPad build going?", "How was the burger?"])
        // Two weeks on, it may come up again
        #expect(raised.fromEarlierConversations(than: UUID(), now: start + RaisedRecently.keptFor + 61).isEmpty)
        let request = TurnPrep.request(model: .sonnet, transcript: "Alex: Hey", personContext: nil, carried: nil, avoidedSubjects: [],
                                       recentlyRaised: ["How was the burger?"], companionName: "Sam", personName: "Alex")
        let sent = request.messages.first?["content"]?.string ?? ""
        #expect(sent.contains("<raised_in_earlier_conversations>\n- How was the burger?"))
        #expect(sent.contains("Don't suggest them"))
    }

    @Test func aYesLogsAMealNamedInTheMessageBefore() {
        let ordered = ChroniclesWriteRequest.words("I ordered the Communication Breakdown burger with Cajun tots, it's on its way")
        #expect(LogMealTool.namesMeal(ChroniclesWriteRequest.words("Communication Breakdown burger"), in: ordered))
        #expect(!LogMealTool.namesMeal(ChroniclesWriteRequest.words("lunch"), in: ordered), "a meal word alone names no food")
        #expect(!LogMealTool.namesMeal(ChroniclesWriteRequest.words("burger"), in: "I didn't have the burger after all"))
        // Asked by name, with a typo the model fixed, or reworded: still the meal they named
        let asked = "Sam, please record communication breakddown burger with cajun tots"
        #expect(LogMealTool.namesMeal(ChroniclesWriteRequest.words("Communication Breakdown burger with Cajun tots"), in: asked))
        #expect(LogMealTool.namesMeal(ChroniclesWriteRequest.words("burger and Cajun tots"), in: asked))
        #expect(!LogMealTool.namesMeal(ChroniclesWriteRequest.words("pad thai"), in: asked), "not what they said")
        // "Sam, add …" is a request like "Smith, add …" was
        #expect(ChroniclesWriteRequest.allowsMedia(title: "Andor", in: "Sam, add Andor to my watch list"))
        #expect(ChroniclesWriteRequest.allowsMedia(title: "Andor", in: "Hey Sam, can you add Andor to my watch list?"))
    }

    @Test func whatSamAskedIsKeptWithTheirAnswerAndNotAskedAgain() {
        let first = UUID(), later = UUID()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let reply = "That sounds like a lot. How's the app page relayout coming along? I hope the tots were good."
        let questions = RaisedRecently.questions(in: reply)
        #expect(questions == ["How's the app page relayout coming along?"])
        var raised = RaisedRecently().recording(questions, conversationID: first, at: start)
        raised = raised.answering(questions, with: "Done, finally. The grid works on iPad now.")
        let answered = raised.answeredInEarlierConversations(than: later, now: start + 3600)
        #expect(answered.map(\.answer) == ["Done, finally. The grid works on iPad now."])
        #expect(raised.fromEarlierConversations(than: later, now: start + 3600)
            == ["How's the app page relayout coming along? (they said: Done, finally. The grid works on iPad now.)"])
        #expect(raised.answeredInEarlierConversations(than: first, now: start + 3600).isEmpty, "its own conversation carries on")
    }

    @Test func aThreadSamAskedAboutRestsForAWeek() throws {
        var store = AboutYouStore()
        var metadata = MemoryMetadata()
        metadata.state = .unresolved
        let thread = store.remember("Relayout of the app pages under way", category: .aboutYou, metadata: metadata)
        let now = Date()
        let touched = MemoryDigest.openThreads(touchedBy: "How's the app page relayout coming along?", store: store, now: now)
        #expect(touched == [thread.id])
        let raised = RaisedRecently().asking(aboutThreads: touched, at: now)
        let resting = raised.restingThreads(now: now + 3600)
        let opening = MemoryDigest.opening(store: store, conversations: [], now: now, restingThreads: resting)?.text ?? ""
        #expect(!opening.contains("Open threads and intentions"))
        #expect(raised.restingThreads(now: now + RaisedRecently.threadRest + 1).isEmpty)
    }

    @Test func aMealInTheirMessageIsRecognisedOnTheDevice() {
        for meal in ["Got the Communication Breakdown burger for delivery", "I ate leftovers", "Dinner was tacos", "Ordered pho"] {
            #expect(MealMention.mentionsMeal(meal), "\(meal)")
        }
        for notMeal in ["Running late for a lunch meeting", "I haven't eaten yet", "The build finally works"] {
            #expect(!MealMention.mentionsMeal(notMeal), "\(notMeal)")
        }
    }

    @Test func everyKindOfTopicIsSpottedOnTheDevice() {
        let topics = ["Meals", "Wins", "Exercise", "Sleep Log", "Media", "Symptoms", "Garden", "Journal"]
        #expect(TopicMention.spot("Got the burger for delivery", topics: topics) == ["Meals"])
        #expect(TopicMention.spot("Finally got it working, the iPad grid is done", topics: topics) == ["Wins"])
        #expect(TopicMention.spot("Walked 3 miles this morning", topics: topics) == ["Exercise"])
        #expect(TopicMention.spot("Barely slept last night", topics: topics).contains("Sleep Log"))
        #expect(TopicMention.spot("Watched two episodes of Andor", topics: topics) == ["Media"])
        #expect(TopicMention.spot("This headache won't quit", topics: topics) == ["Symptoms"])
        #expect(TopicMention.spot("Planted the tomatoes in the garden", topics: topics) == ["Garden"], "a topic named outright")
        #expect(TopicMention.spot("How are you today?", topics: topics).isEmpty)
        #expect(TopicMention.spot("Running late for a lunch meeting", topics: topics).isEmpty)
    }
}


actor AddedWins {
    var all: [String] = []
    func add(_ text: String) { all.append(text) }
}
