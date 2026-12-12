import Foundation

/// Builds a companion's identity from a compatibility profile: compatibility, not imitation. The
/// person's answers suggest a range of compatible companions; the seed chooses one individual
/// among them, so identical answers need not give identical companions. Pure and deterministic
/// for a given profile and seed. Honesty and intellectual independence are not generated: every
/// companion holds them.
public enum IdentityGenerator {
    /// How far each trait dial may drift from the profile, so companions with the same answers
    /// still differ in temperament.
    public static let traitVariation = 0.5
    /// Attachment anxiety never rises above this, however the seed falls (sycophancy risk).
    public static let highestAttachmentAnxiety = -1.0
    /// Voices scoring within this of the best are close enough for the seed to choose among.
    public static let closeVoiceMargin = 0.5
    public static let maximumVoiceCandidates = 3

    /// How many interests of each kind, as ranges the seed picks within.
    public struct InterestDistribution: Equatable, Sendable {
        public let shared: ClosedRange<Int>
        public let complementary: ClosedRange<Int>
        public let independent: ClosedRange<Int>
    }

    /// Every companion overlaps with them and is also its own: some of their interests shared,
    /// several it brings that sit next to theirs, and several entirely its own. Not asked about
    /// (2026-12-11): there is always common ground and always difference.
    public static let interestMix = InterestDistribution(shared: 3...5, complementary: 3...4, independent: 3...4)

    public static func generate(profile: CompatibilityProfile, seed: UInt64, now: Date) -> CompanionIdentity {
        var random = IdentityRandom(seed: seed)
        let interests = chooseInterests(profile.identityPreferences, random: &random)
        let avoided = avoidedZone(profile.identityPreferences)
        let ownInterestNames = (interests.shared + interests.complementary + interests.independent).map(\.name)
        let personality = CompanionPersonality(
            traitValues: varyTraits(profile.personalityPreferences.traitWeights, random: &random),
            voiceTags: voiceTags(for: profile),
            interests: ownInterestNames
        )
        return CompanionIdentity(
            seed: seed,
            generatedAt: now,
            personality: personality,
            linguisticProfileID: chooseVoice(profile.expressionPreferences, random: &random),
            sharedInterests: interests.shared.map(\.name),
            personInterests: personInterestNames(profile.identityPreferences),
            complementaryInterests: interests.complementary.map(\.name),
            independentInterests: interests.independent.map(\.name),
            aestheticTastes: chooseTastes(profile.identityPreferences.aestheticPreferences, random: &random),
            values: values(for: profile.identityPreferences.values),
            pursuits: choosePursuits(for: interests, avoiding: avoided, random: &random),
            explicitPreferences: profile.explicitPreferences,
            explicitDislikes: profile.explicitDislikes,
            avoidedSubjects: avoidedNames(profile.identityPreferences)
        )
    }

    // MARK: Interests

    /// An interest as the generator handles it: a library interest, or the person's own words when
    /// the library doesn't know them (those have no links, so they can only be shared or explored).
    struct InterestChoice: Hashable, Sendable {
        let libraryID: String?
        let name: String

        init(_ text: String) {
            if let libraryID = IdentityTaxonomy.interestID(matching: text), let interest = IdentityTaxonomy.interest(id: libraryID) {
                self.libraryID = libraryID
                self.name = interest.name
            } else {
                self.libraryID = nil
                self.name = text
            }
        }

        init(_ interest: Interest) {
            libraryID = interest.id
            name = interest.name
        }

        var matchingKey: String { libraryID ?? name.lowercased() }
    }

    struct ChosenInterests: Sendable {
        var shared: [InterestChoice] = []
        var complementary: [InterestChoice] = []
        var independent: [InterestChoice] = []
    }

    static func chooseInterests(_ preferences: CompatibilityProfile.IdentityPreferences,
                                random: inout IdentityRandom) -> ChosenInterests {
        let ranges = interestMix
        let wantedShared = random.integer(in: ranges.shared)
        var wantedComplementary = random.integer(in: ranges.complementary)
        let wantedIndependent = random.integer(in: ranges.independent)

        // Their own interests stay theirs, unless they named the very same subject as one they'd
        // rather not talk about (being next to an avoided subject is not enough: F1 stays even
        // if sports goes)
        let theirs = theirInterests(preferences)
        let theirKeys = Set(theirs.map(\.matchingKey))
        let theirLibraryIDs = theirs.compactMap(\.libraryID)
        let theirDomains = Set(theirLibraryIDs.compactMap { libraryID in IdentityTaxonomy.interest(id: libraryID)?.domain })

        var chosen = ChosenInterests()
        // Shared: some of theirs, never all of them (a companion is not a mirror).
        let sharedCeiling = theirs.count > 1 ? theirs.count - 1 : theirs.count
        let sharedCount = min(wantedShared, sharedCeiling)
        chosen.shared = Array(random.shuffled(theirs).prefix(sharedCount))
        wantedComplementary += wantedShared - sharedCount
        // Never brought or made its own: what they'd rather not talk about and everything right
        // next to it, and the subjects they left unticked
        var taken = theirKeys.union(avoidedZone(preferences)).union(passedOverIDs(preferences))

        // Complementary: what they'd enjoy discovering first (leaving room for at least one
        // natural neighbor), then neighbors of the shared interests, then of their other ones.
        let discovery = unique(preferences.discoveryInterests.map { text in InterestChoice(text) })
            .filter { choice in !avoidedZone(preferences).contains(choice.matchingKey) }
            .filter { choice in !taken.contains(choice.matchingKey) }
        let discoveryRoom = wantedComplementary > 1 ? wantedComplementary - 1 : wantedComplementary
        for choice in random.shuffled(discovery).prefix(discoveryRoom) {
            chosen.complementary.append(choice)
            taken.insert(choice.matchingKey)
        }
        let sharedNeighbors = neighbors(of: chosen.shared.compactMap(\.libraryID))
        let otherNeighbors = neighbors(of: theirLibraryIDs)
        let sameDomains = IdentityTaxonomy.interests.filter { interest in theirDomains.contains(interest.domain) }.map(\.id)
        let complementaryTiers = [sharedNeighbors, otherNeighbors, sameDomains]
        chosen.complementary += take(wantedComplementary - chosen.complementary.count, from: complementaryTiers,
                                     excluding: &taken, random: &random)

        // Independent: areas they didn't touch and that aren't next to anything they chose.
        let neighborhood = Set(otherNeighbors)
        let untouched = IdentityTaxonomy.interests
            .filter { interest in !theirDomains.contains(interest.domain) && !neighborhood.contains(interest.id) }
            .map(\.id)
        let untouchedDomains = IdentityTaxonomy.interests.filter { interest in !theirDomains.contains(interest.domain) }.map(\.id)
        let anything = IdentityTaxonomy.interests.map(\.id)
        chosen.independent = take(wantedIndependent, from: [untouched, untouchedDomains, anything], excluding: &taken, random: &random)
        return chosen
    }

    /// All of their interests, as the companion knows them: what they picked and named, minus a
    /// subject they also said they'd rather not talk about.
    static func theirInterests(_ preferences: CompatibilityProfile.IdentityPreferences) -> [InterestChoice] {
        let avoidedExactly = Set(preferences.avoidedInterests.map { text in InterestChoice(text).matchingKey })
        return unique(preferences.sharedInterests.map { text in InterestChoice(text) })
            .filter { choice in !avoidedExactly.contains(choice.matchingKey) }
    }

    /// All of their interests by name, for the companion to know and use (not only the shared ones).
    public static func personInterestNames(_ preferences: CompatibilityProfile.IdentityPreferences) -> [String] {
        theirInterests(preferences).map(\.name)
    }

    /// What they'd rather not talk about, as library ids (and their own words, lower-cased), plus
    /// everything that pairs with those: "sports" also rules out what sits right next to it.
    static func avoidedZone(_ preferences: CompatibilityProfile.IdentityPreferences) -> Set<String> {
        let avoided = preferences.avoidedInterests.map { text in InterestChoice(text) }
        let libraryIDs = avoided.compactMap(\.libraryID)
        return Set(avoided.map(\.matchingKey)).union(neighbors(of: libraryIDs))
    }

    /// The subjects they left unticked, as library ids.
    static func passedOverIDs(_ preferences: CompatibilityProfile.IdentityPreferences) -> Set<String> {
        Set(preferences.passedOverSubjects.compactMap { subjectID in
            let label = Questionnaire.subjectOptions.first { option in option.id == subjectID }?.label ?? subjectID
            return IdentityTaxonomy.interestID(matching: label) ?? IdentityTaxonomy.interestID(matching: subjectID)
        })
    }

    /// What they'd rather not talk about, as names to keep with the identity.
    static func avoidedNames(_ preferences: CompatibilityProfile.IdentityPreferences) -> [String]? {
        let names = unique(preferences.avoidedInterests.map { text in
            let label = Questionnaire.subjectOptions.first { option in option.id == text }?.label ?? text
            return InterestChoice(label)
        }).map(\.name)
        return names.isEmpty ? nil : names
    }

    /// Every interest that pairs naturally with these, without repeats, in a fixed order.
    static func neighbors(of libraryIDs: [String]) -> [String] {
        var seen: Set<String> = []
        return libraryIDs.flatMap { libraryID in IdentityTaxonomy.interest(id: libraryID)?.complements ?? [] }
            .filter { neighborID in seen.insert(neighborID).inserted }
    }

    /// Takes up to `count` library interests, shuffling within each tier and exhausting one tier
    /// before the next; skips anything already taken and records what it takes.
    static func take(_ count: Int, from tiers: [[String]], excluding taken: inout Set<String>,
                     random: inout IdentityRandom) -> [InterestChoice] {
        var picked: [InterestChoice] = []
        for tier in tiers {
            for libraryID in random.shuffled(tier) {
                guard picked.count < count else { return picked }
                guard !taken.contains(libraryID), let interest = IdentityTaxonomy.interest(id: libraryID) else { continue }
                picked.append(InterestChoice(interest))
                taken.insert(libraryID)
            }
        }
        return picked
    }

    static func unique(_ choices: [InterestChoice]) -> [InterestChoice] {
        var seen: Set<String> = []
        return choices.filter { choice in seen.insert(choice.matchingKey).inserted }
    }

    // MARK: Pursuits

    /// Two or three open questions, preferring ones that bridge a shared interest with one of the
    /// companion's own (complementary or independent), then ones about its own, then shared ones.
    static func choosePursuits(for interests: ChosenInterests, avoiding avoided: Set<String> = [],
                               random: inout IdentityRandom) -> [String] {
        let wanted = random.integer(in: 2...3)
        let sharedIDs = Set(interests.shared.compactMap(\.libraryID))
        let ownIDs = Set((interests.complementary + interests.independent).compactMap(\.libraryID))
        struct Candidate {
            let question: String
            let score: Int
            let position: Int
        }
        var candidates: [Candidate] = []
        // Never a question about a subject they'd rather not talk about
        let allowed = IdentityTaxonomy.pursuits.filter { pursuit in avoided.isDisjoint(with: pursuit.interestIDs) }
        for (position, pursuit) in random.shuffled(allowed).enumerated() {
            let score = bridgeScore(pursuit, sharedIDs: sharedIDs, ownIDs: ownIDs)
            if score > 0 { candidates.append(Candidate(question: pursuit.question, score: score, position: position)) }
        }
        let ranked = candidates.sorted { first, second in
            first.score == second.score ? first.position < second.position : first.score > second.score
        }
        var questions = ranked.prefix(wanted).map(\.question)
        // With too few library interests to match, fill from the whole library so there is
        // always something it wonders about.
        for pursuit in random.shuffled(allowed) where questions.count < 2 && !questions.contains(pursuit.question) {
            questions.append(pursuit.question)
        }
        return questions
    }

    static func bridgeScore(_ pursuit: Pursuit, sharedIDs: Set<String>, ownIDs: Set<String>) -> Int {
        let touchesShared = pursuit.interestIDs.contains { interestID in sharedIDs.contains(interestID) }
        let touchesOwn = pursuit.interestIDs.contains { interestID in ownIDs.contains(interestID) }
        switch (touchesShared, touchesOwn) {
        case (true, true): return 3
        case (false, true): return 2
        case (true, false): return 1
        case (false, false): return 0
        }
    }

    // MARK: Tastes, values, personality, voice

    /// One or two of their tastes, plus one or two of its own (first those that complement theirs).
    static func chooseTastes(_ theirTasteIDs: [String], random: inout IdentityRandom) -> [String] {
        let theirs = theirTasteIDs.compactMap { tasteID in IdentityTaxonomy.taste(id: tasteID) }
        let overlap = Array(random.shuffled(theirs).prefix(theirs.isEmpty ? 0 : random.integer(in: 1...2)))
        let ownCount = theirs.isEmpty ? 3 : random.integer(in: 1...2)
        var taken = Set(theirs.map(\.id))
        let complementIDs = theirs.flatMap(\.complements)
        var own: [AestheticTaste] = []
        for tier in [complementIDs, IdentityTaxonomy.tastes.map(\.id)] {
            for tasteID in random.shuffled(tier) where own.count < ownCount && !taken.contains(tasteID) {
                guard let taste = IdentityTaxonomy.taste(id: tasteID) else { continue }
                own.append(taste)
                taken.insert(tasteID)
            }
        }
        return (overlap + own).map(\.phrase)
    }

    /// The invariant values first, then the compatible ones they chose.
    static func values(for theirValueIDs: [String]) -> [String] {
        var values = IdentityTaxonomy.invariantValues
        for valueID in theirValueIDs {
            guard let phrase = IdentityTaxonomy.valuePhrases[valueID], !values.contains(phrase) else { continue }
            values.append(phrase)
        }
        return values
    }

    /// The profile's dials with a little seeded variation. Honesty-humility is never varied (the
    /// personality pins it anyway), and attachment anxiety stays secure.
    static func varyTraits(_ weights: [PersonalityAxis: Double], random: inout IdentityRandom) -> [PersonalityAxis: Double] {
        var values: [PersonalityAxis: Double] = [:]
        for axis in PersonalityAxis.allCases where axis != .honestyHumility {
            let varied = (weights[axis] ?? 0) + random.fraction(in: -traitVariation...traitVariation)
            let range = ScoringMatrix.traitRange[axis] ?? TraitDial.minimum...TraitDial.maximum
            values[axis] = TraitDial.roundedToTenth(clampedBetween(varied, range.lowerBound, range.upperBound))
        }
        values[.attachmentAnxiety] = min(values[.attachmentAnxiety] ?? highestAttachmentAnxiety, highestAttachmentAnxiety)
        return values
    }

    /// The best-fitting voice, or a seeded choice among the top two or three when they're close.
    static func chooseVoice(_ preferences: CompatibilityProfile.ExpressionPreferences, random: inout IdentityRandom) -> String? {
        let ranked = preferences.rankedVoices
        guard let best = ranked.first, let bestScore = preferences.voiceScores[best] else { return nil }
        let close = ranked.prefix(maximumVoiceCandidates).filter { voiceID in
            (preferences.voiceScores[voiceID] ?? 0) >= bestScore - closeVoiceMargin
        }
        return random.pick(close) ?? best
    }

    /// Lorebook voice tags: humor from what they enjoy, curiosity style from the conversations
    /// they like, and the guiding values (candor and independence always).
    static func voiceTags(for profile: CompatibilityProfile) -> [String] {
        let humor = profile.expressionPreferences.humor
        let conversations = profile.identityPreferences.conversationInterests
        var tags: [String] = []
        func add(_ tag: String, when condition: Bool) { if condition && !tags.contains(tag) { tags.append(tag) } }
        add("dry", when: humor.contains("dry"))
        add("banter", when: humor.contains("teasing"))
        add("absurd", when: humor.contains("absurdity") || humor.contains("wordplay"))
        add("connector", when: conversations.contains("big_ideas") || conversations.contains("learning"))
        add("tester", when: conversations.contains("debate") || conversations.contains("problem_solving"))
        add("candor", when: true)
        add("kindness", when: profile.identityPreferences.values.contains("compassion"))
        add("independence", when: true)
        return tags
    }
}
