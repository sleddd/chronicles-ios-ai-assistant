import Foundation

/// A master dial's value from the traits, and the value Sam is operating from right now.
public struct MasterDialReading: Sendable, Equatable {
    public let base: Double
    public let effective: Double
}

/// The conversation engine: pure functions that move Sam's inner state as the person writes and
/// as Sam replies. A port of Oread's story engine (story/runScene.js and its parts) for one
/// companion and one real person. It only ever moves Sam; the person decides for themselves.
public struct CompanionEngine: Sendable {
    /// Trait drift stays off: Sam's personality is the owner's choice, and whether it should
    /// ever move on its own is undecided. The drift code is ported and tested so it can be
    /// switched on deliberately.
    public static let traitDriftIsOn = false
    /// How much of their own feeling Sam catches (dial units at full empathy).
    static let contagion = 1.5
    /// Their hard feelings land as concern: how much each unit of it stirs Sam, and how much it
    /// takes from how sure of itself Sam is.
    static let concernStirs = 0.5
    static let concernHumbles = 0.5
    /// Temporary dial shifts smaller than this leave the traits alone, so rounding can't nudge a
    /// value into another band.
    static let minimumMasterDialShift = 0.01
    /// Sam's honesty standard never moves, not with stress, not with drift.
    static let fixedAxes: Set<PersonalityAxis> = [.honestyHumility]

    public let companionName: String
    public let lore: PersonalityLore
    public let tuning: EngineTuning
    public let traitDriftEnabled: Bool

    public init(
        companionName: String,
        lore: PersonalityLore = .standard,
        tuning: EngineTuning = .oread,
        traitDriftEnabled: Bool = CompanionEngine.traitDriftIsOn
    ) {
        self.companionName = companionName
        self.lore = lore
        self.tuning = tuning
        self.traitDriftEnabled = traitDriftEnabled
    }

    /// A fresh state, resting at the mood Sam's traits settle into.
    public func initialState(for personality: CompanionPersonality) -> CompanionEngineState {
        CompanionEngineState(mood: lore.baselineMood(for: personality))
    }

    public func appraisal(of reading: EmotionReading) -> Appraisal {
        tuning.appraisal(of: reading)
    }

    /// A message from the person. Read once, then taken the way Sam takes it: their own hard
    /// feelings become concern, being pushed away or struck lands on Sam, an apology eases a hurt
    /// Sam carries. Returns the new state and the appraisal as Sam felt it.
    public func personMessage(
        text: String,
        reading: EmotionReading,
        personality: CompanionPersonality,
        state: CompanionEngineState,
        at date: Date = Date()
    ) -> (state: CompanionEngineState, appraisal: Appraisal) {
        let current = personalityWithDrift(personality, state)
        let felt = tuning.appraisalForCompanion(
            appraisal(of: reading),
            messageText: text,
            companionName: companionName,
            personality: current,
            regard: state.regard,
            carriesHurt: state.hurt != nil
        )
        var nextState = playEvent(felt, from: .personMessage, personality: personality, state: state, at: date)
        // Their own feelings are catching: about their own life, Sam takes on a share of how pleasant
        // and how charged the message was, as much as Sam feels for them (the owner, 18 December 2026:
        // Sam's mood never moved with theirs)
        // (Only what is about their own life: never a blow, being sent away, or an apology to Sam)
        let aboutTheirLife = EmpathyDetectors.isAboutThemselves(text, companionName: companionName)
            && !EmpathyDetectors.strikes(text, companionName: companionName) && !EmpathyDetectors.pushesAway(text)
            && !EmpathyDetectors.makesAmends(text)
        if aboutTheirLife, let feltEmpathy = felt.empathy {
            // What is pleasant in it lifts Sam, with its energy (excitement lifts, contentment settles);
            // what is hard lands as concern, not their exhaustion: Sam is stirred, and less sure of itself.
            // Both at once when it is mixed ("hope, and sadness")
            let (pleasant, hard, pleasantEnergy) = PersonMood.mixedIn(reading, tuning: tuning)
            let share = Self.contagion * feltEmpathy
            nextState.mood.pleasure = roundedTo(2, TraitDial.clamped(nextState.mood.pleasure + (pleasant - hard) * share))
            nextState.mood.arousal = roundedTo(2, TraitDial.clamped(nextState.mood.arousal
                + (pleasantEnergy + hard * Self.concernStirs) * share))
            nextState.mood.dominance = roundedTo(2, TraitDial.clamped(nextState.mood.dominance - hard * share * Self.concernHumbles))
        }
        // How they seem, from the same reading: told to the companion before its own reaction
        nextState.personMood = PersonMood.after(reading, previous: state.personMood, tuning: tuning)
        return (nextState, felt)
    }

    /// Sam's own reply, read the way a person's words would be: what Sam expressed moves Sam's
    /// own mood (Oread's playReply). The reading is of `text`; the text itself isn't needed
    /// beyond that, since empathy only applies to the person's messages.
    public func ownReply(
        text: String,
        reading: EmotionReading,
        personality: CompanionPersonality,
        state: CompanionEngineState,
        at date: Date = Date()
    ) -> CompanionEngineState {
        playEvent(appraisal(of: reading), from: .ownReply, personality: personality, state: state, at: date)
    }

    /// One step: stress, ledger, mood (with any hurt held), the hurt record, and drift if on.
    public func playEvent(
        _ appraisal: Appraisal,
        from source: EventSource,
        personality basePersonality: CompanionPersonality,
        state previousState: CompanionEngineState,
        at date: Date
    ) -> CompanionEngineState {
        let personality = personalityWithDrift(basePersonality, previousState)
        let eventNumber = previousState.eventCount + 1
        var nextState = previousState
        nextState.eventCount = eventNumber
        nextState.stress = tuning.updatedStress(previousState.stress, appraisal: appraisal)
        nextState.lastAppraisal = appraisal
        nextState.ledger = CompanionEngineState.appending(
            LedgerEntry(eventNumber: eventNumber, date: date, from: source, appraisal: appraisal),
            to: previousState.ledger,
            limit: tuning.ledgerLimit
        )

        // The mood responds with the stability Sam has right now, frayed by stress.
        let stability = effectiveMasterDials(personality, state: nextState)[.stability]?.effective ?? 0
        let baseline = lore.baselineMood(for: personality)
        // Only a hurt actually being carried holds the mood down; a low mood without one settles as usual
        let settling = previousState.hurt == nil ? 1 : tuning.settlingShare(mood: previousState.mood, baseline: baseline, appraisal: appraisal)
        let impulse = tuning.impulseWhileHurt(tuning.moodImpulse(appraisal), share: settling, from: source)
        nextState.mood = tuning.updatedMood(previousState.mood, baseline: baseline, impulse: impulse,
                                            stability: stability, settling: settling)
        nextState.hurt = tuning.hurtAfterEvent(previousHurt: previousState.hurt, mood: nextState.mood,
                                               baseline: baseline, appraisal: appraisal, eventNumber: eventNumber)

        if traitDriftEnabled {
            let patterns = tuning.driftPatterns(in: nextState.ledger)
            let drifted = tuning.drifting(personality.traitValues, by: patterns)
            let changes = drifted.changes.filter { axis, _ in !Self.fixedAxes.contains(axis) }
            nextState.traitDrift = CompanionEngineState.addingDrift(changes, to: previousState.traitDrift)
        }
        return nextState
    }

    /// Base and effective master dials: stress lowers Stability, and the last event's threat or
    /// safety moves Plasticity.
    public func effectiveMasterDials(_ personality: CompanionPersonality, state: CompanionEngineState) -> [MasterDial: MasterDialReading] {
        var readings: [MasterDial: MasterDialReading] = [:]
        for dialLore in lore.masterDials {
            let base = lore.masterDialValue(dialLore, personality.traitValues)
            let effective: Double
            switch dialLore.dial {
            case .stability:
                effective = base - state.stress
            case .plasticity:
                effective = base + plasticityShift(state.lastAppraisal)
            }
            readings[dialLore.dial] = MasterDialReading(base: roundedTo(2, base),
                                                        effective: roundedTo(2, TraitDial.clamped(effective)))
        }
        return readings
    }

    /// The personality Sam is operating from right now: a copy with the temporary master-dial
    /// shifts applied to its traits. The base is never changed.
    public func effectivePersonality(base: CompanionPersonality, state: CompanionEngineState) -> CompanionPersonality {
        let personality = personalityWithDrift(base, state)
        let readings = effectiveMasterDials(personality, state: state)
        var values = personality.traitValues
        for dial in [MasterDial.stability, MasterDial.plasticity] {
            guard let dialLore = lore.masterDialLore(dial), let reading = readings[dial],
                  abs(reading.effective - reading.base) >= Self.minimumMasterDialShift else { continue }
            values = lore.movingMasterDial(dialLore, values: values, to: reading.effective, holding: Self.fixedAxes)
        }
        return personality.withTraitValues(values)
    }

    /// The base personality with any trait drift so far; the same as the base while drift is off.
    func personalityWithDrift(_ base: CompanionPersonality, _ state: CompanionEngineState) -> CompanionPersonality {
        guard !state.traitDrift.isEmpty else { return base }
        var values = base.traitValues
        for (axis, total) in state.traitDrift where !Self.fixedAxes.contains(axis) {
            values[axis] = TraitDial.clamped((values[axis] ?? 0) + total)
        }
        return base.withTraitValues(values)
    }

    private func plasticityShift(_ appraisal: Appraisal?) -> Double {
        guard let appraisal else { return 0 }
        return appraisal.safety * tuning.plasticityShift.perSafety + appraisal.threat * tuning.plasticityShift.perThreat
    }
}
