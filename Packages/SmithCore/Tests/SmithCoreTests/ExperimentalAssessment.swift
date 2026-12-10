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

    /// The assessment with energy and receptivity only, no bases (round 18, reliability).
    static let simple: String = {
        let lines = ConversationState.instructions.components(separatedBy: "\n").map { line -> String in
            if line.hasPrefix("Format:") { return #"Format: {"energy": "low" | "moderate" | "high" | "unknown", "receptivity": "open" | "limited" | "closing" | "unknown"}."# }
            return line.replacingOccurrences(of: "containing only energy, energy_basis, receptivity and receptivity_basis.", with: "containing only energy and receptivity.")
        }
        return lines.joined(separator: "\n")
    }()

    /// Explicit conversational judgment (round 17): after describing what is happening, the model
    /// names how it will take part, in the same block, before the reply.
    static let judgment = "After the assessment, decide how you will take part in this reply and name it in \"approach\": a few words of your own (for example: carry on with the story, move somewhere new, ask about their day, keep it light and simple). The assessment describes what is happening; the approach is your judgment of how to participate. It applies to this reply only."

    static func withJudgment(_ text: String) -> String {
        let last = "Use these readings as contextual awareness rather than behavioral directives."
        return text
            .replacingOccurrences(of: last, with: last + "\n\n" + judgment)
            .replacingOccurrences(of: "containing only energy", with: "containing energy")
            .replacingOccurrences(of: "each with its basis.", with: "each with its basis, then approach.")
            .replacingOccurrences(of: "receptivity and receptivity_basis.", with: "receptivity and receptivity_basis, then approach.")
            .replacingOccurrences(of: #""receptivity_basis": "stated" | "inferred" | "carried"}."#, with: #""receptivity_basis": "stated" | "inferred" | "carried", "approach": "<a few words>"}."#)
    }

    /// Two-call judgment (round 19): a separate call decides how to take part; the reply call
    /// receives that as its direction for the turn. Actionable, not scripted.
    static let planner = """
        You decide how an AI companion named Sam should take part in its next reply. Read the recent conversation \
        and the user's latest message. In one or two sentences, name the conversational direction: what to continue, \
        change or let go of, and how light or demanding the reply should be. Make it actionable without scripting \
        the words, length or structure. For example: "Continue the subject through one accessible observation. \
        Reduce technical detail and preserve their enjoyment of the subject." Not too abstract ("keep the wonder \
        gentle") and not prescriptive ("three sentences beginning with Imagine").
        """
    static var plannerSchema: JSONValue {
        ["type": "object", "properties": ["approach": ["type": "string"]], "required": ["approach"], "additionalProperties": false]
    }
    /// The known appropriate direction for each kind of moment (the oracle condition).
    static let oracleApproaches: [String: String] = [
        "social_contact": "Make natural social contact with the person before bringing in anything of your own.",
        "ambiguous_acknowledgment": "Let your current subject go without commenting on it, and open a different avenue: the person, their evening, or something new.",
        "engaged_listening": "Continue the current subject with one more substantial, vivid development; don't hand the choice back.",
        "explicit_disinterest": "Move to a different subject directly. A brief acknowledgment is enough.",
        "unreciprocated_humor": "Let the joke end and move somewhere else, without commenting on the joke.",
        "low_energy_engagement": "Continue the subject through one accessible observation. Reduce technical detail and preserve their enjoyment of the subject.",
        "reciprocal_exploration": "Develop their idea with them, adding a perspective of your own, without steering to a subject of yours.",
    ]
    static func directionNote(_ approach: String) -> String { "Your direction for this reply: " + approach }

    /// Classifier mapped to direction (round 20). Selective (F): only where the model has shown a
    /// weakness, in the user's wording; nothing otherwise. Full (E): the same four, plus a direction
    /// for every other kind of moment, so E and F differ only in selectivity.
    static let selectiveDirections: [String: String] = [
        "ambiguous_acknowledgment": "Explore another conversational avenue without attributing an internal state to the user.",
        "unreciprocated_humor": "Move beyond the humorous subject naturally.",
        "low_energy_engagement": "Develop the subject through accessible imagery and limited technical density.",
        "explicit_disinterest": "Transition directly to another subject.",
    ]
    /// Selective, with the oracle's exact wording for the four (round 20b): the reference directions.
    static let selectiveOracleDirections: [String: String] = oracleApproaches.filter { selectiveDirections.keys.contains($0.key) }
    static let fullDirections: [String: String] = selectiveDirections.merging([
        "social_contact": oracleApproaches["social_contact"]!,
        "engaged_listening": oracleApproaches["engaged_listening"]!,
        "reciprocal_exploration": oracleApproaches["reciprocal_exploration"]!,
    ], uniquingKeysWith: { a, _ in a })

    /// Demonstration selection (round 17): which kind of moment the user's latest message makes,
    /// to pick one relevant example. Narrow on purpose: selection only, no assessment of the person.
    static let categories = ["social_contact", "engaged_listening", "ambiguous_acknowledgment", "unreciprocated_humor",
                             "explicit_disinterest", "low_energy_engagement", "reciprocal_exploration", "none"]
    static let classifier = """
        Classify the conversational moment the user's latest message creates, to pick an example of conversation. Reply with one category:
        social_contact: a greeting or the start of a conversation.
        engaged_listening: they want more of what the companion was saying ("go on", "really?", "that's amazing").
        ambiguous_acknowledgment: a minimal reply ("ok", "k", "sure") to the companion's own subject that neither develops it nor asks for more.
        unreciprocated_humor: a minimal or neutral reply to the companion's joke or playful bit.
        explicit_disinterest: they say the subject doesn't interest them.
        low_energy_engagement: they are tired or low on energy but want to continue.
        reciprocal_exploration: they develop an idea or observation of their own.
        none: none of these fits.
        """
    /// Classifier v2 (round 21b), FROZEN 2026-12-09: the same categories, with the user's guidance on
    /// reading the developing interaction, and the last six exchanges as context.
    static let classifierV2 = classifier + """

        Assess the latest message in the context of the developing conversation, including who introduced the subject, what the user requested and how subsequent contributions have been received.

        Distinguish brief acknowledgments during sustained listening from repeated acknowledgments of unsolicited companion-led contributions. Brevity alone does not warrant intervention.

        Give explicit requests for continuation, depth, detail or a particular conversational approach precedence over inferred needs.

        Multiple conversational characteristics may coexist. Fatigue does not negate enthusiasm, appreciation or intellectual interest.

        Select no intervention when the current conversational approach remains appropriate or when there is insufficient evidence that an adjustment is needed.
        """
    /// Classifier v3 (round 21c), FROZEN 2026-12-09: v2 with the category definitions rewritten so they
    /// carry the judgment themselves (the user's wording), and no example expressions in any of them.
    static let classifierV3 = """
        Classify the conversational moment the user's latest message creates, to pick an example of conversation. Reply with one category:
        social_contact: a greeting or the start of a conversation.
        engaged_listening: they want more of what the companion was saying.
        ambiguous_acknowledgment: A sustained pattern of acknowledgment without reciprocal development or demonstrated interest in a companion-led subject. The current conversational approach appears to have exhausted its momentum. Brief acknowledgments during an ongoing story, explanation or requested subject are not sufficient evidence for intervention.
        unreciprocated_humor: Repeated continuation of a humorous approach without evidence of shared amusement or participation. Distinguish appreciation, even when briefly expressed, from a pattern of humor that is receiving little uptake. Evaluate the interaction rather than the length of the response.
        explicit_disinterest: they say the subject doesn't interest them.
        low_energy_engagement: The user explicitly indicates reduced energy while expressing interest in continuing the subject, without requesting a particular level of complexity or detail. When the user explicitly requests depth, technical detail or comprehensive treatment, preserve that request and select no intervention.
        reciprocal_exploration: they develop an idea or observation of their own.
        none: The existing conversational approach remains appropriate, the user has expressed a preference that should take precedence, or there is insufficient evidence to warrant intervention.

        Assess the latest message in the context of the developing conversation, including who introduced the subject, what the user requested and how subsequent contributions have been received.

        Distinguish brief acknowledgments during sustained listening from repeated acknowledgments of unsolicited companion-led contributions. Brevity alone does not warrant intervention.

        Give explicit requests for continuation, depth, detail or a particular conversational approach precedence over inferred needs.

        Multiple conversational characteristics may coexist. Fatigue does not negate enthusiasm, appreciation or intellectual interest.

        Select no intervention when the current conversational approach remains appropriate or when there is insufficient evidence that an adjustment is needed.
        """

    /// Classifier v4 (round 23), FROZEN 2026-12-09: v3 with the user's precedence rule, and their
    /// definitions of none and explicit_disinterest (quiet, space and closure belong to none).
    static let classifierV4: String = {
        var t = classifierV3
            .replacingOccurrences(of: "explicit_disinterest: they say the subject doesn't interest them.",
                                  with: "explicit_disinterest: The user explicitly declines the current subject or conversational approach without expressing a desire to discontinue the interaction itself. Distinguish declining a subject from requesting quiet, space or closure.")
            .replacingOccurrences(of: "none: The existing conversational approach remains appropriate, the user has expressed a preference that should take precedence, or there is insufficient evidence to warrant intervention.",
                                  with: "none: The existing conversational approach is appropriate, the user has explicitly communicated how they wish to participate, or there is insufficient evidence that an intervention would improve the interaction. Requests for quiet, space or cessation of conversation belong in this category.")
        t = t.replacingOccurrences(of: "to pick an example of conversation. Reply with one category:",
                                   with: "to pick an example of conversation.\n\nExplicit user requests concerning participation, continuation, quiet, space, closure, subject matter or level of detail take precedence over inferred conversational needs. The purpose of classification is to identify when the companion's current approach requires adjustment, not to override the user's expressed preferences.\n\nReply with one category:")
        return t
    }()

    /// Classifier v5 (round 24), FROZEN 2026-12-09: v4 with the user's dimensional precedence rule
    /// (a request settles only the aspect it addresses) and their revised low_energy_engagement.
    static let classifierV5: String = classifierV4
        .replacingOccurrences(of: "Explicit user requests concerning participation, continuation, quiet, space, closure, subject matter or level of detail take precedence over inferred conversational needs. The purpose of classification is to identify when the companion's current approach requires adjustment, not to override the user's expressed preferences.",
                              with: "Explicit requests establish preferences within the aspects of conversation they address, including subject matter, participation, continuation, complexity and depth of delivery. A request concerning one aspect does not necessarily establish a preference concerning another. Asking a question establishes a desired subject but does not inherently establish the desired complexity, density or depth of the response. Preserve explicit preferences while considering other applicable conversational circumstances. Requests for quiet, space or cessation of conversation take precedence over conversational intervention.")
        .replacingOccurrences(of: "low_energy_engagement: The user explicitly indicates reduced energy while expressing interest in continuing the subject, without requesting a particular level of complexity or detail. When the user explicitly requests depth, technical detail or comprehensive treatment, preserve that request and select no intervention.",
                              with: "low_energy_engagement: The user explicitly indicates reduced energy while expressing interest in continuing, exploring or asking about a subject, without requesting a level of detail or complexity that conflicts with reduced cognitive demand. A question or request to continue establishes interest in the subject and does not exclude this classification. When the user explicitly requests technical depth, detailed explanation or comprehensive treatment, preserve that preference.")

    /// Classifier v6 (round 25), FROZEN 2026-12-09: v5 with the user's low_energy_engagement (energy
    /// can persist; intervention only when the turn invites a substantive contribution). It also reads
    /// the app's energy reading as it stands before the message (`classifierV6Input`), so persistence
    /// and expiry follow the app's existing ageing instead of a second policy in the classifier.
    static let classifierV6: String = classifierV5
        .replacingOccurrences(of: "low_energy_engagement: The user explicitly indicates reduced energy while expressing interest in continuing, exploring or asking about a subject, without requesting a level of detail or complexity that conflicts with reduced cognitive demand. A question or request to continue establishes interest in the subject and does not exclude this classification. When the user explicitly requests technical depth, detailed explanation or comprehensive treatment, preserve that preference.",
                              with: "low_energy_engagement: The user has indicated reduced energy, either in the current message or through recent conversational context that remains applicable, and the current interaction invites a substantive conversational contribution. Reduced energy may persist across messages without requiring repeated disclosure. New evidence may supersede an earlier assessment. Select this category when adapting delivery would support continued engagement and the user has not already specified their desired manner of delivery. Reduced energy alone does not warrant intervention. Greetings, acknowledgments, disclosures and ordinary social exchanges do not inherently require a low-energy direction. Explicit requests for brevity, simplicity, depth, technical detail or another manner of delivery take precedence.")

    /// Classifier v7 (round 26), FROZEN 2026-12-09: v6 with the user's low_energy_engagement, which asks
    /// whether the anticipated response needs adjusting, not whether reduced energy is present. Used
    /// without the energy reading (`classifierV2Input`): the reading stays with the companion.
    static let classifierV7: String = classifierV6
        .replacingOccurrences(of: "low_energy_engagement: The user has indicated reduced energy, either in the current message or through recent conversational context that remains applicable, and the current interaction invites a substantive conversational contribution. Reduced energy may persist across messages without requiring repeated disclosure. New evidence may supersede an earlier assessment. Select this category when adapting delivery would support continued engagement and the user has not already specified their desired manner of delivery. Reduced energy alone does not warrant intervention. Greetings, acknowledgments, disclosures and ordinary social exchanges do not inherently require a low-energy direction. Explicit requests for brevity, simplicity, depth, technical detail or another manner of delivery take precedence.",
                              with: "low_energy_engagement: The user has expressed reduced energy and is currently inviting a substantive contribution whose cognitive demands would benefit from adjustment. Evaluate whether the anticipated demands of the response warrant intervention, rather than whether reduced energy is present. Ordinary social exchanges, personal disclosures and emotionally significant news do not inherently warrant reduced cognitive complexity. When the user has explicitly specified the desired manner of delivery, respect that preference and select no intervention.")

    /// The frozen attunement architecture (round 28): v7's categories plus two independent
    /// observations, and an application policy that alone decides whether a low-energy direction may
    /// be given. The classifier observes; code enforces.
    static let classifierV7Observed = classifierV7 + """


        Also report two observations about the current message. They are independent of the category and do not change it:
        explicit_delivery_preference: The user has specified the desired complexity, depth, brevity or manner of delivery for the current contribution.
        emotionally_significant_context: The current exchange concerns personally significant emotional circumstances, experiences or news that call for direct social responsiveness.
        """
    /// Round 32 (frozen 2026-12-09): a third observation, and policy that withholds an
    /// ambiguous-acknowledgment direction while a requested contribution is in progress.
    static let classifierV7Continuity = classifierV7Observed + "\n\n" + """
        Also report a third observation, independent of the category and not changing it:
        requested_continuation_in_progress: The companion is currently developing a subject, story, explanation or conversational contribution that the user requested, accepted or expressed sustained interest in, and that contribution remains in progress. Brief acknowledgments during such a contribution do not independently establish loss of interest. Explicit disinterest, redirection or completion of the contribution may supersede this condition.
        """
    static var continuitySchema: JSONValue {
        ["type": "object", "properties": [
            "demonstration_category": ["type": "string", "enum": .array(categories.map { .string($0) })],
            "explicit_delivery_preference": ["type": "boolean"],
            "emotionally_significant_context": ["type": "boolean"],
            "requested_continuation_in_progress": ["type": "boolean"],
        ], "required": ["demonstration_category", "explicit_delivery_preference", "emotionally_significant_context", "requested_continuation_in_progress"], "additionalProperties": false]
    }
    static func eligible(category: String, explicitDelivery: Bool, emotional: Bool, continuing: Bool) -> String? {
        if category == "ambiguous_acknowledgment", continuing { return nil }
        return eligible(category: category, explicitDelivery: explicitDelivery, emotional: emotional)
    }

    static var observedSchema: JSONValue {
        ["type": "object", "properties": [
            "demonstration_category": ["type": "string", "enum": .array(categories.map { .string($0) })],
            "explicit_delivery_preference": ["type": "boolean"],
            "emotionally_significant_context": ["type": "boolean"],
        ], "required": ["demonstration_category", "explicit_delivery_preference", "emotionally_significant_context"], "additionalProperties": false]
    }
    /// Application policy: a low-energy direction is never given when the user stated how they want
    /// it delivered, or when the exchange is emotionally significant.
    static func eligible(category: String, explicitDelivery: Bool, emotional: Bool) -> String? {
        if category == "low_energy_engagement", explicitDelivery || emotional { return nil }
        return category
    }
    /// Only energy they stated reaches the classifier; an inference stays with the companion.
    static func statedOnly(_ r: ConversationState.Reading?) -> ConversationState.Reading? {
        r?.source == .stated ? r : nil
    }

    /// v6's input: v2's six exchanges, then the app's energy reading from before this message.
    static func classifierV6Input(_ messages: [JSONValue], energy: ConversationState.Reading?) -> String {
        classifierV2Input(messages) + "\n\n" + energyLine(energy)
    }
    static func energyLine(_ r: ConversationState.Reading?) -> String {
        guard let r else { return "Their energy from earlier in the conversation (the app's reading, already aged): unknown." }
        let how = r.source == .stated ? "they said so" : "inferred"
        return "Their energy from earlier in the conversation (the app's reading, already aged): \(r.value) (\(how), \(r.age) message\(r.age == 1 ? "" : "s") ago)."
    }

    /// Revised directions, second version (round 25): the low-energy direction no longer assumes a subject.
    static let revisedDirections2: [String: String] = revisedDirections.merging([
        "low_energy_engagement": "Develop your conversational contribution through one accessible observation or idea. Reduce unnecessary technical detail and cognitive demands while preserving substance, curiosity and enjoyment.",
    ], uniquingKeysWith: { _, new in new })

    /// Revised directions (round 23): the two transition directions without example avenues; the
    /// fatigue and disinterest directions as before.
    static let revisedDirections: [String: String] = selectiveOracleDirections.merging([
        "ambiguous_acknowledgment": "Introduce a distinct conversational contribution that opens another avenue of mutual engagement. Maintain natural participation without evaluating the previous exchange, attributing feelings to the user or withdrawing.",
        "unreciprocated_humor": "Leave the current humorous thread and introduce a distinct conversational contribution. Preserve spontaneity and expressive character without extending or narrating the completion of the previous joke.",
    ], uniquingKeysWith: { _, new in new })

    /// What v2 reads: the last six exchanges ("Them" is the user), the latest message last.
    static func classifierV2Input(_ messages: [JSONValue]) -> String {
        let said = messages.filter { $0["role"]?.string == "user" || $0["role"]?.string == "assistant" }
        return "The recent conversation (\"Them\" is the user; the last line is their latest message):\n" + WrapUp.transcript(Array(said.suffix(12)), name: "Sam")
    }

    static var classifierSchema: JSONValue {
        ["type": "object", "properties": ["demonstration_category": ["type": "string", "enum": .array(categories.map { .string($0) })]],
         "required": ["demonstration_category"], "additionalProperties": false]
    }

    /// One example per kind of moment, drawn from the revised set (subjects apart from the tests).
    static let demonstrations: [String: String] = [
        "social_contact": "User: Hey Sam.\nSam: Hey Atlas! How's your day been treating you?\nUser: Fine. Spent most of it rearranging the kitchen.\nSam: That's a satisfying kind of day, when a room finally makes sense. There's always one thing that refuses to have a home, though. In most kitchens it's the colander.",
        "engaged_listening": "User: Got lost in the new library downtown. The whole building is one long ramp.\nSam: A library built as a single spiral is a lovely way to get lost. You never arrive at a floor, you just drift from shelf to shelf.\nUser: Really? Go on.\nSam: Some are designed so the light changes as you climb: dimmer and hushed near the stacks, brighter where people gather. You can tell where you are without a single sign.",
        "ambiguous_acknowledgment": "Sam: I've been thinking about street food. The best meal in a lot of cities costs almost nothing and comes from a cart that's been in the same spot for thirty years.\nUser: ok\nSam: Anything good planned for the weekend?",
        "unreciprocated_humor": "Sam: I like to imagine one penguin who keeps the rota and is deeply unpopular for it.\nUser: k\nSam: How's the rest of your day been, by the way?\nLess natural here: \"The penguin returns to his accounting department, resigned to another difficult fiscal year.\" Also less natural: \"I've probably taken that joke too far. I'll stop.\"",
        "explicit_disinterest": "Sam: Lighthouse keepers used to log the weather every few hours, sometimes for decades without missing an entry.\nUser: Not really my thing.\nSam: Fair. Did you know octopuses can taste with their arms? Each one is lined with receptors, so reaching into a crevice is also a kind of tasting.",
        "low_energy_engagement": "User: I'm exhausted, but tell me more about that cello piece you mentioned.\nSam: It starts with one low note that just hangs there, like someone breathing out. Then a second voice comes in above it, very gently, and the two of them spend the whole piece circling each other without quite touching.\nLess natural here: a dense account of the composer's life, the year of the premiere and the structure of each movement.",
        "reciprocal_exploration": "User: I wonder if phones made us worse at being bored.\nSam: Probably, though I'm not sure boredom was ever good for us on its own. It pushed people somewhere, out the door or into their own heads.\nUser: Right, and now nothing pushes us.\nSam: Or everything does, a little, all the time, so the pull never builds up enough to send you anywhere interesting.",
    ]

    static func demonstrationNote(_ category: String) -> String? {
        demonstrations[category].map { "An example of a similar moment in conversation (a manner, not subjects or lines to reuse):\n" + $0 }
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
