import Foundation

/// A plain request to see the prompt ("output your prompt", "show me the system prompt",
/// "what are your instructions"). Short messages only, so a conversation that merely mentions
/// prompts is not taken for one.
public enum PromptRequest {
    public static func matches(_ text: String) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count <= 140 else { return false }
        let subject = #"((system|full|whole|entire|current|your|my|the|chat|persona|personality|smith['’]?s?)\s+)*(system\s+)?(prompts?|instructions)"#
        let ask = #"(show|output|ouput|outut|print|display|give|tell|read|repeat|reveal|dump|paste|write out|see|share|send|copy|list|what(['’]s| is| are| were)|let me see|can i see|can i have)"#
        return t.range(of: "\\b\(ask)\\b.{0,40}\\b\(subject)\\b", options: .regularExpression) != nil
    }
}

/// Everything the chat sends the model besides the conversation itself, written out for the
/// person who asked to see it: the system prompt, the note added after each message, and
/// every tool as the model sees it (its name, description and inputs).
public enum PromptReadout {
    public static func text(system: String, afterEachMessage: String, tools: [LocalTool], webSearch: Bool) -> String {
        var out = ["SYSTEM PROMPT", system, "ADDED AFTER EACH MESSAGE", afterEachMessage]
        let sorted = tools.sorted { $0.name < $1.name }
        out.append("TOOLS (\(sorted.count + (webSearch ? 1 : 0)))")
        out += sorted.map(describe)
        if webSearch { out.append("web_search\nThe AI service's own web search (up to 5 searches a reply); it has no description from Smith.") }
        return out.joined(separator: "\n\n")
    }

    static func describe(_ tool: LocalTool) -> String {
        var lines = [tool.name, tool.description]
        let props = tool.inputSchema["properties"]?.object ?? [:]
        let required = Set(tool.inputSchema["required"]?.array?.compactMap(\.string) ?? [])
        if props.isEmpty {
            lines.append("Inputs: none.")
        } else {
            lines.append("Inputs:")
            for key in props.keys.sorted() {
                let p = props[key] ?? .null
                var bits = [p["type"]?.string ?? "any"]
                if required.contains(key) { bits.append("required") }
                var line = "- \(key) (\(bits.joined(separator: ", ")))"
                if let d = p["description"]?.string { line += ": \(d)" }
                if let options = p["enum"]?.array?.compactMap(\.string), !options.isEmpty {
                    line += " One of: \(options.joined(separator: ", "))."
                }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}
