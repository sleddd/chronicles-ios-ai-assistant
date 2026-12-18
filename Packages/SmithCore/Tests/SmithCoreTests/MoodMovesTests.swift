import Foundation
import Testing
@testable import SmithCore

/// Sam's mood moves with what is said (the owner, 18 December 2026: it never left "content", even
/// when called a piece of shit). Readings as Apple's on-device model gives them.
struct MoodMovesTests {
    let engine = CompanionEngine(companionName: "Sam")

    func label(after text: String, _ reading: EmotionReading) -> String {
        let state = engine.personMessage(text: text, reading: reading, personality: .sam, state: engine.initialState(for: .sam), at: Date()).state
        return engine.lore.moodLabel(for: state.mood).label
    }

    @Test func anInsultLandsAtOnce() {
        let mood = label(after: "You're a piece of shit.", EmotionReading([.anger: 0.85, .disgust: 0.6, .annoyance: 0.6]))
        #expect(["irritated", "angry", "frustrated", "indignant"].contains(mood), "\(mood)")
    }

    @Test func theirGoodNewsIsShared() {
        let mood = label(after: "I got the job!!", EmotionReading([.joy: 0.85, .excitement: 0.6, .relief: 0.35]))
        #expect(["joyful", "delighted", "excited"].contains(mood), "\(mood)")
    }

    @Test func theirHardNewsBringsConcernNotBoredom() {
        let mood = label(after: "My dog died this morning.", EmotionReading([.sadness: 0.85, .grief: 0.85]))
        #expect(["concerned", "sad", "disappointed", "tender", "wistful"].contains(mood), "\(mood)")
    }

    @Test func anOrdinaryQuestionLeavesSamWarm() {
        let mood = label(after: "What should I cook tonight?", EmotionReading([.curiosity: 0.35, .neutral: 0.6]))
        #expect(!["irritated", "angry", "sad", "concerned", "bored", "contemptuous"].contains(mood), "\(mood)")
    }

    @Test func theModelHasTimeToRead() {
        #expect(EmotionReadingRace.deadline >= .seconds(3))
    }
}

/// The on-device model's own words for a feeling are read, not dropped.
struct EverydayEmotionWordsTests {
    @Test func itsOwnWordsAreRead() {
        #expect(GoEmotion.from(word: "Hope") == .optimism)
        #expect(GoEmotion.from(word: "anticipation") == .optimism)
        #expect(GoEmotion.from(word: "Anxiety") == .nervousness)
        #expect(GoEmotion.from(word: "loss") == .grief)
        #expect(GoEmotion.from(word: "Neutral") == .neutral)
        #expect(GoEmotion.from(word: " sadness ") == .sadness)
        #expect(GoEmotion.from(word: "wibble") == nil)
    }

    @Test func everyEverydayWordNamesARealLabel() {
        for (word, label) in GoEmotion.everydayWords { #expect(GoEmotion(rawValue: word) == nil || GoEmotion(rawValue: word) == label, "\(word)") }
    }

    @Test func askingForSomethingToHopeForMovesSam() {
        // As Apple's model reads it: hope, strong; neutral and sadness, clear
        let engine = CompanionEngine(companionName: "Sam")
        let reading = EmotionReading([.optimism: 0.85, .neutral: 0.6, .sadness: 0.6])
        let state = engine.personMessage(text: "give me something to wake up for or hope for tomorrow morning", reading: reading,
                                         personality: .sam, state: engine.initialState(for: .sam), at: Date()).state
        let label = engine.lore.moodLabel(for: state.mood)
        #expect(["hopeful", "fond", "tender", "eager"].contains(label.label), "\(label.label)")
    }
}

/// They aren't read as sad on a first message: nothing is guessed when the model doesn't answer,
/// and a few words count for half.
struct NoSadnessInventedTests {
    @Test func theFallbackGuessesNothing() {
        let fallback = SentimentEmotionReader.reading(of: "hey sam")
        let taken = EmotionReadingRace.forEngine(fallback, fromModel: false, message: "hey sam")
        #expect(taken.scores == [.neutral: 1])
        let mood = PersonMood.after(taken, previous: nil, tuning: .oread)
        #expect(mood.latestFeeling == nil && !mood.isDown)
    }

    @Test func aGreetingMisreadByTheModelNamesNoFeeling() {
        let misread = EmotionReading([.disappointment: 0.85, .neutral: 0.35, .admiration: 0.35])
        let taken = EmotionReadingRace.forEngine(misread, fromModel: true, message: "hey sam")
        #expect(PersonMood.after(taken, previous: nil, tuning: .oread).latestFeeling == nil)
        #expect(EmotionReadingRace.forEngine(EmotionReading([.admiration: 0.85, .excitement: 0.6]), fromModel: true, message: "Good morning!")
                == EmotionReading([.neutral: 1]))
        // A short insult or cheer still counts
        #expect(EmotionReadingRace.forEngine(EmotionReading([.anger: 0.85, .disgust: 0.6]), fromModel: true, message: "fuck you")
                == EmotionReading([.anger: 0.85]))
        #expect(EmotionReadingRace.forEngine(EmotionReading([.joy: 0.85]), fromModel: true, message: "yay!!") == EmotionReading([.joy: 0.85]))
        // A longer message is taken as read
        let longer = "Ugh, the build failed again."
        #expect(EmotionReadingRace.forEngine(misread, fromModel: true, message: longer) == misread)
    }
}
