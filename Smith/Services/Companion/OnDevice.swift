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
