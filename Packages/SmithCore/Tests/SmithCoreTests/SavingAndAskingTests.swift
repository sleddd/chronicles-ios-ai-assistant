import Testing
import Foundation
@testable import SmithCore

/// The pre-turn assessment: what a good friend would pick up on, given to the reply as guidance.
/// Saving what comes up, not asking again, and spotting what belongs in their topics on the device.
@Suite struct SavingAndAskingTests {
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
