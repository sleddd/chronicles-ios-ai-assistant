import Foundation
import SmithCore
import AVFoundation

// Text in and out of speech, and the list of voices: nothing here touches the
// microphone, the speaker or VoiceIO's state.
extension VoiceIO {
    static func join(_ a: String, _ b: String) -> String {
        let a = a.trimmingCharacters(in: .whitespaces), b = b.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    /// Splits text into sentences (and lines), keeping each sentence's punctuation.
    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { sub, _, _, _ in
            if let t = sub?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { out.append(t) }
        }
        return out.isEmpty ? [text] : out
    }

    /// Emotes in asterisks → ElevenLabs audio tags, which the v4 models perform:
    /// *laughs* → [laughs], *sighs* → [sighs], *warmly* → [warmly]. A look or a gesture
    /// becomes how to say it (*grins* → [playfully]); one that can't be heard is dropped.
    static func withAudioTags(_ s: String) -> String {
        let delivery: [String: String] = [
            "smiles": "warmly", "smiling": "warmly", "grins": "playfully", "grinning": "playfully",
            "beams": "happily", "beaming": "happily", "laughs softly": "chuckles", "laughing": "laughs",
            "giggles": "giggles", "winces": "wincing", "rolls eyes": "playfully exasperated",
            "smirks": "wryly", "winks": "playfully", "shrugs": "lightly", "whispering": "whispers",
            "pauses": "short pause", "pause": "short pause", "nods": "", "leans in": "", "raises an eyebrow": "wryly",
        ]
        var out = ""
        // **bold** is emphasis, not an emote: its words are said; so is *emphasis* in single asterisks
        let s = Asterisks.map(s.replacingOccurrences(of: "**", with: ""), cue: { "*\($0)*" }, emphasis: { $0 })
        var rest = Substring(s)
        while let r = rest.range(of: #"\*[^*\n]{1,40}\*"#, options: .regularExpression) {
            out += rest[..<r.lowerBound]
            let cue = rest[r].dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
            let tag = delivery[cue] ?? cue
            // Only words make a tag (nothing that could be read out as something else)
            if !tag.isEmpty, tag.range(of: #"^[a-z][a-z ,'-]{2,38}$"#, options: .regularExpression) != nil { out += "[\(tag)] " }
            rest = rest[r.upperBound...]
        }
        return (out + rest).replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
    }

    static func speakable(_ s: String) -> String {
        // **bold** keeps its words; an *emote* is on one line (two "* " bullets are not one)
        var t = s.replacingOccurrences(of: "**", with: "")
        // A voice cue is left out; emphasis keeps its words
        t = Asterisks.map(t, cue: { _ in "" }, emphasis: { $0 })
        t = t.replacingOccurrences(of: #"[#*_`>]"#, with: "", options: .regularExpression)
        t = t.unicodeScalars.filter { !$0.properties.isEmojiPresentation }.map(String.init).joined()
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What to show when speech-to-text keeps failing: where to look, and Apple's own words.
    static func explain(_ f: Failure) -> String {
        #if os(iOS)
        let where_ = "Check that Dictation is on (Settings → General → Keyboard → Enable Dictation) and that Smith is allowed Speech Recognition (Settings → Privacy & Security)."
        #else
        let where_ = "Check that Dictation is on (System Settings → Keyboard → Dictation) and that Smith is allowed Speech Recognition (System Settings → Privacy & Security)."
        #endif
        return "Smith couldn't turn your speech into text. \(where_) Apple said: \(f.text) (\(f.code))"
    }

    #if os(iOS)
    static let noSoundMessage = "Smith didn't pick up any sound from the microphone. Check that Smith is allowed the Microphone (Settings → Privacy & Security) and that nothing is covering it."
    #else
    static let noSoundMessage = "Smith didn't pick up any sound from the microphone. Check that Smith is allowed the Microphone and the right input is chosen and not muted (System Settings → Sound → Input)."
    #endif

    /// Premium, then Enhanced, then any voice in the current language.
    static func bestDefaultVoice() -> AVSpeechSynthesisVoice? {
        let lang = AVSpeechSynthesisVoice.currentLanguageCode()
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == lang }
        return voices.first { $0.quality == .premium } ?? voices.first { $0.quality == .enhanced } ?? AVSpeechSynthesisVoice(language: lang)
    }

    /// Listing and sorting every installed voice is slow, and Settings asks on every
    /// redraw: the list is kept for a minute (long enough to type, short enough to
    /// notice a voice downloaded in System Settings).
    static var choosableVoices: [AVSpeechSynthesisVoice] {
        if let c = voiceCache, Date().timeIntervalSince(c.at) < 60 { return c.voices }
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(String(AVSpeechSynthesisVoice.currentLanguageCode().prefix(2))) }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
        voiceCache = (Date(), voices)
        return voices
    }
    private static var voiceCache: (at: Date, voices: [AVSpeechSynthesisVoice])?
}

extension AVSpeechSynthesisVoiceQuality {
    var label: String { switch self { case .premium: "Premium"; case .enhanced: "Enhanced"; default: "Default" } }
}
