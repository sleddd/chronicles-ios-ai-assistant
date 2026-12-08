import Foundation

/// Authored Markdown for Settings. The card's "Prompt" section is what the model receives,
/// word for word, with {name} replaced by the companion's name.
public struct PersonaCard: Sendable {
    public let markdown: String
    /// The fenced text under "### Prompt", exactly as written.
    let prompt: String

    init(markdown: String) {
        self.markdown = markdown
        var inPrompt = false
        var inFence = false
        var lines: [String] = []
        for line in markdown.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inFence, trimmed.hasPrefix("### ") {
                inPrompt = trimmed == "### Prompt"
                continue
            }
            guard inPrompt else { continue }
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                if !inFence { inPrompt = false }
                continue
            }
            if inFence { lines.append(line) }
        }
        prompt = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The prompt for a companion called `companionName`.
    func prompt(companionName: String) -> String {
        prompt.replacingOccurrences(of: "{name}", with: companionName)
    }
}
