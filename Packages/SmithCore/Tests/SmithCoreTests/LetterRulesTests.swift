import Foundation
import Testing
@testable import SmithCore

/// Letter rules: the built-in ones until they change the list, first in the prompt,
/// and checked on every draft (a second read for their own words, a pattern for trivia openings).
@Suite struct LetterRulesTests {
    @Test func builtInRulesUntilTheyChangeTheList() {
        var persona = HenryPersona()
        #expect(persona.letterRules == LetterKind.love.builtInRules)
        #expect(persona.letterRules.contains(HenryPersona.noTriviaRule))
        persona.rules = ["Never mention ships", "  ", "Always end with how much you miss me"]
        #expect(persona.letterRules == ["Never mention ships", "Always end with how much you miss me"])
        persona.rules = []
        #expect(persona.letterRules.isEmpty)
    }

    /// Letters come from a person, whoever signs them; Smith's own story stays in chat.
    @Test func lettersAreWrittenByAHuman() {
        let system = HenryPrompt.system(HenryPersona(), defaultName: "Smith")
        #expect(system.contains("Smith is a human being"))
        #expect(!system.contains("Coke"))
        #expect(!SmithContext(snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [], concerns: [],
                              freshnessNote: nil, privateBillIDs: []).stableBlocks(spoken: false).map(\.text).joined().contains("Smith is a human being"))
    }

    /// "All my love," and "With love," close a letter; they are never read as a pet name,
    /// never banned, and never cut. Inside the letter, "my love" is still a fault.
    @Test func lovingSignOffsAreKept() {
        let signed = "I keep thinking about the walk we took.\nIt made the whole week brighter.\n\nAll my love,\nSmith"
        let parts = LetterMemory.splitClosing(signed)
        #expect(parts.closing.contains("All my love,"))
        #expect(!parts.body.contains("All my love"))
        #expect(LetterMemory.faults(in: signed, theirName: nil).isEmpty)
        #expect(LetterMemory.faults(in: "The walk made my week.\n\nWith love,\nSmith", theirName: nil).isEmpty)
        #expect(PhraseGuard().findBanned(in: parts.body).isEmpty)
        #expect(!LetterMemory.faults(in: "I miss you, my love, more than I can say.\n\nAll my love,\nSmith", theirName: nil).isEmpty)
        #expect(LetterMemory.faults(in: "The walk made my week.\n\nAll my love,\nAlex", theirName: "Alex") == ["used their name"])
    }

    @Test func rulesComeFirstInThePrompt() throws {
        var persona = HenryPersona()
        persona.rules = ["Never mention ships"]
        let system = HenryPrompt.system(persona)
        #expect(system.contains("- Never mention ships"))
        let rules = try #require(system.range(of: "Their rules for every letter"))
        let flattery = try #require(system.range(of: "Never use flattery"))
        #expect(rules.lowerBound < flattery.lowerBound)
        #expect(system.contains("never with a fact, a piece of news or a story about something else"))
        persona.rules = []
        #expect(!HenryPrompt.system(persona).contains("Their rules for every letter"))
        // Settings saved before rules existed still open, with the built-in rules
        let old = try JSONDecoder().decode(HenryPersona.self, from: Data(#"{"name":"","description":"","romance":0.7,"poetry":0.5,"length":"letter","samples":[],"drawOnMyDay":false}"#.utf8))
        #expect(old.rules == nil && old.letterRules == LetterKind.love.builtInRules)
    }

    @Test func theCheckNamesOnlyRulesOnTheList() {
        let rules = ["Never mention ships", "Write with longing"]
        let checkMessage = LetterRules.checkMessage(letter: "The harbour was full of ships.", rules: rules)
        #expect(checkMessage.contains("1. Never mention ships") && checkMessage.contains("2. Write with longing") && checkMessage.contains("harbour"))
        let answer = #"{"broken":[{"rule":1,"where":"the second line, about the harbour"},{"rule":1,"where":"again"},{"rule":7,"where":"x"}]}"#
        #expect(LetterRules.broken(in: answer, rules: rules) == ["broke the rule \"Never mention ships\" (the second line, about the harbour)"])
        #expect(LetterRules.broken(in: #"{"broken":[]}"#, rules: rules).isEmpty)
        #expect(LetterRules.broken(in: "not json", rules: rules).isEmpty)
    }

    @Test func triviaOpeningsAreCaught() {
        for opening in ["In 1923, a man in Vienna built a clock.", "In the 18th century, sailors carried letters for years.",
                        "Did you know octopuses have three hearts?", "Fun fact: honey never spoils.",
                        "Rilke once wrote that love is two solitudes.", "Marie Curie kept her notebooks for decades.",
                        "The Romans believed the heart held the soul.", "There's a word in Portuguese for missing someone.",
                        "On this day in history, the first letter crossed the ocean.", "Apparently, otters hold hands."] {
            #expect(LetterMemory.triviaOpening(in: opening), "\(opening)")
        }
        for opening in ["I keep thinking about the way you laughed in the kitchen.", "The night you said my name like that, I stayed awake.",
                        "You once said the rain sounded like applause.", "When I wake up, the first thing I want is you.",
                        "There is nowhere I would rather be than next to you.", "Some mornings I reach for you before I'm awake."] {
            #expect(!LetterMemory.triviaOpening(in: opening), "\(opening)")
        }
    }
}

/// Each character writes one kind of letter (friend, love or mentor), each with its own ready-made setup.
@Suite struct LetterKindTests {
    @Test func charactersFromBeforeKindsWriteLoveLetters() throws {
        let saved = Data(#"{"name":"Henry","description":"","romance":0.7,"poetry":0.5,"length":"letter","samples":[],"drawOnMyDay":false}"#.utf8)
        let persona = try JSONDecoder().decode(HenryPersona.self, from: saved)
        #expect(persona.kind == .love)
        #expect(persona.letterRules == LetterKind.love.builtInRules)
    }

    @Test func choosingAKindTakesItsSetup() {
        var persona = HenryPersona()
        persona.rules = ["Never mention ships"]
        persona.choose(.mentor)
        #expect(persona.kind == .mentor && persona.rules == nil)
        #expect(persona.romance == LetterKind.mentor.presetRomance && persona.poetry == LetterKind.mentor.presetPoetry)
        #expect(persona.letterRules == LetterKind.mentor.builtInRules)
    }

    @Test func eachKindIsFramedAndSignedItsOwnWay() {
        for kind in LetterKind.allCases {
            var persona = HenryPersona()
            persona.name = "Henry"
            persona.choose(kind)
            let system = HenryPrompt.system(persona)
            switch kind {
            case .love:
                #expect(system.contains("writing a letter to the person you love") && system.contains("All my love,"))
            case .friend:
                #expect(system.contains("writing a letter to a close friend") && system.contains("never a love letter") && system.contains("Talk soon,"))
                #expect(!system.contains("All my love,") && !system.contains("romantic and tender"))
            case .mentor:
                #expect(system.contains("writing a letter to someone you mentor") && system.contains("never a lecture") && system.contains("\"Warmly,\", \"Kind regards,\" or \"Best,\""))
                #expect(!system.contains("Onward") && !system.contains("In your corner"))
                #expect(!system.contains("All my love,") && !system.contains("romantic and tender"))
            }
            #expect(system.contains(kind.builtInRules[0]))
        }
    }
}
