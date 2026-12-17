import Foundation

/// Renders the selected voice as one style block in the owner's format (17 December 2026): who
/// to write like, with the shared instruction as its points; then Voice, Tone, Structure and
/// Avoid; how it sounds when spoken; and the voice's examples. Everything the voice says is kept,
/// only arranged this way. Only the selected voice is ever loaded; none of it changes from turn
/// to turn, so it stays in the cached part of the system prompt.
public enum LinguisticPrompt {
    static let heading = "## Voice and style"
    static let examplesHeading = "Examples:"

    public static func text(library: LinguisticLibrary, profile: LinguisticLibrary.Profile, spoken: Bool) -> String {
        // A voice the owner wrote out in full goes as written
        if let written = profile.prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !written.isEmpty { return written }
        let (points, structure) = split(library.sharedInstruction)
        var lines = [heading, "Write in the \(profile.name) voice."]
        lines += points.map { "- " + $0 }
        lines.append("Voice: " + profile.verbal.anchor)
        lines.append("Tone: " + profile.mechanism + ".")
        if !structure.isEmpty { lines.append("Structure: " + structure.joined(separator: " ")) }
        lines.append("Avoid: " + profile.verbal.constraints)
        if spoken {
            lines.append("Spoken: " + profile.vocal.guidance)
            lines.append("Non-verbal: " + profile.nonverbal.guidance)
        }
        let examples = profile.verbal.examples.compactMap { example in render(example, library: library) }
        if !examples.isEmpty { lines.append(examplesHeading + "\n" + examples.joined(separator: "\n\n")) }
        return lines.joined(separator: "\n")
    }

    /// The shared instruction as points, and the sentences about the examples (its Structure).
    /// A sentence that only finishes the one before it ("The voice does not determine these.")
    /// stays with it.
    static func split(_ instruction: String) -> (points: [String], structure: [String]) {
        let sentences = instruction.components(separatedBy: ". ").map { sentence in
            sentence.hasSuffix(".") ? sentence : sentence + "."
        }
        var points: [String] = [], structure: [String] = []
        for sentence in sentences {
            if sentence.lowercased().contains("the examples") { structure.append(sentence); continue }
            if sentence.hasPrefix("The voice does not"), let last = points.popLast() { points.append(last + " " + sentence); continue }
            points.append(sentence)
        }
        return (points, structure)
    }

    /// A one-line reminder of the voice, last in each reply's guidance: in a long conversation the
    /// voice section at the top of the instructions weighs less with every turn.
    public static func reminder(_ profile: LinguisticLibrary.Profile) -> String {
        // The written voice's opening description, else the first sentence of its anchor
        let written = profile.prompt?.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { line in !line.isEmpty && !line.hasPrefix("#") }
        let description = written ?? (profile.verbal.anchor.components(separatedBy: ". ").first.map { $0.hasSuffix(".") ? $0 : $0 + "." } ?? "")
        return "Voice for this reply: stay in the \(profile.name) voice. \(description)"
    }

    /// One example with its situation: what the reply was doing, what the person said, the reply.
    /// An example whose situation isn't in the library is left out rather than shown without it.
    static func render(_ example: LinguisticLibrary.Example, library: LinguisticLibrary) -> String? {
        guard let scenario = library.scenario(id: example.scenarioID) else { return nil }
        return """
            Context: \(scenario.intent)
            User: \(scenario.user)
            Response: \(example.response)
            """
    }
}
