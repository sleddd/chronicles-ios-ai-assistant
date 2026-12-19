import Foundation

/// Who is expressing a sentence's events: the selected linguistic voice (its manner) and the
/// conversation engine's reaction for this moment (whether an expression is appropriate, and how
/// strongly). Either may be missing: no voice keeps the model's cues as written, no reaction keeps
/// their own strength.
public struct NonverbalVoice: Sendable, Equatable {
    public var profileID: String?
    public var reaction: CompanionReaction?

    public init(profileID: String?, reaction: CompanionReaction?) {
        self.profileID = profileID
        self.reaction = reaction
    }

    /// No voice and no reaction: the cues as the model wrote them (letters, previews, tests).
    public static let unstyled = NonverbalVoice(profileID: nil, reaction: nil)
}

/// How each linguistic voice realizes non-verbal expression: the one place the manners live.
/// Derived from each voice's `nonverbal.guidance` in linguistic_personality_library.json (quoted
/// beside each entry), so a voice laughs, sighs and pauses the way its description says.
public enum NonverbalStyle {
    /// One voice's manner for each family of expression. A family left `asWritten` has no
    /// particular manner in that voice: the model's own cue is performed as it wrote it.
    public struct Realization: Sendable, Equatable {
        public var laughter: NonverbalEvent.Style = .asWritten
        public var sigh: NonverbalEvent.Style = .asWritten
        public var exhale: NonverbalEvent.Style = .asWritten
        public var pause: NonverbalEvent.Style = .asWritten
        public var hum: NonverbalEvent.Style = .asWritten

        public init(laughter: NonverbalEvent.Style = .asWritten, sigh: NonverbalEvent.Style = .asWritten,
                    exhale: NonverbalEvent.Style = .asWritten, pause: NonverbalEvent.Style = .asWritten,
                    hum: NonverbalEvent.Style = .asWritten) {
            self.laughter = laughter
            self.sigh = sigh
            self.exhale = exhale
            self.pause = pause
            self.hum = hum
        }

        /// The manner for one kind of event (kinds without a family are always as written).
        public func style(for kind: NonverbalEvent.Kind) -> NonverbalEvent.Style {
            switch kind {
            case .laugh, .chuckle: laughter
            case .sigh: sigh
            case .exhale: exhale
            case .pause: pause
            case .hum: hum
            default: .asWritten
            }
        }
    }

    /// No voice selected: every cue as written.
    public static let unselected = Realization()

    /// The manners, keyed by linguistic profile id.
    public static let byProfile: [String: Realization] = [
        // "an ordinary chuckle, a brief sigh or an unforced pause; avoid stylized reactions"
        "plainspoken": Realization(laughter: .ordinaryChuckle, sigh: .briefSigh, pause: .briefPause),
        // "a short laugh, a quick audible reaction or a brief hesitation"
        "contemporary": Realization(laughter: .shortLaugh, pause: .briefPause),
        // "an easy chuckle, a breath of amusement or an exasperated exhale"
        "colloquial": Realization(laughter: .easyChuckle, sigh: .exasperatedExhale, exhale: .amusedExhale),
        // "a fuller laugh or chuckle, ... frustration with an expressive exhale"
        "familiar_expressive": Realization(laughter: .fullLaugh, sigh: .expressiveExhale, exhale: .expressiveExhale),
        // "a restrained chuckle, a deliberate pause or a quiet audible reaction"
        "refined": Realization(laughter: .restrainedChuckle, exhale: .quietExhale, pause: .deliberatePause),
        // "a thoughtful hum, a short hesitation or quiet laughter"
        "reflective": Realization(laughter: .softLaugh, pause: .briefPause, hum: .thoughtfulHum),
        // "a conversational murmur, an easy chuckle or a storytelling pause"
        "traditional": Realization(laughter: .easyChuckle, pause: .storytellingPause, hum: .conversationalMurmur),
        // "a restrained chuckle, a brief amused exhale or a well-timed pause"
        "wry": Realization(laughter: .restrainedChuckle, exhale: .amusedExhale, pause: .wellTimedPause),
        // "soft laughter, a quiet exhale or an expressive pause"
        "literary": Realization(laughter: .softLaugh, exhale: .quietExhale, pause: .expressivePause),
        // "brief audible acknowledgment, a considered pause or natural laughter"
        "analytical": Realization(pause: .deliberatePause),
        // "short audible reactions or brief laughter; allow natural silence"
        "kinetic": Realization(laughter: .shortLaugh, sigh: .briefSigh, pause: .briefPause),
        // "a spontaneous chuckle, an amused breath or a brief pause before a novel association"
        "inventive": Realization(laughter: .spontaneousChuckle, exhale: .amusedExhale, pause: .briefPause),
        // "a fuller laugh, a pronounced audible reaction or a dramatic pause; keep solemn reactions restrained"
        "theatrical": Realization(laughter: .fullLaugh, sigh: .briefSigh, pause: .dramaticPause),
    ]

    /// The manners of the selected voice (none selected, or an unknown id: as written).
    public static func realization(for profileID: String?) -> Realization {
        profileID.flatMap { id in byProfile[id] } ?? unselected
    }

    /// When the engine shows nothing of what it feels, a cue still comes through at this share of
    /// its own strength: a calm companion can still chuckle, just faintly.
    static let calmestShare = 0.4
    /// How much of a laugh comes through at each playfulness. A laugh Sam wrote is always heard
    /// (the owner, 18 December 2026: written laughs were never performed); an earnest moment only
    /// softens it.
    static func laughterShare(_ playfulness: CompanionReaction.Playfulness) -> Double {
        switch playfulness {
        case .earnest: 0.6
        case .light: 0.75
        case .lively: 1
        }
    }

    /// The events as this voice expresses them in this moment: each given the voice's manner, and
    /// its strength scaled by how much the engine's reaction shows. Laughter the engine rules out
    /// (an earnest moment) is dropped entirely.
    public static func realize(_ events: [NonverbalEvent], for voice: NonverbalVoice) -> [NonverbalEvent] {
        let realization = realization(for: voice.profileID)
        return events.compactMap { event in
            var realized = event
            realized.style = realization.style(for: event.kind)
            guard let reaction = voice.reaction else { return realized }
            var share = calmestShare + (1 - calmestShare) * min(1, max(0, reaction.shownIntensity))
            if event.isLaughter { share *= laughterShare(reaction.playfulness) }
            guard share > 0 else { return nil }
            realized.intensity = min(1, event.intensity * share)
            return realized
        }
    }
}
