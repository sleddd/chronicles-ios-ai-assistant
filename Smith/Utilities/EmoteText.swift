import SwiftUI
import SmithCore

/// A reply as it is read on the screen: the voice cues (*laughs*, *dryly*) are for the voice
/// to perform, not words to read, so they are left out of the text.
func emoteText(_ reply: String, emote: Color) -> Text {
    // **bold** keeps its words; a voice cue (*laughs*) is left out; emphasis (*keep*) stays, in italics
    var shownText = reply.replacingOccurrences(of: "**", with: "")
    shownText = Asterisks.map(shownText, cue: { _ in " " }, emphasis: { "\u{1}\($0)\u{2}" })
    shownText = shownText.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
    shownText = shownText.replacingOccurrences(of: #" +([.,;:!?…])"#, with: "$1", options: .regularExpression)
    shownText = shownText.replacingOccurrences(of: #"(?m)^ +"#, with: "", options: .regularExpression)
    shownText = shownText.trimmingCharacters(in: .whitespacesAndNewlines)
    // The emphasized words, marked above, set in italics
    var styledText = Text("")
    for (pieceIndex, piece) in shownText.components(separatedBy: "\u{1}").enumerated() {
        if pieceIndex == 0 { styledText = Text(verbatim: piece); continue }
        let parts = piece.components(separatedBy: "\u{2}")
        let emphasis = Text(verbatim: parts[0]).italic()
        let rest = Text(verbatim: parts.dropFirst().joined(separator: "\u{2}"))
        styledText = Text("\(styledText)\(emphasis)\(rest)")
    }
    return styledText
}
