import Foundation

/// Renders the selected voice as the minimal instructions and examples the model needs: the
/// shared instruction, the voice's anchor and constraints, and its examples resolved against the
/// shared scenarios. When replies are spoken, the vocal and non-verbal guidance follow. Only the
/// selected voice is ever loaded into the model's context. None of it changes from turn to turn,
/// so it stays in the cached part of the system prompt.
public enum LinguisticPrompt {
    static let heading = "## Linguistic identity"
    static let examplesHeading = "### Examples of linguistic articulation"
    static let vocalHeading = "## Vocal articulation"
    static let nonverbalHeading = "## Non-verbal articulation"

    public static func text(library: LinguisticLibrary, profile: LinguisticLibrary.Profile, spoken: Bool) -> String {
        var sections = [
            heading,
            library.sharedInstruction,
            profile.verbal.anchor,
            profile.verbal.constraints,
            examplesHeading,
        ]
        sections += profile.verbal.examples.compactMap { example in render(example, library: library) }
        if spoken {
            sections += [vocalHeading, profile.vocal.guidance, nonverbalHeading, profile.nonverbal.guidance]
        }
        return sections.joined(separator: "\n\n")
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
