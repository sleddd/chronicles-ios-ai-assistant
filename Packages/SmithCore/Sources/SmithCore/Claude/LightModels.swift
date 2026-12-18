import Foundation

/// The least expensive model each provider offers that does a small structured job well, for
/// requests marked `light` (the guidance step). When a provider turns the light model down (not
/// enabled for the account, or not in its region), the caller asks again with the chosen model.
public enum LightModels {
    /// Anthropic directly: Claude Haiku 5.5.
    public static let anthropic = "claude-haiku-5-5"
    /// OpenAI: Luna. The guidance step always uses it, whatever model was chosen for Sam (the others
    /// cost far more); it is also always offered as a choice, and used when none is chosen.
    public static let openAI = "gpt-6-luna"
    /// Gemini: the current Flash-Lite.
    public static let gemini = "gemini-flash-lite-latest"
    /// Amazon Bedrock: Claude Haiku 4.5 (Haiku 5.5 isn't in every region yet).
    static let bedrockHaiku = "anthropic.claude-haiku-4-5-20251001-v1:0"

    /// The light model for OpenAI or Gemini: the chosen one when it is already the light kind.
    public static func otherProvider(_ provider: AIProvider, chosen: String) -> String {
        switch provider {
        case .openai: return openAI
        case .gemini: return chosen.lowercased().contains("flash-lite") ? chosen : gemini
        default: return chosen
        }
    }

    /// Bedrock's Haiku 4.5, reached the same way as the chosen model: through the same cross-region
    /// inference profile ("us.", "eu.", "apac.", "global."…) when it is reached through one.
    public static func bedrock(chosen: String) -> String {
        let prefix = chosen.range(of: #"^[a-z]+\.(?=anthropic\.)"#, options: .regularExpression).map { String(chosen[$0]) } ?? ""
        return prefix + bedrockHaiku
    }
}
