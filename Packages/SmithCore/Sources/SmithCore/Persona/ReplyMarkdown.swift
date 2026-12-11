import Foundation

/// A reply's Markdown, split into the blocks a chat bubble lays out one under another. Only the
/// block structure is read here; the text inside each block is left as Markdown for the screen to
/// style (bold, emphasis, inline code, links). A reply still being written parses as far as it goes.
public enum ReplyMarkdown {
    public enum Block: Equatable, Sendable {
        /// Ordinary text; its single line breaks are kept.
        case paragraph(String)
        /// A "#" heading, level 1 to 6.
        case heading(level: Int, text: String)
        /// A "-", "*", "+" or "•" item; `depth` counts nesting from 0.
        case bullet(depth: Int, text: String)
        /// A "1." or "1)" item, with the number as written.
        case numbered(depth: Int, number: Int, text: String)
        /// A "> " quotation.
        case quote(String)
        /// A fenced ``` block, exactly as written (no styling inside).
        case code(String)
        /// A "---", "***" or "___" line on its own.
        case divider
    }

    /// Spaces of indentation that make one level of nesting in a list.
    static let spacesPerDepth = 2
    /// Deeper lists are shown at this depth.
    static let maxDepth = 3

    public static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraphLines: [String] = []
        var quoteLines: [String] = []
        var codeLines: [String]? = nil

        func endParagraph() {
            if !paragraphLines.isEmpty { blocks.append(.paragraph(paragraphLines.joined(separator: "\n"))) }
            paragraphLines = []
        }
        func endQuote() {
            if !quoteLines.isEmpty { blocks.append(.quote(quoteLines.joined(separator: "\n"))) }
            quoteLines = []
        }

        for rawLine in text.components(separatedBy: "\n") {
            let trimmedLine = rawLine.trimmingCharacters(in: .whitespaces)
            // Inside a code fence everything is kept as written, up to the closing fence
            if var openCode = codeLines {
                if trimmedLine.hasPrefix("```") {
                    blocks.append(.code(openCode.joined(separator: "\n")))
                    codeLines = nil
                } else {
                    openCode.append(rawLine)
                    codeLines = openCode
                }
                continue
            }
            if trimmedLine.hasPrefix("```") { endParagraph(); endQuote(); codeLines = []; continue }
            if trimmedLine.isEmpty { endParagraph(); endQuote(); continue }
            if trimmedLine.hasPrefix(">") {
                endParagraph()
                quoteLines.append(String(trimmedLine.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            endQuote()
            if isDivider(trimmedLine) { endParagraph(); blocks.append(.divider); continue }
            if let heading = heading(trimmedLine) { endParagraph(); blocks.append(heading); continue }
            if let listItem = listItem(rawLine) { endParagraph(); blocks.append(listItem); continue }
            paragraphLines.append(trimmedLine)
        }
        // A reply still being written: an unclosed fence shows what has come so far
        if let openCode = codeLines { blocks.append(.code(openCode.joined(separator: "\n"))) }
        endParagraph()
        endQuote()
        return blocks
    }

    static func isDivider(_ line: String) -> Bool {
        let withoutSpaces = line.replacingOccurrences(of: " ", with: "")
        guard withoutSpaces.count >= 3, let mark = withoutSpaces.first, "-*_".contains(mark) else { return false }
        return withoutSpaces.allSatisfy { $0 == mark }
    }

    static func heading(_ line: String) -> Block? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        let headingText = line.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
        return headingText.isEmpty ? nil : .heading(level: hashes, text: headingText)
    }

    static func listItem(_ rawLine: String) -> Block? {
        let indentation = rawLine.prefix(while: { $0 == " " || $0 == "\t" })
        let indentWidth = indentation.reduce(0) { width, character in width + (character == "\t" ? spacesPerDepth * 2 : 1) }
        let depth = min(maxDepth, indentWidth / spacesPerDepth)
        let rest = rawLine.dropFirst(indentation.count)
        // A bullet: its mark, then a space ("*laughs*" at the start of a line is not a bullet)
        if let mark = rest.first, "-*+•".contains(mark), rest.dropFirst().first == " " {
            let itemText = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
            return itemText.isEmpty ? nil : .bullet(depth: depth, text: itemText)
        }
        // A numbered item: digits, "." or ")", then a space
        let digits = rest.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 4, let number = Int(digits) else { return nil }
        let afterDigits = rest.dropFirst(digits.count)
        guard let closing = afterDigits.first, closing == "." || closing == ")", afterDigits.dropFirst().first == " " else { return nil }
        let itemText = afterDigits.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return itemText.isEmpty ? nil : .numbered(depth: depth, number: number, text: itemText)
    }
}
