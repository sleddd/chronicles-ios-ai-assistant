import Foundation

/// The orb adapter: the same events that shape his voice show on his face, without needing a
/// human face to show them.
extension OrbExpression {
    /// An event fainter than this doesn't show on the orb: a face for a barely-there chuckle
    /// would overstate it.
    public static let faintestShownIntensity = 0.15

    /// The face for one event, if it has one. A sigh or an exhale has none: it can be relief,
    /// contentment or weariness, and guessing the wrong face is worse than showing none. Pauses,
    /// hums, gestures and other sounds have no face either.
    public static func face(for event: NonverbalEvent) -> OrbExpression? {
        guard event.intensity >= faintestShownIntensity else { return nil }
        switch event.kind {
        case .laugh, .chuckle: return .laugh
        case .smile: return .smile
        case .wink: return .wink
        case .nod: return .nod
        case .frown: return .frown
        case .gasp: return .surprised
        // A warm tone of voice reads as a smile (as *warmly* always has)
        case .tone: return event.cue.hasPrefix("warm") ? .smile : nil
        case .sigh, .exhale, .pause, .hum, .gesture, .sound: return nil
        }
    }

    /// The face for a sentence as it is presented: from its first event that has one, as this
    /// voice expresses it in this moment (laughter the engine ruled out shows no laugh). A
    /// sentence with no cues at all falls back to the older readings: a face word in asterisks
    /// that isn't a voice cue (*shakes head*), then a plain yes or no to start.
    public static func forPresented(_ sentence: String, voice: NonverbalVoice) -> OrbExpression? {
        let extracted = NonverbalEvents.extract(from: sentence)
        if extracted.events.isEmpty { return fromCue(sentence) ?? fromWords(sentence) }
        let realizedEvents = NonverbalStyle.realize(extracted.events, for: voice)
        // The yes or no is read from the words alone ("*laughs* No." still shakes the head)
        return realizedEvents.lazy.compactMap(face(for:)).first ?? fromWords(extracted.text)
    }
}
