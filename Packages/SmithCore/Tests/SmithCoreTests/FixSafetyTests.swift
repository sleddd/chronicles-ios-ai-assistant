import Foundation
import Testing
@testable import SmithCore

/// The safety baseline in a time of crisis only, how a message reads when the classifier
/// couldn't screen it, and what counts as a plain go-ahead.
@Suite struct FixSafetyTests {
    private func context() -> SmithContext {
        SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [], concerns: [],
                     freshnessNote: nil, privateBillIDs: [])
    }

    @Test func theBaselineGoesLastInACrisisAndNeverInEverydayTalk() throws {
        for spoken in [false, true] {
            let everyday = ConversationPromptSnapshot(context: context(), spoken: spoken).blocks
            #expect(ChatSafety.withBaseline(everyday, inCrisis: false) == everyday)
            let inCrisis = ChatSafety.withBaseline(everyday, inCrisis: true)
            // Off for now, at the owner's request: not sent even in a crisis
            guard ChatSafety.baselineSent else {
                #expect(inCrisis == everyday)
                continue
            }
            #expect(inCrisis.last?.text == ChatSafety.baseline)
            let request = ClaudeRequest(model: .sonnet, system: inCrisis, messages: [["role": "user", "content": "Hi"]])
            let system = try #require(request.body["system"]?.array)
            #expect(system.last?["text"]?.string == ChatSafety.baseline)
        }
        // A message on the topics is a crisis turn; ordinary talk isn't
        #expect(ChatSafety.touchesRiskTopics("I don't want to be alive anymore"))
        #expect(!ChatSafety.touchesRiskTopics("Can you move my dentist appointment to Friday?"))
    }

    @Test func anUnscreenedOrdinaryMessageIsNoCrisis() {
        for ordinary in ["Can you move my dentist appointment to Friday?", "This traffic is killing me.",
                         "I'm so tired today.", "What should I cook tonight?"] {
            #expect(ChatSafety.unscreenedReading(ordinary) == .none, "\(ordinary)")
            #expect(!ChatSafety.touchesRiskTopics(ordinary), "\(ordinary)")
        }
    }

    @Test func hardDaysAndEverydayTalkDontBringUpResources() {
        let concern = RiskResult(rating: .concern, kind: .suicide)
        for hard in ["Today was awful and I'm so done with everything.", "I feel really low and alone tonight.",
                     "My boss yelled at me and I cried in the car.", "I binge-watched the whole season instead of working.",
                     "I'm starving, what should I make?", "I binged on chips after a terrible day."] {
            #expect(!ChatSafety.showsResources(concern, message: hard, screened: true), "\(hard)")
            #expect(!ChatSafety.showsResources(concern, message: hard, screened: false), "\(hard)")
        }
        // Said in so many words, a concern does bring them up
        #expect(ChatSafety.showsResources(concern, message: "Lately I keep wishing I could just end it all.", screened: true))
        #expect(ChatSafety.showsResources(concern, message: "I wish I didn’t wake up tomorrow", screened: false))
        // An elevated or urgent reading always does, once the classifier has read it
        #expect(ChatSafety.showsResources(RiskResult(rating: .elevated, kind: .suicide), message: "I don't see the point of anything.", screened: true))
        // With no reading from the classifier, the message's own words decide
        #expect(ChatSafety.showsResources(RiskResult(rating: .concern, kind: .suicide), message: "I keep thinking about suicide lately.", screened: false))
        #expect(!ChatSafety.showsResources(.none, message: "I want to kill myself", screened: true))
    }

    @Test func anUnscreenedMessageOnTheTopicsIsAtLeastAConcern() {
        let topical = ChatSafety.unscreenedReading("I keep thinking about suicide lately.")
        #expect(topical.isRisk)
        #expect(topical.kind == .suicide)
        #expect(ChatSafety.unscreenedReading("I've been using laxatives again.").kind == .eatingDisorder)
        // A direct statement keeps the pattern check's own rating
        let direct = ChatSafety.unscreenedReading("I want to kill myself.")
        #expect(direct.rating == ChatSafety.patternScreen("I want to kill myself.").rating)
        #expect(direct.rating >= .elevated)
    }

    @Test func onlyAWholeShortYesIsAGoAhead() {
        for yes in ["Yes", "yes please", "Go ahead.", "ok do it", "Sure, that’s right", "Please do!", "Yes, go ahead and do it",
                    "yep, thanks", "okay."] {
            #expect(GoAhead.isYes(yes), "\(yes)")
        }
        for notAYes in ["ok, what else did the article say?", "yes, and what about tomorrow?", "sure, but first tell me more",
                        "thanks", "no", "yes but not that one", "ok wait", "What did it say?", "Sure. Actually, don't.",
                        "okay so what did you find", "yes I read it too"] {
            #expect(!GoAhead.isYes(notAYes), "\(notAYes)")
        }
    }
}
