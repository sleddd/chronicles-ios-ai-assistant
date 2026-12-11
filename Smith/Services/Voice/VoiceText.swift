import Foundation
import SmithCore
import AVFoundation

// Text in and out of speech, and the list of voices: nothing here touches the
// microphone, the speaker or VoiceIO's state.
extension VoiceIO {
    static func join(_ first: String, _ second: String) -> String {
        let first = first.trimmingCharacters(in: .whitespaces), second = second.trimmingCharacters(in: .whitespaces)
        if first.isEmpty { return second }
        if second.isEmpty { return first }
        return first + " " + second
    }

    /// Splits text into sentences (and lines), keeping each sentence's punctuation.
    static func sentences(_ text: String) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { sentence, _, _, _ in
            if let trimmed = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty { sentences.append(trimmed) }
        }
        return sentences.isEmpty ? [text] : sentences
    }

    /// Emotes in asterisks → ElevenLabs audio tags, which the v4 models perform:
    /// *laughs* → [laughs], *sighs* → [sighs], *warmly* → [warmly]. A look or a gesture
    /// becomes how to say it (*grins* → [playfully]); one that can't be heard is dropped. With a
    /// voice selected, its manner refines the tag (Wry's laugh is [chuckles softly]), and the
    /// engine's reaction can rule laughter out (`NonverbalSpeech`).
    static func withAudioTags(_ reply: String, voice nonverbalVoice: NonverbalVoice = .unstyled) -> String {
        NonverbalSpeech.elevenLabsText(reply, voice: nonverbalVoice)
    }

    /// What a voice reads aloud: Markdown, links' addresses, list marks and emoji left out. Voice
    /// cues go through the Apple adapter, which can't laugh or sigh: they are left out, and only a
    /// pause mid-sentence may become a comma. (Text already tagged for ElevenLabs has no cues left
    /// and keeps its tags.)
    static func speakable(_ reply: String, voice nonverbalVoice: NonverbalVoice = .unstyled) -> String {
        // **bold** keeps its words and emphasis keeps its words; an *emote* is on one line (two "* " bullets are not one)
        var spoken = NonverbalSpeech.appleText(reply, voice: nonverbalVoice)
        // A link is read as its words, never its address; list marks and dividers aren't read
        spoken = spoken.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        spoken = spoken.replacingOccurrences(of: #"(?m)^\s*(?:[-+•]|\d{1,4}[.)])\s+"#, with: "", options: .regularExpression)
        spoken = spoken.replacingOccurrences(of: #"(?m)^\s*(?:-{3,}|\*{3,}|_{3,})\s*$"#, with: "", options: .regularExpression)
        spoken = spoken.replacingOccurrences(of: #"[#*_`>]"#, with: "", options: .regularExpression)
        spoken = spoken.unicodeScalars.filter { scalar in !scalar.properties.isEmojiPresentation }.map(String.init).joined()
        return spoken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What to show when speech-to-text keeps failing: where to look, and Apple's own words.
    static func explain(_ failure: Failure) -> String {
        #if os(iOS)
        let whereToLook = "Check that Dictation is on (Settings → General → Keyboard → Enable Dictation) and that Smith is allowed Speech Recognition (Settings → Privacy & Security)."
        #else
        let whereToLook = "Check that Dictation is on (System Settings → Keyboard → Dictation) and that Smith is allowed Speech Recognition (System Settings → Privacy & Security)."
        #endif
        return "Smith couldn't turn your speech into text. \(whereToLook) Apple said: \(failure.text) (\(failure.code))"
    }

    #if os(iOS)
    static let noSoundMessage = "Smith didn't pick up any sound from the microphone. Check that Smith is allowed the Microphone (Settings → Privacy & Security) and that nothing is covering it."
    #else
    static let noSoundMessage = "Smith didn't pick up any sound from the microphone. Check that Smith is allowed the Microphone and the right input is chosen and not muted (System Settings → Sound → Input)."
    #endif

    /// Premium, then Enhanced, then any voice in the current language.
    static func bestDefaultVoice() -> AVSpeechSynthesisVoice? {
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
        return voices.first { $0.quality == .premium } ?? voices.first { $0.quality == .enhanced } ?? AVSpeechSynthesisVoice(language: language)
    }

    /// Listing and sorting every installed voice is slow, and Settings asks on every
    /// redraw: the list is kept for a minute (long enough to type, short enough to
    /// notice a voice downloaded in System Settings).
    static var choosableVoices: [AVSpeechSynthesisVoice] {
        if let cached = voiceCache, Date().timeIntervalSince(cached.listedAt) < 60 { return cached.voices }
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(String(AVSpeechSynthesisVoice.currentLanguageCode().prefix(2))) }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
        voiceCache = (Date(), voices)
        return voices
    }
    private static var voiceCache: (listedAt: Date, voices: [AVSpeechSynthesisVoice])?
}

extension AVSpeechSynthesisVoiceQuality {
    var label: String { switch self { case .premium: "Premium"; case .enhanced: "Enhanced"; default: "Default" } }
}
