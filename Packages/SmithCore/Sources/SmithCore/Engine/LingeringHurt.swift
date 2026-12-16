import Foundation

// A hurt and its resolution. Ported from Oread story/lingeringHurt.js.
//
// Mood decay says how fast a feeling fades when nothing feeds it; that suits excitement, not a
// hurt. A companion whose pleasure sits well below where it rests is carrying something, and it
// doesn't lift because a few messages pass or the talk turns pleasant: it lifts as far as an
// event makes them feel safe again (care, an apology, being met), and otherwise mostly holds.
// Until then pleasant things from the person reach them only partly. Their own change of heart
// is never held back: what they say in their own reply moves them in full.

/// The hurt the companion is carrying: when it began and what the event that began it meant.
public struct LingeringHurt: Codable, Sendable, Equatable {
    /// The event number (CompanionEngineState.eventCount) the hurt began at.
    public var sinceEvent: Int
    public var socialMeaning: SocialMeaning?

    public init(sinceEvent: Int, socialMeaning: SocialMeaning?) {
        self.sinceEvent = sinceEvent
        self.socialMeaning = socialMeaning
    }
}

extension EngineTuning {
    private static let fullSettling = 1.0

    /// What can start a hurt that lingers: only what was aimed at the companion and wounded.
    /// A correction, a disagreement or the person's own hard day moves the mood and fades as
    /// usual; none of them becomes something carried (a correction changes what the companion
    /// understands, not how it feels about them).
    /// Never being left: their coming and going is never a hurt.
    public static let woundingMeanings: Set<SocialMeaning> = [.hostility, .rejection]

    /// True when pleasure sits further below the resting mood than the margin allows.
    public func isCarryingHurt(mood: Mood, baseline: Mood) -> Bool {
        guard let lingering = moodDynamics.lingering else { return false }
        return mood.pleasure < baseline.pleasure - lingering.margin
    }

    /// 0…1: how much an event eases a hurt, from how safe it makes the companion feel. A merely
    /// pleasant event (a joke, a remark about the weather) doesn't answer anything.
    public func relief(in appraisal: Appraisal) -> Double {
        clampedBetween(appraisal.safety, 0, 1)
    }

    /// The share of the usual settling that happens this event: all of it when not hurt, and
    /// between the hold and all of it, by the event's relief, when hurt.
    public func settlingShare(mood: Mood, baseline: Mood, appraisal: Appraisal) -> Double {
        guard let lingering = moodDynamics.lingering, isCarryingHurt(mood: mood, baseline: baseline) else {
            return Self.fullSettling
        }
        return lingering.hold + (Self.fullSettling - lingering.hold) * relief(in: appraisal)
    }

    /// The event's push as a hurt companion takes it. Good things from the person land only as
    /// far as the event relieves the hurt; bad things, and their own reply, land in full.
    public func impulseWhileHurt(_ impulse: Mood, share: Double, from source: EventSource) -> Mood {
        guard source == .personMessage, impulse.pleasure > 0 else { return impulse }
        var held = impulse
        held.pleasure = impulse.pleasure * share
        return held
    }

    /// The hurt carried after an event; nil once the mood is back near where it rests.
    public func hurtAfterEvent(previousHurt: LingeringHurt?, mood: Mood, baseline: Mood, appraisal: Appraisal, eventNumber: Int) -> LingeringHurt? {
        guard isCarryingHurt(mood: mood, baseline: baseline) else { return nil }
        if let previousHurt {
            return previousHurt
        }
        guard Self.woundingMeanings.contains(appraisal.socialMeaning) else { return nil }
        return LingeringHurt(sinceEvent: eventNumber, socialMeaning: appraisal.socialMeaning)
    }
}
