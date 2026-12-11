import SwiftUI
import SmithCore

/// A reply as it is read on the screen: the voice cues (*laughs*, *dryly*) are for the voice
/// to perform, not words to read, so they are left out of the text.
enum EmoteText {
    /// Two or more spaces or tabs in a row.
    private static let repeatedSpaces = try! NSRegularExpression(pattern: #"[ \t]{2,}"#)
    /// Spaces left before punctuation where a cue was taken out.
    private static let spacesBeforePunctuation = try! NSRegularExpression(pattern: #" +([.,;:!?…])"#)
    /// Spaces at the start of a line.
    private static let leadingSpaces = try! NSRegularExpression(pattern: #"(?m)^ +"#)
    /// Marks put around emphasized words while the text is cleaned, then set in italics.
    private static let emphasisStart = "\u{1}", emphasisEnd = "\u{2}"

    /// Each chat line's styled text, with the text it was made from: made again only when
    /// that line's text changes (the reply being written), not on every redraw.
    private static var styledByLine: [UUID: (text: String, styled: AttributedString)] = [:]

    /// More lines than a conversation shows: past this the cache starts again.
    private static let maxCachedLines = 400

    /// Locked or cleared: the chat's text leaves memory with the chat.
    static func forgetCachedLines() { styledByLine = [:] }

    /// The styled text of one chat line, from the cache when its text hasn't changed.
    static func styled(lineID: UUID, text: String) -> AttributedString {
        if let cached = styledByLine[lineID], cached.text == text { return cached.styled }
        let styled = styled(text)
        if styledByLine.count >= maxCachedLines { styledByLine = [:] }
        styledByLine[lineID] = (text, styled)
        return styled
    }

    /// **bold** keeps its words; a voice cue (*laughs*) is left out; emphasis (*keep*) stays, in italics.
    static func styled(_ reply: String) -> AttributedString {
        var shownText = reply.replacingOccurrences(of: "**", with: "")
        shownText = Asterisks.map(shownText, cue: { _ in " " }, emphasis: { emphasized in emphasisStart + emphasized + emphasisEnd })
        shownText = replacing(repeatedSpaces, in: shownText, with: " ")
        shownText = replacing(spacesBeforePunctuation, in: shownText, with: "$1")
        shownText = replacing(leadingSpaces, in: shownText, with: "")
        shownText = shownText.trimmingCharacters(in: .whitespacesAndNewlines)
        // The emphasized words, marked above, set in italics
        var styledText = AttributedString()
        for (pieceIndex, piece) in shownText.components(separatedBy: emphasisStart).enumerated() {
            if pieceIndex == 0 { styledText = AttributedString(piece); continue }
            let parts = piece.components(separatedBy: emphasisEnd)
            var emphasis = AttributedString(parts[0])
            emphasis.inlinePresentationIntent = .emphasized
            styledText += emphasis
            styledText += AttributedString(parts.dropFirst().joined(separator: emphasisEnd))
        }
        return styledText
    }

    private static func replacing(_ expression: NSRegularExpression, in text: String, with template: String) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
