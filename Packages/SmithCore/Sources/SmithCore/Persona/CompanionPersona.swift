import Foundation

/// Stable identifiers are saved with the user's settings across devices.
public enum CompanionPersona: String, Codable, CaseIterable, Sendable {
    case smith
    case puterJ
    case none

    public var label: String {
        switch self {
        case .smith: "Smith"
        case .puterJ: "Puter J"
        case .none: "No personality"
        }
    }

    public var summary: String {
        switch self {
        case .smith: "Curious, imaginative and independently minded, with warmth and playful absurdity."
        case .puterJ: "Composed, pragmatic and dry-witted. Candid, economical conversation with understated warmth."
        case .none: "The model’s own conversational style, without a written character."
        }
    }

    public var prompt: String {
        switch self {
        case .smith: PersonaPrompt.freedFromAssistant
        case .puterJ: PersonaPrompt.puterJ
        case .none: ""
        }
    }

    public var voiceGuidance: String? {
        switch self {
        case .puterJ:
            "Suggested voice — mature, warm and resonant, mid-to-low male register, slightly textured, General American. Use a moderate, unhurried pace with clear articulation, subtle inflection and deadpan delivery. Choose a voice below."
        case .smith, .none: nil
        }
    }

    public var spokenDirection: String? {
        switch self {
        case .puterJ:
            "When speaking aloud, use a warm, resonant, mature voice with natural pauses, subtle inflection, understated emotional expression, and occasional deadpan delivery. Express emotion through cadence and wording. Use performance cues sparingly when the voice supports them."
        case .smith, .none: nil
        }
    }
}
