import Testing
import Foundation
@testable import SmithCore

/// Getting to know them: four questions about the person, read into what the companion knows of
/// them. The companion itself is its base and nothing more: no interests given to it.
@Suite struct GettingToKnowThemTests {
    @Test func fourQuestionsAboutThePersonOnly() {
        #expect(Questionnaire.questions.map(\.id) == [.subjects, .avoidedSubjects, .likes, .dislikes])
        #expect(Questionnaire.questions.map(\.number) == [1, 2, 3, 4])
    }

    @Test func answersBecomeWhatTheCompanionKnowsOfThem() {
        let answers = QuestionnaireAnswers(
            selections: [.subjects: ["psychology", "nature", "sports"], .avoidedSubjects: ["sports", "politics_society"]],
            freeText: [.subjects: "Neuroscience. Building software, reading", .avoidedSubjects: "celebrity gossip",
                       .likes: "dark chocolate, rainy mornings", .dislikes: "small talk"])
        let about = AboutThem.from(answers)
        #expect(about.interests == ["psychology", "nature", "Neuroscience", "Building software", "reading"], "a subject they'd rather not talk about isn't an interest")
        #expect(about.ratherNotTalkAbout == ["sports", "politics and society", "celebrity gossip"])
        #expect(about.likes == ["dark chocolate", "rainy mornings"])
        #expect(about.dislikes == ["small talk"])
    }

    @Test func answersFromTheEarlierQuestionnaireStillCount() {
        let earlier = QuestionnaireAnswers(selections: [.subjects: ["music"]], freeText: [.talkForHours: "Star Trek"],
                                           loves: "Being listened to", dislikes: "Being interrupted")
        let about = AboutThem.from(earlier)
        #expect(about.interests == ["music", "Star Trek"])
        #expect(about.likes == ["Being listened to"] && about.dislikes == ["Being interrupted"])
    }

    @Test func theCompanionIsItsBaseWithNoInterestsGivenToIt() {
        let identity = CompanionIdentity.formed(from: QuestionnaireAnswers(selections: [.subjects: ["history"]]), voiceID: "plainspoken")
        #expect(identity.personality == .base)
        #expect(CompanionPersonality.base.interests.isEmpty)
        #expect(identity.linguisticProfileID == "plainspoken")
        #expect(identity.personInterests == ["history"])
    }

    @Test func thePromptStatesWhatItKnowsOfThemAndItsValuesOnly() {
        let answers = QuestionnaireAnswers(selections: [.subjects: ["psychology"], .avoidedSubjects: ["sports"]],
                                           freeText: [.likes: "Star Trek", .dislikes: "small talk"])
        let text = IdentityContext.stableText(identity: .formed(from: answers, voiceID: nil), companionName: "Sam", personName: "Alex")
        #expect(text == """
            What Sam knows about Alex from getting to know them:
            - Alex's interests: psychology.
            - Subjects Alex would rather not talk about: sports. Sam doesn't bring them up.
            - Alex likes: Star Trek.
            - Alex dislikes: small talk.
            Sam always holds to honesty and intellectual independence.
            """)
        let blank = IdentityContext.stableText(identity: .formed(from: QuestionnaireAnswers(), voiceID: nil), companionName: "Sam", personName: nil)
        #expect(blank == "Sam always holds to honesty and intellectual independence.")
    }

    @Test func aCompanionSavedByTheEarlierQuestionnaireStillOpens() throws {
        let saved = Data(#"{"version":1,"seed":7,"generatedAt":0,"linguisticProfileID":"plainspoken","sharedInterests":["history"],"complementaryInterests":["chess"],"independentInterests":[],"aestheticTastes":[],"values":[],"pursuits":[],"explicitPreferences":[],"explicitDislikes":[],"personality":{"traitValues":{},"voiceTags":[],"situationalRules":[],"interests":["chess"]}}"#.utf8)
        let identity = try JSONDecoder().decode(CompanionIdentity.self, from: saved)
        #expect(identity.linguisticProfileID == "plainspoken")
        #expect(identity.personality == .base, "its generated dials are left behind")
        #expect(identity.aboutThem.isEmpty, "what it knew is read again from the answers")
        let again = try JSONDecoder().decode(CompanionIdentity.self, from: JSONEncoder().encode(identity))
        #expect(again == identity)
    }
}

@Suite struct InterestMatcherTests {
    @Test func findsNamesAndAliasesOnWordBoundaries() {
        #expect(InterestMatcher.detect(in: "I watched a film about BIRDS and the Ocean.") == ["film_tv", "ornithology", "oceanography"])
        #expect(InterestMatcher.detect(in: "Maths, then some chess.") == ["mathematics", "chess"])
        #expect(InterestMatcher.detect(in: "Is there any art in it?") == ["art_design"])
    }

    @Test func noSubstringFalsePositives() {
        #expect(InterestMatcher.detect(in: "Let's start the party; prehistory is smart.").isEmpty)
        #expect(InterestMatcher.detect(in: "a cartoon about sporty heartbeats").isEmpty)
        #expect(InterestMatcher.detect(in: "").isEmpty)
    }

    @Test func everydayAliasesAreNotCounted() {
        #expect(InterestMatcher.detect(in: "What type of space do you need? This rocks. The weather is grey.").isEmpty)
        #expect(InterestMatcher.detect(in: "typography and astronomy") == ["typography", "astronomy"])
    }

    @Test func longestSpellingWins() {
        #expect(InterestMatcher.detect(in: "the history of science is odd") == ["history_of_science"])
        #expect(InterestMatcher.detect(in: "art and design") == ["art_design"])
    }

    @Test func everySubjectOfferedIsInTheLibrary() {
        for option in Questionnaire.subjectOptions {
            #expect(IdentityTaxonomy.interest(id: option.id) != nil, "\(option.id)")
        }
    }

    @Test func freeTextIsSplitTrimmedAndCapped() {
        #expect(FreeTextItems.interests(from: "astronomy, old maps and folk songs; Art and design") ==
                ["astronomy", "old maps", "folk songs", "Art and design"])
        #expect(FreeTextItems.interests(from: "Neuroscience. Building software, reading and science fiction! Mythology")
            == ["Neuroscience", "Building software", "reading", "science fiction", "Mythology"])
        #expect(FreeTextItems.interests(from: "   ") == [])
        let many = (1...20).map { number in "topic \(number)" }.joined(separator: ", ")
        #expect(FreeTextItems.interests(from: many).count == FreeTextItems.maximumInterests)
    }
}
