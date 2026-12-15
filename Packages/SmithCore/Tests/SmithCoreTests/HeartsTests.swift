import Testing
@testable import SmithCore

/// Sam's hearts are red: any other colour the model writes is changed before it is shown.
struct HeartsTests {
    @Test func everyOtherHeartBecomesTheRedOne() {
        #expect(Hearts.onlyRed("Proud of that 💜") == "Proud of that \(Hearts.red)")
        #expect(Hearts.onlyRed("💙💚 and 💖") == "\(Hearts.red)\(Hearts.red) and \(Hearts.red)")
        for heart in Hearts.others { #expect(Hearts.onlyRed("a \(heart) b") == "a \(Hearts.red) b") }
    }

    @Test func theRedHeartAndEverythingElseStayAsWritten() {
        #expect(Hearts.onlyRed("Yes \(Hearts.red)") == "Yes \(Hearts.red)")
        #expect(Hearts.onlyRed("No hearts here, only a 🌱.") == "No hearts here, only a 🌱.")
    }

    @Test func aLetterHasNoEmoji() {
        #expect(LetterMemory.withoutEmoji("Thinking of you \u{2764}\u{FE0F}.\nThe garden 🌱 can wait 😊\n\nYours,\nAda") == "Thinking of you.\nThe garden can wait\n\nYours,\nAda")
        #expect(LetterMemory.withoutEmoji("At 7:30 you said #1 mattered; 50% done.") == "At 7:30 you said #1 mattered; 50% done.")
        #expect(LetterMemory.withoutEmoji("🇨🇦 Flags and 1️⃣ keycaps go too.") == "Flags and keycaps go too.")
    }

    @Test func theTalkingRulesSayRedOnly() {
        let rules = EngineTexts.conductRules.joined(separator: "\n")
        #expect(rules.contains("always the red one"))
    }
}
