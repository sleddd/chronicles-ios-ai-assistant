import Foundation

/// A plain request to see the prompt ("output your prompt", "show me the system prompt",
/// "what are your instructions"). Short messages only, so a conversation that merely mentions
/// prompts is not taken for one.
public enum PromptRequest {
    public static func matches(_ text: String) -> Bool {
        let lowered = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard lowered.count <= 140 else { return false }
        let subject = #"((system|full|whole|entire|current|your|my|the|chat|persona|personality|smith['’]?s?)\s+)*(system\s+)?(prompts?|instructions)"#
        let ask = #"(show|output|ouput|outut|print|display|give|tell|read|repeat|reveal|dump|paste|write out|see|share|send|copy|list|what(['’]s| is| are| were)|let me see|can i see|can i have)"#
        return lowered.range(of: "\\b\(ask)\\b.{0,40}\\b\(subject)\\b", options: .regularExpression) != nil
    }
}

/// Everything the chat sends the model besides the conversation itself, written out for the
/// person who asked to see it: the note that goes with each message first (the time, Sam's
/// current reaction, memory: what changes turn to turn, and what they most want to see), then
/// the system prompt, then every tool as the model sees it (its name, description and inputs).
public enum PromptReadout {
    public static func text(system: String, afterEachMessage: String, tools: [LocalTool], webSearch: Bool) -> String {
        // Everything that goes with a message is part of the system prompt now; a separate
        // section shows only if something still travels outside it
        var sections = afterEachMessage.isEmpty ? ["SYSTEM PROMPT", system] : ["WITH EACH MESSAGE", afterEachMessage, "SYSTEM PROMPT", system]
        let sorted = tools.sorted { $0.name < $1.name }
        sections.append("TOOLS (\(sorted.count + (webSearch ? 1 : 0)))")
        sections += sorted.map(describe)
        if webSearch { sections.append("web_search\nThe AI service's own web search (up to 5 searches a reply); it has no description from Smith.") }
        return sections.joined(separator: "\n\n")
    }

    static func describe(_ tool: LocalTool) -> String {
        var lines = [tool.name, tool.description]
        let properties = tool.inputSchema["properties"]?.object ?? [:]
        let required = Set(tool.inputSchema["required"]?.array?.compactMap(\.string) ?? [])
        if properties.isEmpty {
            lines.append("Inputs: none.")
        } else {
            lines.append("Inputs:")
            for key in properties.keys.sorted() {
                let property = properties[key] ?? .null
                var details = [property["type"]?.string ?? "any"]
                if required.contains(key) { details.append("required") }
                var line = "- \(key) (\(details.joined(separator: ", ")))"
                if let propertyDescription = property["description"]?.string { line += ": \(propertyDescription)" }
                if let options = property["enum"]?.array?.compactMap(\.string), !options.isEmpty {
                    line += " One of: \(options.joined(separator: ", "))."
                }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}
