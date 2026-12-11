import Foundation

/// The speech adapters: how each speech provider realizes a sentence's events. A provider is only
/// asked for what it can actually do; anything it can't perform is left out rather than spoken
/// as words or presented as working.
public enum NonverbalSpeech {
    /// An event fainter than this is left out of speech: too slight to perform without overdoing it.
    public static let faintestPerformedIntensity = 0.1
    /// A full laugh at or above this strength becomes a hearty one.
    static let heartyLaughIntensity = 0.75

    // MARK: ElevenLabs (v4 models perform bracket audio tags)

    /// A cue as written, in ElevenLabs' tag words: a look or a gesture becomes how to say the words
    /// (*grins* → [playfully]); one that can't be heard is dropped (empty). Cues not listed here go
    /// through as their own words (*sighs happily* → [sighs happily]), which these models accept.
    static let elevenLabsDelivery: [String: String] = [
        "smiles": "warmly", "smiling": "warmly", "grins": "playfully", "grinning": "playfully",
        "beams": "happily", "beaming": "happily", "laughs softly": "chuckles", "laughing": "laughs",
        "giggles": "giggles", "winces": "wincing", "rolls eyes": "playfully exasperated",
        "smirks": "wryly", "winks": "playfully", "shrugs": "lightly", "whispering": "whispers",
        "pauses": "short pause", "pause": "short pause", "nods": "", "leans in": "", "raises an eyebrow": "wryly",
    ]

    /// A voice's manner in ElevenLabs' tag words. Plain verbs with an adverb, the same free-form
    /// shape as the tags above; nothing the models would read out as something else.
    static func elevenLabsWords(for style: NonverbalEvent.Style, intensity: Double) -> String? {
        switch style {
        case .asWritten: nil
        case .fullLaugh: intensity >= heartyLaughIntensity ? "laughs heartily" : "laughs"
        case .shortLaugh: "laughs briefly"
        case .softLaugh: "laughs softly"
        case .restrainedChuckle: "chuckles softly"
        case .easyChuckle, .ordinaryChuckle, .spontaneousChuckle: "chuckles"
        case .briefSigh: "sighs"
        case .expressiveExhale: "exhales sharply"
        case .amusedExhale: "exhales, amused"
        case .quietExhale: "exhales softly"
        case .exasperatedExhale: "exhales, exasperated"
        case .thoughtfulHum: "hums thoughtfully"
        case .conversationalMurmur: "murmurs"
        case .deliberatePause, .wellTimedPause, .briefPause, .expressivePause, .storytellingPause: "short pause"
        case .dramaticPause: "long pause"
        }
    }

    /// The bracket tag for one event, or nil when it has no sound and no delivery (a nod), is
    /// too faint, or its words don't look like a tag.
    public static func elevenLabsTag(for event: NonverbalEvent) -> String? {
        guard event.intensity >= faintestPerformedIntensity else { return nil }
        let words = elevenLabsWords(for: event.style, intensity: event.intensity) ?? elevenLabsDelivery[event.cue] ?? event.cue
        // Only words make a tag (nothing that could be read out as something else)
        guard !words.isEmpty, words.range(of: #"^[a-z][a-z ,'-]{2,38}$"#, options: .regularExpression) != nil else { return nil }
        return "[\(words)]"
    }

    /// The sentence for an ElevenLabs v4 voice: each cue becomes its audio tag where it was
    /// written (*laughs* → [laughs]); emphasis keeps its words.
    public static func elevenLabsText(_ sentence: String, voice: NonverbalVoice = .unstyled) -> String {
        let (text, events) = NonverbalEvents.extract(from: sentence)
        let tags = NonverbalStyle.realize(events, for: voice).compactMap { event in
            elevenLabsTag(for: event).map { tag in (offset: event.offset, insertion: " " + tag + " ") }
        }
        var tagged = inserting(tags, into: text)
        tagged = tagged.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        tagged = tagged.replacingOccurrences(of: #"\] +([.,;:!?…])"#, with: "]$1", options: .regularExpression)
        return tagged.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Apple voices (no laughs, sighs or tones)

    /// The sentence for an Apple voice, which can't laugh, sigh or change its tone on cue: every
    /// event is left out. The one thing it can do honestly is pause: a pause in the middle of a
    /// sentence becomes a comma where the words before it allow one (never at the start or end,
    /// where the sentence break already pauses).
    public static func appleText(_ sentence: String, voice: NonverbalVoice = .unstyled) -> String {
        let (text, events) = NonverbalEvents.extract(from: sentence)
        let commas = NonverbalStyle.realize(events, for: voice).compactMap { event -> (offset: Int, insertion: String)? in
            guard event.kind == .pause, event.position == .middle, event.intensity >= faintestPerformedIntensity,
                  let commaOffset = naturalCommaOffset(before: event.offset, in: text) else { return nil }
            return (commaOffset, ",")
        }
        return inserting(commas, into: text)
    }

    /// Where a comma can go for a pause at `offset`: right after the word before it, when that
    /// word ends in a letter or digit (not after punctuation, which already pauses).
    static func naturalCommaOffset(before offset: Int, in text: String) -> Int? {
        let characters = Array(text)
        var wordEnd = min(offset, characters.count)
        while wordEnd > 0, characters[wordEnd - 1] == " " { wordEnd -= 1 }
        guard wordEnd > 0, characters[wordEnd - 1].isLetter || characters[wordEnd - 1].isNumber else { return nil }
        return wordEnd
    }

    /// The text with each insertion placed at its character offset (in order; offsets are in the
    /// original text).
    static func inserting(_ insertions: [(offset: Int, insertion: String)], into text: String) -> String {
        guard !insertions.isEmpty else { return text }
        var result = ""
        var cursor = text.startIndex
        for placed in insertions.sorted(by: { first, second in first.offset < second.offset }) {
            let insertionIndex = text.index(text.startIndex, offsetBy: max(0, placed.offset), limitedBy: text.endIndex) ?? text.endIndex
            guard insertionIndex >= cursor else { continue }
            result += text[cursor..<insertionIndex]
            result += placed.insertion
            cursor = insertionIndex
        }
        return result + text[cursor...]
    }
}
