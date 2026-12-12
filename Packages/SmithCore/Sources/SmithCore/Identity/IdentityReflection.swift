import Foundation

/// Phase 8: gradual, evidence-based identity development. Accumulated experience (encounters,
/// discoveries, views) is interpreted in the context of the existing identity; a change is
/// proposed only with enough evidence, and otherwise the identity is retained. Each change is
/// recorded as a development, so the journal becomes an autobiography of how its perspectives
/// developed. Pure and deterministic.
///
/// What reflection never touches: the personality (dials, voice tags), the linguistic voice, the
/// values (honesty and intellectual independence always remain), the shared interests, the
/// person's stated preferences. Personality drift is a separate mechanism, and off.
///
/// Tastes are not developed: the taxonomy links tastes to nothing in conversation (no interest
/// or note carries a taste), so there is no evidence to base one on.
public enum IdentityReflection {
    static let day: TimeInterval = 24 * 60 * 60

    /// Reflection runs at most this often.
    public static let reflectionInterval: TimeInterval = day
    /// At most one change to the identity in this long.
    public static let changeInterval: TimeInterval = 7 * day
    /// Only evidence this recent counts, so an old burst of interest doesn't linger forever.
    public static let evidenceWindow: TimeInterval = 90 * day

    /// A new interest: distinct conversations it came up in, over at least this span, with at
    /// least this many discoveries or views about it.
    public static let interestConversationMinimum = 3
    public static let interestSpanMinimum: TimeInterval = 7 * day
    public static let interestNoteMinimum = 1
    /// An interest unrelated to anything it already holds (no complement link, other domain)
    /// needs this much more evidence: it has to fit who the companion already is, or be clearly
    /// its own.
    public static let unrelatedEvidenceFactor = 2

    /// Identity size caps; when full, the identity is retained rather than anything replaced.
    public static let ownInterestLimit = 12

    public static func reflect(identity: CompanionIdentity, journal: IdentityJournal,
                               now: Date) -> (identity: CompanionIdentity, journal: IdentityJournal, changes: [IdentityDevelopment]) {
        if let lastReflection = journal.lastReflection, now.timeIntervalSince(lastReflection) < reflectionInterval {
            return (identity, journal, [])
        }
        var updatedJournal = journal
        updatedJournal.lastReflection = now
        if let lastChange = journal.lastChange, now.timeIntervalSince(lastChange) < changeInterval {
            return (identity, updatedJournal, [])
        }
        let evidence = Evidence(journal: journal, now: now)
        var updatedIdentity = identity
        let development: IdentityDevelopment
        if let proposal = proposedInterest(identity: identity, evidence: evidence),
           let interest = IdentityTaxonomy.interest(id: proposal.interestID) {
            updatedIdentity.independentInterests.append(interest.name)
            development = IdentityDevelopment(
                date: now, kind: .newInterest,
                text: IdentityTexts.newInterestText.replacingOccurrences(of: IdentityTexts.interestPlaceholder, with: interest.name),
                relatedInterestIDs: [proposal.interestID], evidence: proposal.evidence)
        } else {
            // Insufficient evidence: the identity is retained
            return (identity, updatedJournal, [])
        }
        updatedJournal = IdentityEncounters.noting(development, in: updatedJournal)
        updatedJournal.lastChange = now
        return (updatedIdentity, updatedJournal, [development])
    }

    // MARK: Evidence

    /// The recent encounters and notes (discoveries and views) reflection weighs.
    struct Evidence {
        let encounters: [IdentityEncounter]
        let notes: [IdentityDevelopment]

        init(journal: IdentityJournal, now: Date) {
            let earliest = now.addingTimeInterval(-IdentityReflection.evidenceWindow)
            encounters = journal.encounters.filter { encounter in encounter.date >= earliest && encounter.date <= now }
            notes = journal.developments.filter { development in
                (development.kind == .discovery || development.kind == .view) && development.date >= earliest && development.date <= now
            }
        }
    }

    /// The time between the earliest and latest date.
    static func spanOf(_ dates: [Date]) -> TimeInterval {
        guard let earliest = dates.min(), let latest = dates.max() else { return 0 }
        return latest.timeIntervalSince(earliest)
    }

    static func daysPhrase(_ span: TimeInterval) -> String {
        IdentityTexts.counted(Int(span / day), "day", "days")
    }

    // MARK: A new interest

    struct InterestProposal {
        let interestID: String
        let evidence: String
    }

    static func proposedInterest(identity: CompanionIdentity, evidence: Evidence) -> InterestProposal? {
        let ownCount = identity.complementaryInterests.count + identity.independentInterests.count
        guard ownCount < ownInterestLimit else { return nil }
        let heldIDs = IdentityContext.interestIDs(of: identity)
        let heldNames = Set(IdentityContext.allInterestNames(identity).map { interestName in interestName.lowercased() })
        struct Candidate {
            let interestID: String
            let conversations: Int
            let notes: Int
            let relatedInterestName: String?
            let evidence: String
        }
        var candidates: [Candidate] = []
        // Taxonomy order keeps ties deterministic
        // Never something they'd rather not talk about, nor anything right next to it
        let avoidedIDs = (identity.avoidedSubjects ?? []).compactMap { name in IdentityTaxonomy.interestID(matching: name) }
        let avoidedZone = Set(avoidedIDs).union(avoidedIDs.flatMap { avoidedID in IdentityTaxonomy.interest(id: avoidedID)?.complements ?? [] })
        for interest in IdentityTaxonomy.interests where !heldIDs.contains(interest.id) && !heldNames.contains(interest.name.lowercased())
            && !avoidedZone.contains(interest.id) {
            let encounters = evidence.encounters.filter { encounter in encounter.interestID == interest.id }
            let conversations = Set(encounters.map(\.conversationID)).count
            let span = spanOf(encounters.map(\.date))
            let notes = evidence.notes.filter { note in note.relatedInterestIDs.contains(interest.id) }
            let related = relatedHeldInterest(interest, heldIDs: heldIDs, identity: identity)
            let factor = related == nil ? unrelatedEvidenceFactor : 1
            guard conversations >= interestConversationMinimum * factor, span >= interestSpanMinimum,
                  notes.count >= interestNoteMinimum * factor else { continue }
            let discoveries = notes.filter { note in note.kind == .discovery }.count
            var evidenceText = IdentityTexts.interestEvidence
                .replacingOccurrences(of: "{conversations}", with: IdentityTexts.counted(conversations, "conversation", "conversations"))
                .replacingOccurrences(of: "{days}", with: daysPhrase(span))
                .replacingOccurrences(of: "{notes}", with: IdentityTexts.notesPhrase(discoveries: discoveries, views: notes.count - discoveries))
            if let related {
                evidenceText += "; " + IdentityTexts.consistencyEvidence.replacingOccurrences(of: IdentityTexts.interestPlaceholder, with: related)
            }
            candidates.append(Candidate(interestID: interest.id, conversations: conversations, notes: notes.count,
                                        relatedInterestName: related, evidence: evidenceText))
        }
        // The strongest evidence first; a fit with what it already holds breaks ties
        let best = candidates.enumerated().max { first, second in
            let firstKey = (first.element.conversations + 2 * first.element.notes, first.element.relatedInterestName == nil ? 0 : 1, -first.offset)
            let secondKey = (second.element.conversations + 2 * second.element.notes, second.element.relatedInterestName == nil ? 0 : 1, -second.offset)
            return firstKey < secondKey
        }
        return best.map { candidate in InterestProposal(interestID: candidate.element.interestID, evidence: candidate.element.evidence) }
    }

    /// The name of an interest it already holds that this one sits next to: a complement either
    /// way, or the same domain. Nil when the new interest is unrelated to everything it holds.
    static func relatedHeldInterest(_ interest: Interest, heldIDs: Set<String>, identity: CompanionIdentity) -> String? {
        for interestName in IdentityContext.allInterestNames(identity) {
            guard let heldID = IdentityTaxonomy.interestID(matching: interestName),
                  let held = IdentityTaxonomy.interest(id: heldID) else { continue }
            if interest.complements.contains(heldID) || held.complements.contains(interest.id) { return held.name }
        }
        for interestName in IdentityContext.allInterestNames(identity) {
            guard let heldID = IdentityTaxonomy.interestID(matching: interestName),
                  let held = IdentityTaxonomy.interest(id: heldID) else { continue }
            if held.domain == interest.domain { return held.name }
        }
        return nil
    }
}
