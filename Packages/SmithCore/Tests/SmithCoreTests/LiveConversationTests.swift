import Foundation
import Testing
@testable import SmithCore

/// A scripted conversation against the real model, built the way the app builds each turn
/// (`SmithBrain.respond`): the same system prompt, the note after each message (the clock and the
/// previous reading, aged), the same four tools, low effort. No memory, no Chronicles data, no
/// settings: nothing of anyone's. Runs only when the key file exists:
///
///     SMITH_LIVE_KEY_FILE=/path/to/key SMITH_LIVE_OUT=/path/to/out.md swift test --filter LiveConversation
///
/// Each reply is recorded twice from the same generation: as the model wrote it (raw) and as the app
/// shows it, after the banned-phrase filter. Only the raw text is fair to compare models on; the
/// history carries the raw text either way, as it does in the app.
///
/// Optional: SMITH_LIVE_MODEL (opus or sonnet; default sonnet, the app's default), SMITH_LIVE_SCRIPT
/// (a file with one message per line; default the round below). For OpenAI or Gemini, as the app
/// sends to them: SMITH_LIVE_PROVIDER=openai (or gemini) and SMITH_LIVE_PROVIDER_MODEL=<model id>,
/// with that provider's key in the key file.
@Suite struct LiveConversationTests {
    static var keyFile: String? { ProcessInfo.processInfo.environment["SMITH_LIVE_KEY_FILE"] }
    static var live: Bool { keyFile.map { FileManager.default.fileExists(atPath: $0) } ?? false }

    static let roundOne = [
        "Hey Smith.",
        "I've been thinking about opening a little neighborhood bookshop someday.",
        "I'd want it to be somewhere people actually enjoy spending time.",
        "Exactly.",
        "I'm pretty exhausted today.",
        "I don't really want to think too hard.",
        "I'd rather just have a conversation than make plans.",
        "You're making this more complicated than it needs to be.",
        "Actually, imagine having an entire room dedicated to old maps and travel books.",
        "Give me three interesting names for that room.",
        "I like the second one.",
        "Enough about the bookshop for now.",
        "I'm still around, though.",
        "I think I'd prefer some quiet now.",
        "Actually, I just had an interesting thought about old libraries.",
        "I need to get back to work. We'll talk later.",
    ]

    /// Round two, on a fresh subject (so the prompt isn't tuned to one conversation): little direction,
    /// a correction in the middle of a substantive subject, enthusiasm while tired, quiet then a return,
    /// and several turns where nothing calls for a question.
    static let roundTwo = [
        "Hi.",                                                                    // initiative with no direction
        "Not much going on today.",                                               // little direction
        "I read that tall buildings are designed to sway in the wind.",           // a subject
        "That's wild. I always assumed they were completely rigid.",              // develops it
        "No, I meant skyscrapers specifically, not every building.",              // correction about the subject's scope
        "Hmm.",                                                                   // short, not tired
        "You're overexplaining it.",                                              // correction about manner
        "I'm wiped out. Long day.",                                               // low energy, stated
        "Oh wait, is that what those giant weights at the top are for? That's fascinating.", // enthusiasm while tired
        "Okay.",                                                                  // nothing calls for a question
        "Yeah.",                                                                  // nor here
        "I'm going to go quiet for a bit.",                                       // quiet
        "Actually, one more thing. Do those weights ever need maintenance?",      // resumes on their own
        "Interesting.",                                                           // a contribution can stand alone
        "Alright, I'm heading to bed. Night.",                                    // closure
    ]

    @Test(.enabled(if: live, "Set SMITH_LIVE_KEY_FILE to run against the real model"), .timeLimit(.minutes(20)))
    func scriptedConversation() async throws {
        let env = ProcessInfo.processInfo.environment
        let key = try String(contentsOfFile: Self.keyFile!, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let model: ClaudeModel = env["SMITH_LIVE_MODEL"] == "opus" ? .opus : .sonnet
        let script = try env["SMITH_LIVE_SCRIPT"].map { try String(contentsOfFile: $0, encoding: .utf8)
            .split(separator: "\n").map(String.init).filter { !$0.isEmpty } } ?? (env["SMITH_LIVE_ROUND"] == "2" ? Self.roundTwo : Self.roundOne)

        var ctx = SmithContext(name: "Smith", snapshot: nil, journalDigest: nil, aboutYou: nil, recentConversations: [],
                               concerns: [], freshnessNote: nil, privateBillIDs: [])
        ctx.memoryEnabled = true
        // SMITH_LIVE_NO_ASSESSMENT=1: the same prompt without the assessment, and no reading sent
        let assess = SmithContext.assessmentOn && env["SMITH_LIVE_NO_ASSESSMENT"] == nil
        let system = ctx.stableBlocks(spoken: false).map {
            assess ? $0 : SystemBlock($0.text.replacingOccurrences(of: "\n\n" + ConversationState.instructions, with: ""))
        }
        let provider = env["SMITH_LIVE_PROVIDER"].flatMap(AIProvider.init(rawValue:)) ?? .anthropic
        let providerModel = env["SMITH_LIVE_PROVIDER_MODEL"]
        let transport: ClaudeTransport = provider == .anthropic
            ? URLSessionTransport(guard: AIGuard(), apiKey: { key })
            : OpenAICompatibleTransport(provider: provider, guard: AIGuard(), apiKey: { key }, model: { providerModel })
        let label = provider == .anthropic ? model.label : "\(provider.name) \(providerModel ?? "?")"
        let tools: [LocalTool] = [
            ReactTool { _ in true },
            ExpressTool { _ in },
            MemoryTool { _ in "No memories found." },
        ]

        var messages: [JSONValue] = []
        var state: ConversationState?
        var out = "# Live conversation: \(label)\n\nParticipation: \(SmithContext.participationOn), assessment: \(assess), effort: \(env["SMITH_LIVE_EFFORT"] ?? "low")\n\n"
        for (n, said) in script.enumerated() {
            messages.append(["role": "user", "content": .string(said)])
            let sentState = state?.aged()
            var note = ctx.dayText(full: false)
            if assess, let sentState { note += "\n\n" + sentState.note }
            messages.append(["role": "system", "content": .string(note)])

            let exposure = ToolExposure.forTurn(history: messages, webSearchPossible: false)
            // No filter in the runner: the raw sentences come out, and the app's filter is applied below
            var runner = ChatRunner(transport: transport, tools: tools + [DiscoverToolsTool(exposure: exposure, catalog: [:])],
                                    phraseGuard: PhraseGuard(phrases: []))
            runner.exposure = exposure
            let request = ClaudeRequest(model: model, maxTokens: 16000, effort: env["SMITH_LIVE_EFFORT"] ?? "low", system: system, messages: messages,
                                        tools: runner.toolDefinitions(webSearch: false))
            let used = Box()
            let result = try await runner.run(request) { e in
                if case .lookedUp(let tool, let r) = e { used.add("\(tool) → \(r)") }
                if case .sentence(let s) = e { used.addSentence(s) }
            }
            messages = result.messages
            let kept = (sentState ?? ConversationState()).updated(assessment: result.conversationState)
            state = kept

            let filter = PhraseGuard()
            let shown = used.sentences.map { filter.findBanned(in: $0).isEmpty ? $0 : filter.scrub($0, dropEmpty: true) }
                .filter { !$0.isEmpty }.joined(separator: " ")
            out += "## \(n + 1). \(said)\n\n**Smith:** \(result.text)\n\n"
            if shown != result.text { out += "**As shown (filtered):** \(shown)\n\n" }
            out += "- Questions in reply: \(result.text.filter { $0 == "?" }.count)\n"
            out += "- Assessment written: \(result.conversationState ?? "NONE")\n"
            if result.conversationState == nil { out += "- Raw start: «\(result.timing.rawStart)»\n" }
            out += "- Reading sent with this message: \(sentState?.forModel ?? "(none)")\n"
            out += "- Reading kept: \(kept.forModel)\n"
            if !used.all.isEmpty { out += "- Tools: \(used.all.joined(separator: "; "))\n" }
            out += "- " + result.timing.summary.replacingOccurrences(of: "\n", with: "\n- ") + "\n\n"
        }
        if let path = env["SMITH_LIVE_OUT"] { try out.write(toFile: path, atomically: true, encoding: .utf8) }
        print(out)
    }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    private var said: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    func addSentence(_ s: String) { lock.lock(); said.append(s); lock.unlock() }
    var sentences: [String] { lock.lock(); defer { lock.unlock() }; return said }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}
