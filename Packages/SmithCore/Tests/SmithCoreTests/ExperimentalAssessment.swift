import Foundation
@testable import SmithCore

/// Assessment variants under test, for the live harness only. The app's assessment is
/// `ConversationState.instructions`; none of this is in it. Results (2026-12-09): subject interest,
/// leadership, uptake and the uncertainty guidance were read accurately but changed no behavior,
/// on Sonnet or Luna.
enum ExperimentalAssessment {
    static let levels: [String: Set<String>] = [
        "subject_interest": ["developing", "sustained", "declining"],
        "tone": ["neutral", "playful", "serious", "reflective", "practical", "warm", "casual"],
        "leadership": ["companion_led", "user_led", "mutual", "emerging"],
        "uptake": ["development", "continuation", "appreciation", "acknowledgment", "redirection", "rejection"],
    ]
    static let names: [String: String] = [
        "subject_interest": "interest in the current subject", "tone": "the tone of the interaction",
        "leadership": "who is leading the conversation", "uptake": "how their latest message takes up the conversation",
    ]
    static let definitions: [String: String] = [
        "subject_interest": "Subject interest describes their involvement in the current subject, not their interest in conversation. It belongs to the current subject and starts again as unknown when the subject changes. Brief replies alone do not establish disinterest, but a sequence of minimal acknowledgments without reciprocal development can be evidence that a subject isn't gaining traction.",
        "tone": "Tone describes the expressive character of the interaction, not a diagnosis of the user.",
        "leadership": "Leadership describes who is currently supplying the direction and substance of the conversation: companion_led, user_led, mutual, or emerging (not yet established). A conversation can be companion-led and fully reciprocal.",
        "uptake": "Uptake describes how their latest message receives the conversation: development (adds substance), continuation (asks to hear more), appreciation (expresses enjoyment or interest), acknowledgment (acknowledges without developing), redirection (introduces another direction) or rejection (declines the subject or approach).",
    ]
    /// The user's uncertainty guidance.
    static let uncertainty = """
        Ambiguous conversational signals may remain ambiguous.

        Distinguish observable interaction patterns from interpretations of the user's internal state. Brief acknowledgments, pauses and limited elaboration do not independently establish fatigue, dissatisfaction or a desire to disengage.

        A lack of reciprocal development may indicate that a conversational subject or approach is not gaining traction without establishing why.

        Adapt conversational participation without requiring a definitive interpretation of the user's circumstances.
        """

    /// The assessment text with the uncertainty guidance and/or further dimensions.
    static func instructions(uncertainty withUncertainty: Bool, dimensions: [String]) -> String {
        var text = ConversationState.instructions
        var added = dimensions.compactMap { definitions[$0] }
        if withUncertainty { added.insert(uncertainty, at: 0) }
        let last = "Use these readings as contextual awareness rather than behavioral directives."
        if !added.isEmpty { text = text.replacingOccurrences(of: last, with: (added + [last]).joined(separator: "\n\n")) }
        guard !dimensions.isEmpty else { return text }
        let named = dimensions.compactMap { names[$0] }.joined(separator: ", ")
        let keys = (["energy", "receptivity"] + dimensions).joined(separator: ", ")
        let format = dimensions.map { key in
            let values = (levels[key] ?? []).sorted().map { "\"\($0)\"" }.joined(separator: " | ")
            return #""\#(key)": \#(values) | "unknown", "\#(key)_basis": "stated" | "inferred" | "carried""#
        }.joined(separator: ", ")
        return text
            .replacingOccurrences(of: "briefly assess the user's current energy and conversational receptivity in the context of the interaction.", with: "briefly assess the user's current energy and conversational receptivity, and \(named), in the context of the interaction.")
            .replacingOccurrences(of: "containing only energy, energy_basis, receptivity and receptivity_basis.", with: "containing only \(keys), each with its basis.")
            .replacingOccurrences(of: #""receptivity_basis": "stated" | "inferred" | "carried"}."#, with: #""receptivity_basis": "stated" | "inferred" | "carried", "# + format + "}.")
    }

    /// The further readings, kept, aged and sent back the way energy and receptivity are.
    struct Extra {
        let dimensions: [String]
        var readings: [String: ConversationState.Reading] = [:]

        func aged() -> Extra {
            var e = self
            e.readings = readings.compactMapValues { r in
                var r = r; r.age += 1
                return r.age > ConversationState.lasts(r.source) ? nil : r
            }
            return e
        }

        func updated(assessment json: String?) -> Extra {
            let a = json.flatMap { try? JSONValue.parse(Data($0.utf8)) }?.object ?? [:]
            var e = self
            for key in dimensions {
                let value = a[key]?.string?.lowercased(), basis = a[key + "_basis"]?.string?.lowercased()
                guard let value, let source = basis.flatMap(ConversationState.Source.init(rawValue:)) else { continue }
                if value == "unknown" { e.readings[key] = nil; continue }
                guard levels[key]?.contains(value) == true else { continue }
                if source == .inferred, let current = readings[key], current.source == .inferred, current.value == value { continue }
                e.readings[key] = ConversationState.Reading(value: value, source: source)
            }
            return e
        }

        /// The note sent with a message: the app's reading with these added.
        func note(with state: ConversationState) -> String {
            var o = (try? JSONValue.parse(Data(state.forModel.utf8)))?.object ?? [:]
            for key in dimensions {
                let r = readings[key]
                o[key] = .string(r?.value ?? "unknown")
                if let r { o[key + "_basis"] = .string(r.source.rawValue); o[key + "_messages_ago"] = .number(Double(r.age)) }
            }
            let json = (try? JSONValue.object(o).encoded()).map { String(decoding: $0, as: UTF8.self) } ?? state.forModel
            return "Your previous reading of the conversation (messages_ago: how many of their messages back the evidence came): " + json
        }
    }
}
