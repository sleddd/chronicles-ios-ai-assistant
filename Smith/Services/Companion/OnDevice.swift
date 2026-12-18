import Foundation
import FoundationModels
import SmithCore

/// Apple's on-device model (Apple Intelligence). Nothing here leaves the device.
/// Used to summarize journal entries during import and, when available, to
/// write conversation summaries.
nonisolated enum OnDevice {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return "This device doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence is turned off in System Settings."
        case .unavailable(.modelNotReady): return "Apple Intelligence is still getting ready."
        default: return "Apple Intelligence isn't available."
        }
    }
}

@Generable
enum GeneratedTone: String { case light, steady, mixed, heavy }

@Generable
enum GeneratedTheme: String { case work, health, family, relationships, creativity, rest, money, growth }

@Generable
struct GeneratedJournalSummary {
    @Guide(description: "The overall emotional tone of the entry")
    var tone: GeneratedTone
    @Guide(description: "Up to three broad themes the entry is about", .maximumCount(3))
    var themes: [GeneratedTheme]
    @Guide(description: "One neutral sentence, under 15 words, summarizing the entry without quoting it or naming anyone")
    var line: String
}

nonisolated struct OnDeviceJournalSummarizer: JournalSummarizer {
    func summarize(_ text: String) async -> JournalSummary? {
        guard OnDevice.isAvailable else { return nil }
        let session = LanguageModelSession(instructions: """
            You summarize private journal entries for the person's own reference. Pick the tone and up to three \
            broad themes from the given lists, and write one short neutral sentence. Never quote the entry.
            """)
        do {
            let response = try await session.respond(to: String(text.prefix(6000)), generating: GeneratedJournalSummary.self)
            let generated = response.content
            return JournalSummary(tone: JournalTone(rawValue: generated.tone.rawValue) ?? .steady,
                                  themes: generated.themes.compactMap { JournalTheme(rawValue: $0.rawValue) },
                                  line: String(generated.line.prefix(140)))
        } catch {
            return nil
        }
    }
}

@Generable
struct GeneratedThread {
    @Guide(description: "Something left open that could naturally come up again")
    var text: String
    @Guide(description: "The date it concerns as yyyy-MM-dd, only if the conversation established one; otherwise empty")
    var date: String
}

@Generable
struct GeneratedSettled {
    @Guide(description: "The id of an earlier open thread, as listed")
    var id: String
    @Guide(description: "resolved or superseded")
    var status: String
}

@Generable
struct GeneratedWrapUp {
    @Guide(description: "Two to four plain sentences: what was talked about, anything decided, and what was left open")
    var summary: String
    @Guide(description: "Open threads the conversation leaves")
    var openThreads: [GeneratedThread]
    @Guide(description: "Earlier open threads this conversation settled")
    var settled: [GeneratedSettled]
}

nonisolated enum OnDeviceWrapUp {
    static func run(transcript: String, name: String = CompanionName.fallback, today: String? = nil) async -> WrapUpResult? {
        guard OnDevice.isAvailable else { return nil }
        let session = LanguageModelSession(instructions: WrapUp.instructions(name: name, today: today))
        do {
            let wrapUp = try await session.respond(to: String(transcript.suffix(9000)), generating: GeneratedWrapUp.self).content
            let summary = wrapUp.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !summary.isEmpty else { return nil }
            let threads = wrapUp.openThreads.compactMap { thread -> WrapUpResult.Thread? in
                let text = thread.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : .init(text: text, day: Day.isReal(thread.date) ? thread.date : nil)
            }
            let settled = wrapUp.settled.compactMap { settledThread in WrapUpResult.Settled.Status(rawValue: settledThread.status).map { status in WrapUpResult.Settled(threadID: settledThread.id, status: status) } }
            return WrapUpResult(summary: summary, openThreads: threads, settled: settled)
        } catch {
            return nil
        }
    }
}

/// How strongly an emotion is present.
@Generable
enum GeneratedEmotionStrength: String { case slight, clear, strong }

/// One emotion heard in a message, from the 28 GoEmotions labels.
@Generable
struct GeneratedEmotion {
    @Guide(description: "One of: admiration, amusement, anger, annoyance, approval, caring, confusion, curiosity, desire, disappointment, disapproval, disgust, embarrassment, excitement, fear, gratitude, grief, joy, love, nervousness, optimism, pride, realization, relief, remorse, sadness, surprise, neutral")
    var label: String
    var strength: GeneratedEmotionStrength
}

@Generable
struct GeneratedEmotionReading {
    @Guide(description: "Up to three emotions the writer expresses in this message, strongest first", .maximumCount(3))
    var emotions: [GeneratedEmotion]
}

/// Apple's on-device model reading the emotions in a message: it picks up to three of the 28
/// GoEmotions labels with a strength, which the engine's tuning (from Oread) already understands.
/// Nothing leaves the device. Nil when Apple Intelligence isn't available or it fails.
nonisolated struct OnDeviceEmotionReader: EmotionReader {
    /// Scores for each strength, on the 0…1 scale an emotion model gives.
    static let scoreByStrength: [GeneratedEmotionStrength: Double] = [.slight: 0.35, .clear: 0.6, .strong: 0.85]
    /// The turns just before the message ("Them: …", "Sam: …"), so relief, sarcasm or venting reads
    /// as what it is. Context only: the message alone is read.
    var earlier: [String] = []

    /// (18 December 2026: the earlier wording's example, "relief after something hard is relief", had the
    /// model call nearly every message relief; everyday messages now read as neutral unless a feeling is there.)
    static let instructions = """
        You read the emotions a person expresses in their latest chat message. Choose up to three from the given \
        labels, each with a strength, only for feelings the message actually expresses. Most everyday messages \
        (a greeting, a question, a plan, small talk) express little or nothing: then choose neutral, or the one \
        feeling that is clearly there. Read what they mean in context, not single words: a joke or sarcasm is not \
        distress, and venting about a thing is annoyance, not grief. Include mixed feelings when they are there. \
        The earlier turns are context only: rate the latest message.
        """

    /// Loads the model ahead of the first message, so that one isn't read by the fallback while it loads.
    static func prewarm() {
        guard OnDevice.isAvailable else { return }
        LanguageModelSession(instructions: instructions).prewarm()
    }

    func read(_ text: String) async -> EmotionReading? {
        guard OnDevice.isAvailable else { return nil }
        let session = LanguageModelSession(instructions: Self.instructions)
        let context = earlier.isEmpty ? "" : "Earlier in the conversation:\n" + earlier.map { String($0.prefix(600)) }.joined(separator: "\n") + "\n\n"
        do {
            let generated = try await session.respond(to: context + "Latest message:\n" + String(text.prefix(2000)),
                                                      generating: GeneratedEmotionReading.self).content
            var scores: [GoEmotion: Double] = [:]
            for emotion in generated.emotions {
                // (Its own words for a feeling are read too: "hope" is optimism, "anxiety" nervousness)
                guard let label = GoEmotion.from(word: emotion.label) else { continue }
                scores[label] = max(scores[label] ?? 0, Self.scoreByStrength[emotion.strength] ?? 0.5)
            }
            return scores.isEmpty ? nil : EmotionReading(scores)
        } catch {
            return nil
        }
    }
}

@Generable
struct GeneratedTopicPick {
    @Guide(description: "One of the listed topic names, exactly as written")
    var topic: String
    @Guide(description: "What in the message belongs in that topic, in a few words")
    var what: String
}

@Generable
struct GeneratedTopicPicks {
    @Guide(description: "Topics the message has something to record in; empty when it has nothing", .maximumCount(3))
    var picks: [GeneratedTopicPick]
}

/// Which of their Chronicles topics something in their message belongs in ("a burger for dinner"
/// → Meals), read by Apple's on-device model. Nothing leaves the device.
nonisolated struct OnDeviceTopicSpotter {
    func spot(_ message: String, topics: [String]) async -> [(topic: String, what: String)]? {
        guard OnDevice.isAvailable, !topics.isEmpty else { return nil }
        let session = LanguageModelSession(instructions: """
            You read one chat message and decide whether it mentions something the person would record in one of \
            their journal topics: a meal or drink they had, a win or something they got done, exercise, sleep, a \
            book or show, a symptom, and so on. Choose only from the listed topics, and only for what they actually \
            did or had, not plans or wishes. When nothing fits, choose none.
            """)
        let prompt = "Topics: " + topics.joined(separator: ", ") + "\n\nMessage: " + String(message.prefix(1500))
        do {
            let picks = try await session.respond(to: prompt, generating: GeneratedTopicPicks.self).content.picks
            return picks.compactMap { pick in
                guard let topic = topics.first(where: { name in name.caseInsensitiveCompare(pick.topic.trimmingCharacters(in: .whitespaces)) == .orderedSame })
                else { return nil }
                return (topic, String(pick.what.prefix(80)))
            }
        } catch {
            return nil
        }
    }
}
