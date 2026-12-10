import Foundation
import Security
import CryptoKit
import SmithCore

/// The AI Smith uses. With "Use the AI chosen in Chronicles" on (the default), the
/// provider, model and keys selected in Chronicles (In-App AI), held in memory only while
/// unlocked. Otherwise, or when Chronicles has no AI set up, Smith's own choice (Settings → AI).
nonisolated enum APIKeys {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var chronicles: ChroniclesAI?
    nonisolated(unsafe) private static var preferChronicles = true

    static func setChroniclesAI(_ selection: ChroniclesAI?) { lock.withLock { chronicles = selection } }
    static func setPreferChronicles(_ prefer: Bool) { lock.withLock { preferChronicles = prefer } }

    /// Chronicles' selection, when Smith is following it right now.
    static var followed: ChroniclesAI? { lock.withLock { preferChronicles ? chronicles : nil } }

    /// Using the Anthropic key from Chronicles.
    static var usingChronicles: Bool { followed?.provider == .anthropic }

    /// Who answers right now: Chronicles' choice, or Smith's own.
    static func provider(_ settings: SmithSettings) -> AIProvider {
        followed?.aiProvider ?? settings.aiProvider
    }

    /// The Anthropic key: Chronicles' (when it uses Anthropic), else the one saved in Smith.
    static func current() -> String? {
        if let chroniclesAI = followed, chroniclesAI.provider == .anthropic { return chroniclesAI.apiKey }
        return Keychain.apiKey
    }

    /// The key saved in Smith for one of its own choices (OpenAI and Gemini: the one saved in Smith).
    static func key(for provider: AIProvider) -> String? {
        switch provider {
        case .anthropic: current()
        case .openai: Keychain.openAIKey
        case .gemini: Keychain.geminiKey
        case .bedrock: followed?.bedrock?.isComplete == true ? "chronicles" : nil
        }
    }

    /// Whether there is what's needed to ask the AI right now.
    static func ready(_ settings: SmithSettings) -> Bool {
        followed != nil || key(for: settings.aiProvider) != nil
    }

    /// The judgment model for attuned replies: GPT-5.5 on the same OpenAI key the replies use.
    /// nil when replies aren't coming from OpenAI (the architecture is validated there only).
    static func judgmentTransport(_ settings: SmithSettings) -> ClaudeTransport? {
        let model = Attunement.judgmentModel(settings.judgmentModel)
        if let chroniclesAI = followed {
            guard chroniclesAI.provider == .openai else { return nil }
            return OpenAICompatibleTransport(provider: .openai, apiKey: { chroniclesAI.apiKey }, model: { model })
        }
        guard settings.aiProvider == .openai, Keychain.openAIKey != nil else { return nil }
        return OpenAICompatibleTransport(provider: .openai, apiKey: { Keychain.openAIKey }, model: { model })
    }

    /// Where every request to the AI goes. Decided when each request is made, so Chronicles'
    /// choice is followed as soon as it arrives (and dropped when Smith locks).
    static func transport(_ settings: SmithSettings) -> ClaudeTransport {
        ChosenTransport(own: settings.aiProvider, openAIModel: settings.openAIModel, geminiModel: settings.geminiModel)
    }

    private struct ChosenTransport: ClaudeTransport {
        let own: AIProvider
        let openAIModel: String
        let geminiModel: String

        func stream(_ request: ClaudeRequest) -> AsyncThrowingStream<SSEEvent, Error> { resolved().stream(request) }

        func resolved() -> ClaudeTransport {
            if let chroniclesAI = APIKeys.followed {
                switch chroniclesAI.provider {
                case .anthropic:
                    return URLSessionTransport(apiKey: { APIKeys.current() }, fallbackKey: { APIKeys.fallback() })
                case .openai:
                    return OpenAICompatibleTransport(provider: .openai, apiKey: { chroniclesAI.apiKey }, model: { chroniclesAI.model })
                case .bedrock:
                    return BedrockTransport(credentials: { chroniclesAI.bedrock }, model: { chroniclesAI.model })
                }
            }
            switch own {
            case .anthropic, .bedrock:
                return URLSessionTransport(apiKey: { APIKeys.current() }, fallbackKey: { APIKeys.fallback() })
            case .openai:
                let model = openAIModel
                return OpenAICompatibleTransport(provider: .openai, apiKey: { Keychain.openAIKey }, model: { model })
            case .gemini:
                let model = geminiModel
                return OpenAICompatibleTransport(provider: .gemini, apiKey: { Keychain.geminiKey }, model: { model })
            }
        }
    }

    /// The key saved in Smith, when `current()` is Chronicles' key: tried if that one is turned down.
    static func fallback() -> String? {
        usingChronicles ? Keychain.apiKey : nil
    }
}
