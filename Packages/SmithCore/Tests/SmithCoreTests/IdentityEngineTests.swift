import Testing
import Foundation
@testable import SmithCore

/// The identity engine: scoring questionnaire answers into a compatibility profile, and generating
/// a companion that complements the person rather than copying them. All answers here are neutral
/// made-up examples.
@Suite struct IdentityScoringTests {
    @Test func personalityAnswersMapToTheExpectedDials() {
        let answers = QuestionnaireAnswers(selections: [
            .enjoyedQualities: ["warmth", "curiosity", "calm", "reliability"],
            .companionEnergy: ["calm"],
            .disagreementStyle: ["direct"],
            .emotionalExpressiveness: ["warm"],
        ])
        let weights = CompatibilityScoring.profile(from: answers).personalityPreferences.traitWeights
        #expect(weights[.communion] == 1.5)
        #expect(weights[.openness] == 1)
        #expect(weights[.reactivity] == -2)
        #expect(weights[.conscientiousness] == 1)
        #expect(weights[.agency] == 1)
        #expect(weights[.valence] == 0)
        #expect(weights[.attachmentAvoidance] == -0.5)
        #expect(weights[.attachmentAnxiety] == -2)
        #expect(weights[.honestyHumility] == nil)
    }

    @Test func dialsAreClampedAndUnknownOptionsIgnored() {
        let answers = QuestionnaireAnswers(selections: [
            .enjoyedQualities: ["curiosity", "imagination", "playfulness", "not_an_option"],
            .disagreementStyle: ["debate"],
            .emotionalExpressiveness: ["affectionate"],
        ])
        let weights = CompatibilityScoring.profile(from: answers).personalityPreferences.traitWeights
        #expect(weights[.openness] == 2)
        #expect(weights[.agency] == 1)
        #expect(weights[.valence] == 0.5)
        #expect(weights[.communion] == 1)
    }

    @Test func attachmentStaysSecureAndAvoidanceStaysInItsRange() {
        let warmest = QuestionnaireAnswers(selections: [.enjoyedQualities: ["warmth"], .emotionalExpressiveness: ["affectionate"]])
        let weights = CompatibilityScoring.profile(from: warmest).personalityPreferences.traitWeights
        #expect(weights[.attachmentAvoidance] == -1)
        #expect(weights[.attachmentAnxiety] == -2)
        for (_, table) in ScoringMatrix.traitWeights {
            for (_, axisWeights) in table { #expect(axisWeights[.honestyHumility] == nil) }
        }
    }

    @Test func expressionAnswersRankTheExpectedVoices() {
        let answers = QuestionnaireAnswers(selections: [.conversationalStyles: ["casual"], .humor: ["dry"], .voice: ["relaxed"]])
        let expression = CompatibilityScoring.profile(from: answers).expressionPreferences
        #expect(expression.voiceScores == ["plainspoken": 1.25, "contemporary": 0.75, "wry": 0.5, "refined": 0.25, "colloquial": 0.25])
        #expect(expression.rankedVoices.first == "plainspoken")
        #expect(expression.humor == ["dry"])
        #expect(expression.spokenVoice == "relaxed")

        let lyrical = CompatibilityProfile.ExpressionPreferences(
            voiceScores: CompatibilityScoring.voiceScores(from: QuestionnaireAnswers(selections: [
                .conversationalStyles: ["lyrical", "refined"], .humor: ["wordplay"],
            ])))
        #expect(lyrical.rankedVoices.prefix(2) == ["literary", "inventive"])
    }

    @Test func everyVoiceInTheMatrixIsALibraryVoice() throws {
        let library = try #require(LinguisticLibrary.bundled)
        let libraryIDs = Set(library.profiles.map(\.id))
        for (question, table) in ScoringMatrix.voiceWeights {
            let offered = Set(Questionnaire.question(question)?.options.map(\.id) ?? [])
            for (optionID, voiceWeights) in table {
                #expect(offered.contains(optionID), "\(question) \(optionID)")
                for voiceID in voiceWeights.keys { #expect(libraryIDs.contains(voiceID), "\(voiceID)") }
            }
        }
        for (question, table) in ScoringMatrix.traitWeights {
            let offered = Set(Questionnaire.question(question)?.options.map(\.id) ?? [])
            #expect(Set(table.keys) == offered, "\(question)")
        }
    }

    @Test func identityAnswersBecomeIdentityPreferences() {
        let answers = QuestionnaireAnswers(
            selections: [
                .subjects: ["literature", "nature"], .conversationKinds: ["big_ideas", "debate"],
                .valuedQualities: ["compassion", "fairness"], .aesthetics: ["atmosphere"], .individuality: ["distinct"],
            ],
            freeText: [.talkForHours: "Literature, the stars and old maps", .discoverThroughOthers: "  jazz & woodworking. "],
            loves: "Being listened to and remembered; patience", dislikes: "Being rushed\n"
        )
        let profile = CompatibilityScoring.profile(from: answers)
        #expect(profile.identityPreferences.sharedInterests == ["literature", "nature", "the stars", "old maps"])
        #expect(profile.identityPreferences.discoveryInterests == ["jazz", "woodworking"])
        #expect(profile.identityPreferences.conversationInterests == ["big_ideas", "debate"])
        #expect(profile.identityPreferences.values == ["compassion", "fairness"])
        #expect(profile.identityPreferences.aestheticPreferences == ["atmosphere"])
        #expect(profile.explicitPreferences == ["Being listened to and remembered", "patience"])
        #expect(profile.explicitDislikes == ["Being rushed"])
    }

    @Test func freeTextIsSplitTrimmedAndCapped() {
        #expect(FreeTextItems.interests(from: "astronomy, old maps and folk songs; Art and design") ==
                ["astronomy", "old maps", "folk songs", "Art and design"])
        #expect(FreeTextItems.interests(from: "Chess, chess, and puzzles.") == ["Chess", "puzzles"])
        #expect(FreeTextItems.interests(from: "   ") == [])
        let many = (1...20).map { number in "topic \(number)" }.joined(separator: ", ")
        #expect(FreeTextItems.interests(from: many).count == FreeTextItems.maximumInterests)
        let long = String(repeating: "word ", count: 40)
        #expect((FreeTextItems.interests(from: long).first?.count ?? 0) <= FreeTextItems.maximumInterestLength)
        #expect(IdentityTaxonomy.interestID(matching: "Movies") == "film_tv")
        #expect(IdentityTaxonomy.interestID(matching: "maths") == "mathematics")
        #expect(IdentityTaxonomy.interestID(matching: "something unknown") == nil)
    }
}

@Suite struct IdentityTaxonomyTests {
    @Test func theLibraryCoversEverySubjectAndEveryLinkResolves() {
        #expect(IdentityTaxonomy.interests.count >= 60)
        #expect(IdentityTaxonomy.pursuits.count >= 50)
        #expect(Set(IdentityTaxonomy.interests.map(\.id)).count == IdentityTaxonomy.interests.count)
        for option in Questionnaire.question(.subjects)?.options ?? [] {
            #expect(IdentityTaxonomy.interest(id: option.id) != nil, "\(option.id)")
        }
        for interest in IdentityTaxonomy.interests {
            #expect(!interest.complements.isEmpty, "\(interest.id)")
            for complementID in interest.complements {
                #expect(IdentityTaxonomy.interest(id: complementID) != nil, "\(interest.id) → \(complementID)")
                #expect(complementID != interest.id)
            }
        }
        for pursuit in IdentityTaxonomy.pursuits {
            #expect((1...3).contains(pursuit.interestIDs.count), "\(pursuit.question)")
            for interestID in pursuit.interestIDs {
                #expect(IdentityTaxonomy.interest(id: interestID) != nil, "\(pursuit.question) → \(interestID)")
            }
        }
        #expect(Set(IdentityTaxonomy.pursuits.map(\.question)).count == IdentityTaxonomy.pursuits.count)
    }

    @Test func tastesAndValuesCoverTheirQuestions() {
        for option in Questionnaire.question(.aesthetics)?.options ?? [] {
            #expect(IdentityTaxonomy.taste(id: option.id) != nil, "\(option.id)")
        }
        for taste in IdentityTaxonomy.tastes {
            for complementID in taste.complements { #expect(IdentityTaxonomy.taste(id: complementID) != nil, "\(complementID)") }
        }
        for option in Questionnaire.question(.valuedQualities)?.options ?? [] {
            #expect(IdentityTaxonomy.valuePhrases[option.id] != nil, "\(option.id)")
        }
    }
}

@Suite struct IdentityGeneratorTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// The literature, philosophy and nature example from the design.
    static let readerAnswers = QuestionnaireAnswers(selections: [
        .enjoyedQualities: ["curiosity", "warmth"], .companionEnergy: ["balanced"], .disagreementStyle: ["gentle_candid"],
        .emotionalExpressiveness: ["warm"], .conversationalStyles: ["articulate", "lyrical"], .humor: ["dry", "wordplay"],
        .voice: ["warm"], .subjects: ["literature", "philosophy", "nature"], .conversationKinds: ["big_ideas", "learning"],
        .valuedQualities: ["compassion", "curiosity"], .aesthetics: ["atmosphere", "simplicity"], .individuality: ["complementary"],
    ])

    static func generate(_ answers: QuestionnaireAnswers, seed: UInt64) -> CompanionIdentity {
        IdentityGenerator.generate(profile: CompatibilityScoring.profile(from: answers), seed: seed, now: now)
    }

    static func answers(individuality: String, subjects: [String]) -> QuestionnaireAnswers {
        QuestionnaireAnswers(selections: [.subjects: subjects, .individuality: [individuality]])
    }

    @Test func theSameAnswersAndSeedGiveTheSameCompanion() {
        let first = Self.generate(Self.readerAnswers, seed: 42)
        let second = Self.generate(Self.readerAnswers, seed: 42)
        #expect(first == second)
        #expect(first.seed == 42)
        #expect(first.generatedAt == Self.now)
    }

    @Test func differentSeedsGiveDifferentCompanionsWithCommonGround() {
        let subjects: Set<String> = ["literature", "philosophy", "nature"]
        let companions = (1...8).map { seed in Self.generate(Self.readerAnswers, seed: UInt64(seed)) }
        for (index, companion) in companions.enumerated().dropFirst() {
            let previous = companions[index - 1]
            let differs = companion.sharedInterests != previous.sharedInterests
                || companion.complementaryInterests != previous.complementaryInterests
                || companion.independentInterests != previous.independentInterests
                || companion.pursuits != previous.pursuits
                || companion.linguisticProfileID != previous.linguisticProfileID
            #expect(differs, "seed \(index + 1)")
        }
        for companion in companions {
            #expect(!companion.sharedInterests.isEmpty)
            #expect(companion.sharedInterests.allSatisfy { name in subjects.contains(name) })
        }
    }

    @Test func theReaderExampleSharesSomeAndBringsItsOwn() {
        let chosen: Set<String> = ["literature", "philosophy", "nature"]
        for seed in UInt64(1)...40 {
            let companion = Self.generate(Self.readerAnswers, seed: seed)
            #expect(companion.sharedInterests.count == 2)
            #expect(companion.sharedInterests.count < chosen.count, "never all of theirs")
            #expect(Set(companion.sharedInterests).isSubset(of: chosen))
            let own = companion.complementaryInterests + companion.independentInterests
            #expect(!own.isEmpty)
            #expect(own.allSatisfy { name in !chosen.contains(name) }, "seed \(seed): \(own)")
            #expect(Set(own).count == own.count)
            #expect(companion.personality.interests == companion.sharedInterests + own)
            #expect((2...3).contains(companion.pursuits.count))
            #expect(companion.aestheticTastes.contains { taste in
                taste == "atmosphere and natural beauty" || taste == "simplicity and elegance"
            })
            #expect(companion.values.prefix(2) == ["honesty", "intellectual independence"])
            #expect(companion.values.contains("compassion"))
            #expect(companion.personality.voiceTags == ["dry", "absurd", "connector", "candor", "kindness", "independence"])
            if let voice = companion.linguisticProfileID {
                #expect(["literary", "inventive", "reflective"].contains(voice), "\(voice)")
            } else {
                Issue.record("a voice was expected")
            }
        }
    }

    @Test func complementaryInterestsComeFromTheirNeighborsAndIndependentOnesFromElsewhere() {
        let answers = Self.answers(individuality: "distinct", subjects: ["literature", "nature"])
        let neighborNames = Set(["literature", "nature"].flatMap { subjectID in
            IdentityTaxonomy.interest(id: subjectID)?.complements ?? []
        }.compactMap { complementID in IdentityTaxonomy.interest(id: complementID)?.name })
        for seed in UInt64(1)...30 {
            let companion = Self.generate(answers, seed: seed)
            #expect(companion.complementaryInterests.allSatisfy { name in neighborNames.contains(name) }, "\(companion.complementaryInterests)")
            let independent = Set(companion.independentInterests)
            #expect(independent.isDisjoint(with: companion.sharedInterests))
            #expect(independent.isDisjoint(with: companion.complementaryInterests))
            #expect(independent.isDisjoint(with: ["literature", "nature"]))
        }
    }

    @Test func discoveryInterestsBecomeComplementary() {
        var answers = Self.answers(individuality: "complementary", subjects: ["music", "history", "science"])
        answers.freeText[.discoverThroughOthers] = "birds"
        for seed in UInt64(1)...10 {
            #expect(Self.generate(answers, seed: seed).complementaryInterests.contains("ornithology"))
        }
    }

    @Test func everyCompanionOverlapsAndIsAlsoItsOwn() {
        let manySubjects = ["science", "history", "music", "travel", "film_tv", "mathematics", "gaming"]
        // The old answer no longer changes anything: every companion gets the same mix
        for individuality in ["shared", "complementary", "distinct", "surprise"] {
            let answers = Self.answers(individuality: individuality, subjects: manySubjects)
            for seed in UInt64(1)...30 {
                let companion = Self.generate(answers, seed: seed)
                #expect(IdentityGenerator.interestMix.shared.contains(companion.sharedInterests.count), "\(individuality) \(seed)")
                #expect(companion.sharedInterests.count < manySubjects.count, "never a mirror")
                #expect(IdentityGenerator.interestMix.complementary.contains(companion.complementaryInterests.count), "\(individuality) \(seed)")
                #expect(IdentityGenerator.interestMix.independent.contains(companion.independentInterests.count), "\(individuality) \(seed)")
                #expect(companion.personInterests?.count == manySubjects.count, "all of theirs are known")
            }
        }
    }

    @Test func allOfTheirInterestsAreListedForSam() throws {
        let companion = Self.generate(Self.answers(individuality: "complementary", subjects: ["music", "history", "science", "travel"]), seed: 4)
        let text = IdentityContext.stableText(identity: companion, companionName: "Sam", personName: "Alex")
        let line = try #require(text.split(separator: "\n").first { line in line.hasPrefix("- Alex's interests:") })
        for subject in try #require(companion.personInterests) { #expect(line.contains(subject)) }
    }

    @Test func oneSubjectIsSharedAndNoSubjectsStillGivesInterests() {
        let single = Self.generate(Self.answers(individuality: "shared", subjects: ["gaming"]), seed: 3)
        #expect(single.sharedInterests == ["gaming"])
        #expect(single.complementaryInterests.count >= 3 && single.independentInterests.count >= 3, "always its own too")
        let blank = Self.generate(QuestionnaireAnswers(), seed: 3)
        #expect(blank.sharedInterests.isEmpty)
        #expect(!(blank.complementaryInterests + blank.independentInterests).isEmpty)
        #expect(blank.pursuits.count >= 2)
        #expect(blank.aestheticTastes.count == 3)
        #expect(blank.values == ["honesty", "intellectual independence"])
        #expect(blank.personality.voiceTags == ["candor", "independence"])
        #expect(blank.linguisticProfileID == nil)
    }

    @Test func honestyIsFixedAndAttachmentStaysSecureWhateverTheSeed() {
        let anxiousLeaning = QuestionnaireAnswers(selections: [
            .enjoyedQualities: ["warmth", "playfulness", "optimism", "confidence"], .companionEnergy: ["intense"],
            .emotionalExpressiveness: ["affectionate"],
        ])
        for seed in UInt64(0)...60 {
            let companion = Self.generate(anxiousLeaning, seed: seed &* 7919)
            #expect(companion.personality.value(of: .honestyHumility) == CompanionPersonality.honestyHumilityStandard)
            #expect(companion.personality.value(of: .attachmentAnxiety) <= IdentityGenerator.highestAttachmentAnxiety)
            for axis in PersonalityAxis.allCases {
                #expect((TraitDial.minimum...TraitDial.maximum).contains(companion.personality.value(of: axis)))
            }
        }
    }

    @Test func traitsVaryOnlyALittleFromTheProfile() {
        let profile = CompatibilityScoring.profile(from: Self.readerAnswers)
        for seed in UInt64(1)...20 {
            let companion = IdentityGenerator.generate(profile: profile, seed: seed, now: Self.now)
            for axis in PersonalityAxis.allCases where axis != .honestyHumility && axis != .attachmentAnxiety {
                let base = profile.personalityPreferences.traitWeights[axis] ?? 0
                #expect(abs(companion.personality.value(of: axis) - base) <= IdentityGenerator.traitVariation + 0.05, "\(axis)")
            }
        }
    }

    @Test func voiceTagsFollowHumorConversationsAndValues() {
        let answers = QuestionnaireAnswers(selections: [
            .humor: ["teasing", "absurdity", "little"], .conversationKinds: ["problem_solving"], .valuedQualities: ["loyalty"],
        ])
        #expect(Self.generate(answers, seed: 1).personality.voiceTags == ["banter", "absurd", "tester", "candor", "independence"])
        let quiet = QuestionnaireAnswers(selections: [.humor: ["little"]])
        #expect(Self.generate(quiet, seed: 1).personality.voiceTags == ["candor", "independence"])
    }

    @Test func explicitPreferencesAreCopiedAsGiven() {
        let answers = QuestionnaireAnswers(loves: "Unhurried conversations", dislikes: "Constant agreement; small talk")
        let companion = Self.generate(answers, seed: 9)
        #expect(companion.explicitPreferences == ["Unhurried conversations"])
        #expect(companion.explicitDislikes == ["Constant agreement", "small talk"])
    }

    @Test func theSeededRandomIsStable() {
        var first = IdentityRandom(seed: 0)
        var second = IdentityRandom(seed: 0)
        #expect(first.next() == second.next())
        // SplitMix64's published first output for seed 0
        var reference = IdentityRandom(seed: 0)
        #expect(reference.next() == 0xE220_A839_7B1D_CDAF)
        var bounded = IdentityRandom(seed: 5)
        for _ in 0..<100 {
            #expect((2...3).contains(bounded.integer(in: 2...3)))
            #expect((-0.5...0.5).contains(bounded.fraction(in: -0.5...0.5)))
        }
    }
}


/// "There should be subjects you don't want to talk about": the companion never brings them, nor
/// what sits right next to them, nor the subjects they left unticked.
@Suite struct IdentityAvoidedSubjectsTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func generate(_ answers: QuestionnaireAnswers, seed: UInt64) -> CompanionIdentity {
        IdentityGenerator.generate(profile: CompatibilityScoring.profile(from: answers), seed: seed, now: now)
    }

    static let traveller = QuestionnaireAnswers(
        selections: [.subjects: ["music", "travel", "literature"], .avoidedSubjects: ["sports", "mathematics"],
                     .individuality: ["distinct"]],
        freeText: [.talkForHours: "rare books, F1", .avoidedSubjects: "folk music"])

    @Test func avoidedSubjectsAndTheirNeighborsAreNeverBroughtOrMadeItsOwn() {
        let avoidedIDs = ["sports", "mathematics", "folk_music"].compactMap { name in IdentityTaxonomy.interestID(matching: name) }
        let zone = Set(avoidedIDs).union(avoidedIDs.flatMap { avoidedID in IdentityTaxonomy.interest(id: avoidedID)?.complements ?? [] })
        for seed in UInt64(1)...60 {
            let companion = Self.generate(Self.traveller, seed: seed)
            for name in companion.complementaryInterests + companion.independentInterests {
                let id = IdentityTaxonomy.interestID(matching: name) ?? name.lowercased()
                #expect(!zone.contains(id), "seed \(seed) brought \(name)")
            }
            for pursuit in companion.pursuits {
                let tags = IdentityTaxonomy.pursuits.first { candidate in candidate.question == pursuit }?.interestIDs ?? []
                #expect(zone.isDisjoint(with: tags), "seed \(seed) wonders about \(pursuit)")
            }
        }
    }

    @Test func subjectsLeftUntickedAreNeverItsOwn() {
        let answers = QuestionnaireAnswers(selections: [.subjects: ["music", "travel"], .individuality: ["distinct"]])
        let untickedIDs = Set(Questionnaire.subjectOptions.filter { option in !["music", "travel"].contains(option.id) }
            .compactMap { option in IdentityTaxonomy.interestID(matching: option.label) })
        for seed in UInt64(1)...40 {
            let companion = Self.generate(answers, seed: seed)
            for name in companion.complementaryInterests + companion.independentInterests {
                #expect(!untickedIDs.contains(IdentityTaxonomy.interestID(matching: name) ?? ""), "seed \(seed) took \(name)")
            }
        }
    }

    @Test func theirOwnInterestsStayEvenNextToAnAvoidedSubject() {
        let companion = Self.generate(QuestionnaireAnswers(selections: [.avoidedSubjects: ["sports"], .individuality: ["shared"]],
                                                           freeText: [.talkForHours: "F1"]), seed: 5)
        #expect(companion.sharedInterests.map { name in name.lowercased() }.contains { name in name.contains("f1") || name.contains("motor") })
    }

    @Test func samIsToldWhatTheyWouldRatherNotTalkAbout() throws {
        let companion = Self.generate(Self.traveller, seed: 2)
        let avoided = try #require(companion.avoidedSubjects)
        #expect(avoided.contains("Sports") || avoided.contains("sports"))
        let text = IdentityContext.stableText(identity: companion, companionName: "Sam", personName: "Alex")
        #expect(text.contains("Subjects Alex would rather not talk about:"))
        #expect(text.contains("Sam doesn't bring them up."))
    }

    @Test func interestsWrittenAsSentencesAreEachKept() {
        let items = FreeTextItems.interests(from: "Neuroscience. Building software, reading and science fiction! Mythology")
        #expect(items == ["Neuroscience", "Building software", "reading", "science fiction", "Mythology"])
    }
}
