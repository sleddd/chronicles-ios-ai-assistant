import Foundation

/// One non-verbal expression that goes with a sentence: a laugh, a sigh, a pause, a smile, a tone
/// of voice. The model writes these as asterisk cues (*laughs*, *warmly*); they are normalized
/// into events so that each output can realize them the way it is able to: a speech provider as
/// an audio instruction (or not at all, when it has no way to perform it), the orb as a face.
/// Three separate decisions meet here: the conversation engine decides whether an expression is
/// appropriate and how strongly (`NonverbalStyle.realize`), the selected linguistic voice decides
/// its manner (`style`), and the adapter decides how the output device performs it.
public struct NonverbalEvent: Codable, Sendable, Equatable {
    /// What the expression is, independent of how any voice or device performs it.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case laugh, chuckle, sigh, exhale, pause, hum, gasp, smile, wink, nod, frown
        /// A way of saying the words (*warmly*, *dryly*, *whispers*): a delivery, not a sound.
        case tone
        /// A movement that makes no sound (*shrugs*, *leans in*).
        case gesture
        /// Any other bodily sound (*yawns*, *coughs*, *clears throat*).
        case sound
    }

    /// The manner a linguistic voice gives the expression. `asWritten` leaves the model's own cue
    /// as it is: used when no voice is selected, and for kinds a voice has no particular manner for.
    public enum Style: String, Codable, Sendable, CaseIterable {
        case asWritten = "as_written"
        case fullLaugh = "full_laugh", shortLaugh = "short_laugh", softLaugh = "soft_laugh"
        case restrainedChuckle = "restrained_chuckle", easyChuckle = "easy_chuckle"
        case ordinaryChuckle = "ordinary_chuckle", spontaneousChuckle = "spontaneous_chuckle"
        case briefSigh = "brief_sigh", expressiveExhale = "expressive_exhale", amusedExhale = "amused_exhale"
        case quietExhale = "quiet_exhale", exasperatedExhale = "exasperated_exhale"
        case thoughtfulHum = "thoughtful_hum", conversationalMurmur = "conversational_murmur"
        case deliberatePause = "deliberate_pause", wellTimedPause = "well_timed_pause", briefPause = "brief_pause"
        case dramaticPause = "dramatic_pause", expressivePause = "expressive_pause", storytellingPause = "storytelling_pause"
    }

    /// Where in the sentence the expression falls, coarsely; `offset` has the exact place.
    public enum Position: String, Codable, Sendable { case start, middle, end }

    public var kind: Kind
    public var style: Style
    /// 0…1: how strongly it is expressed.
    public var intensity: Double
    public var position: Position
    /// The character offset in the sentence's spoken text (the text without its cues) where it happens.
    public var offset: Int
    /// The model's own words for it, lowercased ("laughs softly"): kept so an output that has no
    /// particular manner for the event can still perform what was written.
    public var cue: String

    public init(kind: Kind, style: Style = .asWritten, intensity: Double, position: Position, offset: Int, cue: String) {
        self.kind = kind
        self.style = style
        self.intensity = intensity
        self.position = position
        self.offset = offset
        self.cue = cue
    }

    enum CodingKeys: String, CodingKey {
        case kind = "type", style, intensity, position, offset, cue
    }

    /// Laughter is the one family the engine can rule out for the moment (an earnest moment has none).
    public var isLaughter: Bool { kind == .laugh || kind == .chuckle }
}

/// Turning a sentence's asterisk cues into events.
public enum NonverbalEvents {
    /// How strong a cue is when its words say nothing about strength.
    static let ordinaryCueStrength = 0.6
    /// A cue with a softening word (*laughs softly*, *a small sigh*).
    static let softCueStrength = 0.35
    /// A cue with a strengthening word (*laughs heartily*, *bursts out laughing*).
    static let strongCueStrength = 0.9

    static let softeningWords = ["soft", "quiet", "slight", "little", "brief", "small", "gentl", "under", "faint"]
    static let strengtheningWords = ["heart", "loud", "burst", "big", "hard", "uncontroll", "howl", "full"]

    /// First words of a cue, by the kind of expression they mean. Checked in order; a cue that
    /// matches none is a tone of voice.
    static let kindsByFirstWord: [(NonverbalEvent.Kind, [String])] = [
        (.laugh, ["laugh", "giggl", "snicker"]),
        (.chuckle, ["chuckl"]),
        (.sigh, ["sigh"]),
        (.exhale, ["breath", "exhal"]),
        (.pause, ["pause", "hesitat"]),
        (.hum, ["hum"]),
        (.gasp, ["gasp"]),
        (.smile, ["smil", "grin", "beam", "smirk"]),
        (.wink, ["wink"]),
        (.nod, ["nod"]),
        (.frown, ["frown", "wince"]),
        (.gesture, ["shrug", "lean", "raises", "rolls", "tilts", "stretch", "blink"]),
        (.sound, ["yawn", "cough", "sniff", "groan", "snort", "scoff", "clears"]),
    ]

    /// Punctuation a removed cue may leave a space in front of.
    static let closingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", "…"]

    /// The sentence's words with its cues taken out, and the cues as events in order. Emphasis in
    /// asterisks (*so* good) is part of the sentence and stays as words; **bold** keeps its words.
    /// Intensity here is the cue's own strength and the style is `asWritten`: a voice and the
    /// engine's reaction refine both (`NonverbalStyle.realize`).
    public static func extract(from sentence: String) -> (text: String, events: [NonverbalEvent]) {
        let unbolded = sentence.replacingOccurrences(of: "**", with: "")
        let nsText = unbolded as NSString
        var untidyText = ""
        var cuesFound: [(untidyOffset: Int, cue: String)] = []
        var lastLocation = 0
        for match in Asterisks.pair.matches(in: unbolded, range: NSRange(location: 0, length: nsText.length)) {
            untidyText += nsText.substring(with: NSRange(location: lastLocation, length: match.range.location - lastLocation))
            let inner = nsText.substring(with: match.range(at: 1))
            if Asterisks.isCue(inner) {
                cuesFound.append((untidyText.count, inner.trimmingCharacters(in: .whitespaces).lowercased()))
            } else {
                untidyText += inner
            }
            lastLocation = match.range.location + match.range.length
        }
        untidyText += nsText.substring(from: lastLocation)

        let (text, tidyOffsets) = tidied(untidyText)
        let events = cuesFound.map { found in
            let offset = min(tidyOffsets[found.untidyOffset], text.count)
            return NonverbalEvent(kind: kind(of: found.cue), intensity: strength(of: found.cue),
                                  position: position(of: offset, in: text), offset: offset, cue: found.cue)
        }
        return (text, events)
    }

    /// What a cue's words mean, by its first word.
    static func kind(of cue: String) -> NonverbalEvent.Kind {
        let firstWord = cue.split(whereSeparator: { character in !character.isLetter }).first.map(String.init) ?? ""
        for (kind, starts) in kindsByFirstWord where starts.contains(where: { start in firstWord.hasPrefix(start) }) {
            return kind
        }
        return .tone
    }

    /// The cue's own strength, from a softening or strengthening word in it.
    static func strength(of cue: String) -> Double {
        if strengtheningWords.contains(where: { word in cue.contains(word) }) { return strongCueStrength }
        if softeningWords.contains(where: { word in cue.contains(word) }) { return softCueStrength }
        return ordinaryCueStrength
    }

    /// Start when only spaces come before it, end when only spaces and punctuation follow.
    static func position(of offset: Int, in text: String) -> NonverbalEvent.Position {
        let splitIndex = text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) ?? text.endIndex
        if text[..<splitIndex].allSatisfy(\.isWhitespace) { return .start }
        let after = text[splitIndex...]
        if after.allSatisfy({ character in character.isWhitespace || character.isPunctuation }) { return .end }
        return .middle
    }

    /// Takes out the doubled spaces, leading spaces and spaces before punctuation a removed cue
    /// leaves behind, and maps each offset in the untidy text to the tidy one, so the events still
    /// point at the right place.
    static func tidied(_ untidyText: String) -> (text: String, offsets: [Int]) {
        let characters = Array(untidyText)
        var tidy: [Character] = []
        var offsets = [Int](repeating: 0, count: characters.count + 1)
        for (characterIndex, character) in characters.enumerated() {
            offsets[characterIndex] = tidy.count
            if character == " " || character == "\t" {
                if tidy.last.map(\.isWhitespace) ?? true { continue }
                let nextVisible = characters[(characterIndex + 1)...].first { following in following != " " && following != "\t" }
                if let nextVisible, closingPunctuation.contains(nextVisible) { continue }
                if nextVisible == nil { continue }
            }
            tidy.append(character)
        }
        offsets[characters.count] = tidy.count
        return (String(tidy), offsets)
    }
}
