import SwiftUI
import SmithCore

/// A reply as it is read on the screen: its Markdown laid out (lists, headings, quotes, code,
/// bold, emphasis, links), and the voice cues (*laughs*, *dryly*) left out, since they are for the
/// voice to perform, not words to read.
enum EmoteText {
    /// One block of a reply, styled and ready to show.
    enum FormattedBlock {
        case paragraph(AttributedString)
        case heading(level: Int, text: AttributedString)
        case bullet(depth: Int, text: AttributedString)
        case numbered(depth: Int, number: Int, text: AttributedString)
        case quote(AttributedString)
        case code(String)
        case divider
    }

    /// Two or more spaces or tabs in a row.
    private static let repeatedSpaces = try! NSRegularExpression(pattern: #"[ \t]{2,}"#)
    /// Spaces left before punctuation where a cue was taken out.
    private static let spacesBeforePunctuation = try! NSRegularExpression(pattern: #" +([.,;:!?…])"#)
    /// Spaces at the start of a line.
    private static let leadingSpaces = try! NSRegularExpression(pattern: #"(?m)^ +"#)
    /// Stands in for "**" while single asterisks are sorted into cues and emphasis.
    private static let boldMark = "\u{3}"

    /// Each chat line's formatted blocks, with the text they were made from: made again only when
    /// that line's text changes (the reply being written), not on every redraw.
    private static var formattedByLine: [UUID: (text: String, blocks: [FormattedBlock])] = [:]

    /// More lines than a conversation shows: past this the cache starts again.
    private static let maxCachedLines = 400

    /// Locked or cleared: the chat's text leaves memory with the chat.
    static func forgetCachedLines() { formattedByLine = [:] }

    /// The formatted blocks of one chat line, from the cache when its text hasn't changed.
    static func formatted(lineID: UUID, text: String) -> [FormattedBlock] {
        if let cached = formattedByLine[lineID], cached.text == text { return cached.blocks }
        let blocks = formatted(text)
        if formattedByLine.count >= maxCachedLines { formattedByLine = [:] }
        formattedByLine[lineID] = (text, blocks)
        return blocks
    }

    static func formatted(_ reply: String) -> [FormattedBlock] {
        ReplyMarkdown.blocks(reply).compactMap { block in
            switch block {
            case .paragraph(let text): nonEmpty(styled(text)).map(FormattedBlock.paragraph)
            case .heading(let level, let text): nonEmpty(styled(text)).map { styledText in .heading(level: level, text: styledText) }
            case .bullet(let depth, let text): nonEmpty(styled(text)).map { styledText in .bullet(depth: depth, text: styledText) }
            case .numbered(let depth, let number, let text): nonEmpty(styled(text)).map { styledText in .numbered(depth: depth, number: number, text: styledText) }
            case .quote(let text): nonEmpty(styled(text)).map(FormattedBlock.quote)
            case .code(let code): .code(code)
            case .divider: .divider
            }
        }
    }

    /// Marks an emote while the markdown is read, so it can be styled after (private-use characters).
    private static let emoteOpen: Character = "\u{E000}", emoteClose: Character = "\u{E001}"

    /// The text inside one block: an emote (*smiles*, *laughs*) shows in soft italics, asterisks kept
    /// (the owner, 18 December 2026: they were left out, so Sam's emoting never showed); **bold**,
    /// *emphasis*, `code` and [links](…) are styled. The voice still performs emotes as cues.
    static func styled(_ text: String) -> AttributedString {
        var shownText = text.replacingOccurrences(of: "**", with: boldMark)
        // An emote: a voice cue, or anything his face can make ("*shakes head*")
        func emote(_ inner: String) -> String { String(emoteOpen) + inner.trimmingCharacters(in: .whitespaces) + String(emoteClose) }
        shownText = Asterisks.map(shownText, cue: emote,
                                  emphasis: { inner in OrbExpression.fromCue("*" + inner + "*") != nil ? emote(inner) : "*" + inner + "*" })
        shownText = shownText.replacingOccurrences(of: boldMark, with: "**")
        shownText = replacing(repeatedSpaces, in: shownText, with: " ")
        shownText = replacing(spacesBeforePunctuation, in: shownText, with: "$1")
        shownText = replacing(leadingSpaces, in: shownText, with: "")
        shownText = shownText.trimmingCharacters(in: .whitespacesAndNewlines)
        let inlineOnly = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                                  failurePolicy: .returnPartiallyParsedIfPossible)
        var styledText = (try? AttributedString(markdown: shownText, options: inlineOnly)) ?? AttributedString(shownText)
        // Links in the accent colour, so they read as something to tap
        for run in styledText.runs where run.link != nil {
            styledText[run.range].foregroundColor = Theme.teal
        }
        // Emotes: soft italics between their asterisks
        while let open = styledText.characters.firstIndex(of: emoteOpen),
              let close = styledText.characters[open...].firstIndex(of: emoteClose) {
            var emote = AttributedString("*" + String(styledText.characters[styledText.characters.index(after: open)..<close]) + "*")
            emote.inlinePresentationIntent = .emphasized
            emote.foregroundColor = Theme.dim
            styledText.replaceSubrange(open...close, with: emote)
        }
        return styledText
    }

    private static func nonEmpty(_ styledText: AttributedString) -> AttributedString? {
        styledText.characters.isEmpty ? nil : styledText
    }

    private static func replacing(_ expression: NSRegularExpression, in text: String, with template: String) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
