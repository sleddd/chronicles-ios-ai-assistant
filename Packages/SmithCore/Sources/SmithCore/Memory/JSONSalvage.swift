import Foundation

/// Reading a model's JSON answer that didn't arrive as plain, whole JSON: wrapped in a sentence or
/// a code fence, or cut off at its length part-way through a list.
public enum JSONSalvage {
    /// The answer as JSON: as it is, or found inside other text. nil when neither parses.
    public static func whole(_ text: String) -> JSONValue? {
        if let plain = try? JSONValue.parse(Data(text.utf8)) { return plain }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        return try? JSONValue.parse(Data(text[start...end].utf8))
    }

    /// From an answer cut off part-way through the list under `listKey`: the objects of that list
    /// that arrived whole. nil when not even the start of the list arrived.
    public static func objects(in text: String, listKey: String) -> [JSONValue]? {
        guard let key = text.range(of: "\"\(listKey)\""), let listStart = text[key.upperBound...].firstIndex(of: "[") else { return nil }
        var objects: [JSONValue] = []
        var depth = 0, inString = false, escaped = false
        var objectStart: String.Index?
        var position = text.index(after: listStart)
        while position < text.endIndex {
            let character = text[position]
            if inString {
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                if depth == 0 { objectStart = position }
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0, let start = objectStart, let object = try? JSONValue.parse(Data(text[start...position].utf8)) {
                    objects.append(object)
                    objectStart = nil
                }
            } else if character == "]", depth == 0 {
                break
            }
            position = text.index(after: position)
        }
        return objects
    }
}
