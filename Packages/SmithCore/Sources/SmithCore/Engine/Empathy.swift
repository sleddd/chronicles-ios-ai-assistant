import Foundation

// How the companion takes the person's own feelings. Ported from Oread story/empathy.js.
//
// When a message is about the person themselves ("my weekend was wasted") or sets a boundary
// ("no", "not now") rather than being aimed at the companion, it isn't something done to the
// companion, so it shouldn't land as an attack. How much the companion feels for the person
// instead comes from regard (how they feel about them, −2…2) and temperament: fond of them, a
// hard day lands as concern and closeness. Messages aimed at the companion are taken as said.
//
// Three things are done to the companion and misheard by an emotion model, which hears the
// speaker's feelings, not what the words mean to the one on the end of them: being pushed away
// ("leave me alone" often reads as desire or approval), being struck (a flat description reads
// as neutral), and an apology (remorse and sadness would land as a loss; to a companion carrying
// a hurt it is repair). Those are recognised by their words here. Pure.

enum EmpathyPhrases {
    static let secondPerson = #"\b(you|your|yours|you're|youre|yourself|u|ur)\b"#
    static let firstPerson = #"\b(i|i'm|im|i've|ive|i'd|i'll|me|my|mine|myself)\b"#

    /// A message that opens with a refusal.
    static let opensWithRefusal = #"^\W*(no|nope|nah|stop|don't|dont|enough|not now|not right now|leave it|drop it|please don't|please stop)\b"#

    /// A phrase that declines or asks the companion to stop.
    static let decliningPhrase = #"\b(i don't want|i dont want|i do not want|i'd rather not|id rather not|i don't need|i dont need|not right now|not now|leave it|drop it|stop asking|stop telling|don't tell me|dont tell me|stop pushing|i said no|i'm working|im working|i'm busy|im busy)\b"#

    /// Asking to be alone, or telling the companion to go.
    static let pushingAway = #"\b(want to be alone|wanna be alone|need to be alone|want some time alone|need some time alone|want to be by myself|need to be by myself|leave me alone|leave me be|go away|just go|please go|please leave|just leave|you should go|you should leave|need space|need some space|want space|want some space|i want you to leave|i want you to go|i need you to leave|i need you to go|don't want you here|dont want you here|get out of my (room|house|face|sight))\b"#

    static let strikingVerbs = "slap|slaps|slapped|slapping|smack|smacks|smacked|smacking|punch|punches|punched|punching|hit|hits|hitting|kick|kicks|kicked|kicking|shove|shoves|shoved|shoving|stomp|stomps|stomped|stomping|stamp|stamps|stamped|stamping|strike|strikes|struck|striking|headbutt|headbutts|headbutted|tackle|tackles|tackled|tackling|barrel|barrels|barrelled|barreled|barrelling|barreling"
    static let maximumWordsBeforeTarget = 3
    static let secondPersonTarget = "you|your|yours"

    /// A blow that is play, didn't happen, or is only talked about or apologised for isn't one.
    static let notARealBlow = #"\b(playful|playfully|gently|lightly|softly|teasing|teasingly|jokingly|mock|pretend|pretends|pretending|almost|nearly|never|not|won't|wont|wouldn't|wouldnt|couldn't|couldnt|didn't|didnt|don't|dont|accidentally|accident|sorry|apologise|apologize|forgive)\b|\bhit (you|me) up\b"#

    static func matches(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func escaped(_ name: String) -> String {
        NSRegularExpression.escapedPattern(for: name)
    }
}

/// The detectors, usable on their own.
public enum EmpathyDetectors {
    /// True when the message says no or sets a limit ("no", "not now", "I'm busy"). Even when
    /// said to the companion, a boundary is the person's own.
    public static func setsBoundary(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return EmpathyPhrases.matches(EmpathyPhrases.opensWithRefusal, in: trimmed)
            || EmpathyPhrases.matches(EmpathyPhrases.decliningPhrase, in: trimmed)
    }

    /// True when the message pushes the companion away ("I want to be alone", "go away").
    public static func pushesAway(_ text: String) -> Bool {
        EmpathyPhrases.matches(EmpathyPhrases.pushingAway, in: text)
    }

    /// True when the message hits, shoves or stamps on the companion (by name or as "you").
    /// Play, near misses and blows only talked about don't count; "hit you up" isn't a blow.
    public static func strikes(_ text: String, companionName: String) -> Bool {
        if EmpathyPhrases.matches(EmpathyPhrases.notARealBlow, in: text) {
            return false
        }
        let name = companionName.trimmingCharacters(in: .whitespacesAndNewlines)
        var targets = EmpathyPhrases.secondPersonTarget
        if !name.isEmpty {
            targets += "|" + EmpathyPhrases.escaped(name)
        }
        let wordsBetween = "(?:\\s+\\S+){0,\(EmpathyPhrases.maximumWordsBeforeTarget)}?"
        let pattern = "\\b(\(EmpathyPhrases.strikingVerbs))\\b\(wordsBetween)\\s+(\(targets))\\b"
        return EmpathyPhrases.matches(pattern, in: text)
    }

    /// True when the message is the person's own: a boundary, or their own feelings aimed at
    /// no one (first person, with no "you" and no companion name).
    public static func isAboutThemselves(_ text: String, companionName: String) -> Bool {
        if setsBoundary(text) {
            return true
        }
        if EmpathyPhrases.matches(EmpathyPhrases.secondPerson, in: text) || names(text, companionName) {
            return false
        }
        return EmpathyPhrases.matches(EmpathyPhrases.firstPerson, in: text)
    }

    static func names(_ text: String, _ companionName: String) -> Bool {
        let name = companionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        return EmpathyPhrases.matches("\\b\(EmpathyPhrases.escaped(name))\\b", in: text)
    }
}

extension EngineTuning {
    /// 0…1: how much the companion feels for the person, from regard and temperament.
    /// With the default regard of +1: 0.4 + 0.25 + 0.1·communion − 0.08·reactivity − 0.05·avoidance.
    public func empathy(personality: CompanionPersonality, regard: Double) -> Double {
        var total = empathy.baseline + regard * empathy.regardWeight
        for dialWeight in empathy.dialWeights {
            total += personality.value(of: dialWeight.axis) * dialWeight.weight
        }
        return roundedTo(2, clampedBetween(total, 0, 1))
    }

    /// The person's own feelings as the companion takes them. The more they feel for the
    /// person, the more a hurt becomes concern (a smaller dip, no threat, no loss of control)
    /// and opening up becomes closeness.
    public func appraisalAsFelt(_ appraisal: Appraisal, empathy feltEmpathy: Double) -> Appraisal {
        func blended(_ asSaid: Double, _ felt: Double) -> Double {
            roundedTo(2, asSaid * (1 - feltEmpathy) + felt * feltEmpathy)
        }
        var asFelt = appraisal
        asFelt.goalImpact = blended(appraisal.goalImpact, min(appraisal.goalImpact, 0) * empathy.concernShare)
        asFelt.novelty = blended(appraisal.novelty, appraisal.novelty)
        asFelt.control = blended(appraisal.control, 0)
        asFelt.threat = blended(appraisal.threat, 0)
        asFelt.safety = blended(appraisal.safety, max(appraisal.safety, empathy.trustSafety))
        if feltEmpathy >= empathy.closenessThreshold {
            asFelt.socialMeaning = .intimacy
        }
        asFelt.empathy = feltEmpathy
        return asFelt
    }

    /// Being sent away: a hurt that grows with how much they care, a little agitation, less
    /// say in what happens, no safety. It reads as rejection.
    public func appraisalWhenPushedAway(_ appraisal: Appraisal, empathy feltEmpathy: Double) -> Appraisal {
        let tuning = empathy.pushedAway
        let hurt = tuning.baseHurt + feltEmpathy * tuning.hurtPerCare
        var taken = appraisal
        taken.goalImpact = roundedTo(2, -clampedBetween(hurt, 0, 1))
        taken.control = -tuning.controlLoss
        taken.threat = roundedTo(2, feltEmpathy * tuning.threatPerCare)
        taken.safety = 0
        taken.socialMeaning = .rejection
        taken.empathy = feltEmpathy
        return taken
    }

    /// Being struck: at least this much hurt and threat however flatly it was written, no
    /// safety. Agency decides whether they stand their ground (anger) or feel it is out of their
    /// hands (fear).
    public func appraisalWhenStruck(_ appraisal: Appraisal, empathy feltEmpathy: Double, agency: Double) -> Appraisal {
        let tuning = empathy.struck
        var taken = appraisal
        taken.goalImpact = min(appraisal.goalImpact, -tuning.hurt)
        taken.control = roundedTo(2, clampedBetween(agency * tuning.controlPerAgency, -1, 1))
        taken.threat = max(appraisal.threat, tuning.threat)
        taken.safety = 0
        taken.socialMeaning = .hostility
        taken.empathy = feltEmpathy
        return taken
    }

    /// An apology to a companion carrying a hurt: something going right, safe ground again,
    /// more so the stronger the remorse. It eases the hurt; it doesn't erase it.
    public func appraisalWhenApologisedTo(_ appraisal: Appraisal, empathy feltEmpathy: Double) -> Appraisal {
        let tuning = empathy.apology
        let remorse = Self.remorse(in: appraisal)
        var taken = appraisal
        taken.goalImpact = roundedTo(2, remorse * tuning.ease)
        taken.control = max(appraisal.control, 0)
        taken.threat = 0
        taken.safety = roundedTo(2, max(appraisal.safety, remorse * tuning.safety))
        taken.socialMeaning = .repair
        taken.empathy = feltEmpathy
        return taken
    }

    /// The person's message as this companion takes it. Being struck or pushed away lands on
    /// them; an apology eases a hurt they carry; the person's own feelings or boundaries are
    /// felt through empathy; anything else is taken as it was said.
    public func appraisalForCompanion(
        _ appraisal: Appraisal,
        messageText: String,
        companionName: String,
        personality: CompanionPersonality,
        regard: Double,
        carriesHurt: Bool
    ) -> Appraisal {
        let feltEmpathy = empathy(personality: personality, regard: regard)
        if EmpathyDetectors.strikes(messageText, companionName: companionName) {
            return appraisalWhenStruck(appraisal, empathy: feltEmpathy, agency: personality.value(of: .agency))
        }
        if EmpathyDetectors.pushesAway(messageText) {
            return appraisalWhenPushedAway(appraisal, empathy: feltEmpathy)
        }
        if carriesHurt && Self.remorse(in: appraisal) >= empathy.apology.minimumRemorse {
            return appraisalWhenApologisedTo(appraisal, empathy: feltEmpathy)
        }
        guard EmpathyDetectors.isAboutThemselves(messageText, companionName: companionName) else {
            return appraisal
        }
        return appraisalAsFelt(appraisal, empathy: feltEmpathy)
    }

    /// How strongly remorse was heard, 0 when it isn't among the strongest emotions.
    static func remorse(in appraisal: Appraisal) -> Double {
        appraisal.strongestEmotions.first { $0.emotion == .remorse }?.score ?? 0
    }
}
