import Foundation

/// The system prompt's line about the voice, for replies read aloud: facts about what the voice
/// can do, nothing about what to say or how to sound.
public enum VoiceLines {
    /// Replies read aloud by a voice that performs cues.
    public static let cues = """
        Replies are shown and read aloud. For voice cues, put one asterisk on each side of a cue word such as laughs, warmly, or whispers. Ellipses pause and CAPITALS add emphasis. Emoji and markdown are silent.
        """

    /// Replies read aloud by a voice that performs no cues.
    public static let plainSpeech = """
        Replies appear on screen and are read aloud. Emoji, markdown, and asterisk cues are silent.
        """
}
