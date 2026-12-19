import Foundation
import Testing
@testable import SmithCore

/// Asterisk cues become non-verbal events; each voice gives them its manner; the engine decides
/// whether laughter belongs; each output realizes only what it can.
@Suite struct NonverbalEventTests {
    func reaction(playfulness: CompanionReaction.Playfulness, shownIntensity: Double = 0.5) -> CompanionReaction {
        CompanionReaction(feeling: "amused", shownIntensity: shownIntensity, basis: nil, warmth: .warm,
                          playfulness: playfulness, energy: .steady, momentIsHeavy: playfulness == .earnest)
    }

    // MARK: extraction

    @Test func cueBecomesAnEventAndEmphasisStaysText() {
        let extracted = NonverbalEvents.extract(from: "*laughs* That is *so* good.")
        #expect(extracted.text == "That is so good.")
        #expect(extracted.events.count == 1)
        let laugh = extracted.events.first
        #expect(laugh?.kind == .laugh)
        #expect(laugh?.position == .start)
        #expect(laugh?.offset == 0)
        #expect(laugh?.style == .asWritten)
        #expect(laugh?.cue == "laughs")
    }

    @Test func positionsAndOffsets() {
        let atEnd = NonverbalEvents.extract(from: "Fair point. *chuckles*")
        #expect(atEnd.text == "Fair point.")
        #expect(atEnd.events.first?.kind == .chuckle)
        #expect(atEnd.events.first?.position == .end)
        #expect(atEnd.events.first?.offset == atEnd.text.count)

        let inMiddle = NonverbalEvents.extract(from: "Well *pauses* that is one way to do it.")
        #expect(inMiddle.text == "Well that is one way to do it.")
        #expect(inMiddle.events.first?.kind == .pause)
        #expect(inMiddle.events.first?.position == .middle)
        #expect(inMiddle.events.first?.offset == 5)

        let beforePunctuation = NonverbalEvents.extract(from: "That is rich *laughs*.")
        #expect(beforePunctuation.text == "That is rich.")
        #expect(beforePunctuation.events.first?.position == .end)
    }

    @Test func kindsAndStrengths() {
        let extracted = NonverbalEvents.extract(from: "*sighs* Fine. *smiles* *warmly* Go on. *laughs heartily* *hums softly*")
        #expect(extracted.events.map(\.kind) == [.sigh, .smile, .tone, .laugh, .hum])
        #expect(extracted.events[3].intensity == NonverbalEvents.strongCueStrength)
        #expect(extracted.events[4].intensity == NonverbalEvents.softCueStrength)
        #expect(extracted.events[0].intensity == NonverbalEvents.ordinaryCueStrength)
    }

    @Test func boldKeepsItsWordsAndNoCuesMeansNoEvents() {
        let extracted = NonverbalEvents.extract(from: "This is **important** and *really* is.")
        #expect(extracted.text == "This is important and really is.")
        #expect(extracted.events.isEmpty)
    }

    @Test func eventEncodesWithTheSpecFieldNames() throws {
        let event = NonverbalEvent(kind: .laugh, style: .restrainedChuckle, intensity: 0.3, position: .end, offset: 10, cue: "laughs")
        let json = try #require(String(data: try JSONEncoder().encode(event), encoding: .utf8))
        #expect(json.contains("\"type\":\"laugh\""))
        #expect(json.contains("\"style\":\"restrained_chuckle\""))
        #expect(json.contains("\"position\":\"end\""))
        #expect(try JSONDecoder().decode(NonverbalEvent.self, from: Data(json.utf8)) == event)
    }

    // MARK: per-voice manners

    @Test func eachVoiceLaughsInItsOwnManner() {
        let laugh = NonverbalEvents.extract(from: "*laughs* Indeed.").events
        func style(_ profileID: String?) -> NonverbalEvent.Style? {
            NonverbalStyle.realize(laugh, for: NonverbalVoice(profileID: profileID, reaction: nil)).first?.style
        }
        #expect(style("wry") == .restrainedChuckle)
        #expect(style("familiar_expressive") == .fullLaugh)
        #expect(style("kinetic") == .shortLaugh)
        #expect(style("reflective") == .softLaugh)
        #expect(style(nil) == .asWritten)
        #expect(style("no_such_voice") == .asWritten)
    }

    @Test func everyBundledVoiceHasAManner() throws {
        let library = try #require(LinguisticLibrary.bundled)
        for profile in library.profiles {
            #expect(NonverbalStyle.byProfile[profile.id] != nil, "\(profile.id)")
        }
        #expect(Set(NonverbalStyle.byProfile.keys) == Set(library.profiles.map(\.id)))
    }

    @Test func pausesAndBreathsFollowTheVoice() {
        let events = NonverbalEvents.extract(from: "Well *pauses* fine. *breathes out*").events
        let wry = NonverbalStyle.realize(events, for: NonverbalVoice(profileID: "wry", reaction: nil))
        #expect(wry.map(\.style) == [.wellTimedPause, .amusedExhale])
        let refined = NonverbalStyle.realize(events, for: NonverbalVoice(profileID: "refined", reaction: nil))
        #expect(refined.map(\.style) == [.deliberatePause, .quietExhale])
    }

    // MARK: the engine's say

    @Test func earnestMomentSoftensLaughterButKeepsIt() {
        // A laugh Sam wrote is always heard (the owner, 18 December 2026); an earnest moment softens it
        let events = NonverbalEvents.extract(from: "*laughs* I see. *chuckles* *sighs*").events
        let earnest = NonverbalStyle.realize(events, for: NonverbalVoice(profileID: "wry", reaction: reaction(playfulness: .earnest)))
        let lively = NonverbalStyle.realize(events, for: NonverbalVoice(profileID: "wry", reaction: reaction(playfulness: .lively)))
        #expect(earnest.map(\.kind) == [.laugh, .chuckle, .sigh])
        #expect(earnest[0].intensity < lively[0].intensity)
    }

    @Test func intensityScalesWithTheReaction() throws {
        let events = NonverbalEvents.extract(from: "*laughs*").events
        let calm = try #require(NonverbalStyle.realize(events, for: NonverbalVoice(profileID: nil, reaction: reaction(playfulness: .light, shownIntensity: 0))).first)
        let stirred = try #require(NonverbalStyle.realize(events, for: NonverbalVoice(profileID: nil, reaction: reaction(playfulness: .lively, shownIntensity: 1))).first)
        #expect(calm.intensity < stirred.intensity)
        #expect(stirred.intensity == NonverbalEvents.ordinaryCueStrength)
    }

    // MARK: ElevenLabs adapter

    @Test func elevenLabsTagsAsWrittenWithoutAVoice() {
        #expect(NonverbalSpeech.elevenLabsText("*laughs* As you should.") == "[laughs] As you should.")
        #expect(NonverbalSpeech.elevenLabsText("*grins* Fair point.") == "[playfully] Fair point.")
        #expect(NonverbalSpeech.elevenLabsText("*sighs happily* What a day.") == "[sighs happily] What a day.")
        #expect(NonverbalSpeech.elevenLabsText("*nods* Right.") == "Right.")
        #expect(NonverbalSpeech.elevenLabsText("That is *so* good.") == "That is so good.")
        #expect(NonverbalSpeech.elevenLabsText("That is rich *laughs*.") == "That is rich [laughs].")
    }

    @Test func elevenLabsTagsFollowTheVoice() {
        let sentence = "The books have evidently adopted an expansionist policy. *laughs*"
        #expect(NonverbalSpeech.elevenLabsText(sentence, voice: NonverbalVoice(profileID: "wry", reaction: nil))
                == "The books have evidently adopted an expansionist policy. [chuckles softly]")
        #expect(NonverbalSpeech.elevenLabsText(sentence, voice: NonverbalVoice(profileID: "kinetic", reaction: nil))
                == "The books have evidently adopted an expansionist policy. [laughs briefly]")
        #expect(NonverbalSpeech.elevenLabsText(sentence, voice: NonverbalVoice(profileID: "familiar_expressive", reaction: nil))
                == "The books have evidently adopted an expansionist policy. [laughs]")
        #expect(NonverbalSpeech.elevenLabsText("*laughs heartily* Brilliant.", voice: NonverbalVoice(profileID: "familiar_expressive", reaction: nil))
                == "[laughs heartily] Brilliant.")
        let earnest = NonverbalVoice(profileID: "wry", reaction: reaction(playfulness: .earnest))
        #expect(NonverbalSpeech.elevenLabsText(sentence, voice: earnest) == "The books have evidently adopted an expansionist policy. [chuckles softly]")
    }

    // MARK: Apple adapter

    @Test func appleTextHasNoCuesAndPretendsNothing() {
        for sentence in ["*laughs* As you should.", "Fair point. *chuckles softly*", "*sighs* Long day. *warmly* Rest."] {
            let spoken = NonverbalSpeech.appleText(sentence, voice: NonverbalVoice(profileID: "familiar_expressive", reaction: nil))
            #expect(!spoken.contains("*") && !spoken.contains("[") && !spoken.contains("]"), "\(spoken)")
        }
        #expect(NonverbalSpeech.appleText("*laughs* As you should.") == "As you should.")
        #expect(NonverbalSpeech.appleText("*sighs* Long day. *warmly* Rest.") == "Long day. Rest.")
    }

    @Test func applePauseBecomesACommaOnlyMidSentence() {
        #expect(NonverbalSpeech.appleText("Well *pauses* that is one way.") == "Well, that is one way.")
        #expect(NonverbalSpeech.appleText("Well, *pauses* that is one way.") == "Well, that is one way.")
        #expect(NonverbalSpeech.appleText("*pauses* Right.") == "Right.")
        #expect(NonverbalSpeech.appleText("Right. *pauses*") == "Right.")
    }

    // MARK: orb adapter

    @Test func eventsMapToOrbFaces() {
        func face(_ cue: String) -> OrbExpression? {
            NonverbalEvents.extract(from: cue).events.first.flatMap(OrbExpression.face(for:))
        }
        #expect(face("*laughs*") == .laugh)
        #expect(face("*chuckles*") == .laugh)
        #expect(face("*smiles*") == .smile)
        #expect(face("*warmly*") == .smile)
        #expect(face("*winks*") == .wink)
        #expect(face("*nods*") == .nod)
        #expect(face("*gasps*") == .surprised)
        #expect(face("*frowns*") == .frown)
        #expect(face("*sighs*") == nil)
        #expect(face("*pauses*") == nil)
        #expect(face("*shrugs*") == nil)
    }

    @Test func faintEventsDontShow() {
        let faint = NonverbalEvent(kind: .laugh, intensity: OrbExpression.faintestShownIntensity / 2, position: .end, offset: 0, cue: "laughs")
        #expect(OrbExpression.face(for: faint) == nil)
    }

    @Test func presentedSentenceFace() {
        let lively = NonverbalVoice(profileID: "wry", reaction: reaction(playfulness: .lively))
        let earnest = NonverbalVoice(profileID: "wry", reaction: reaction(playfulness: .earnest))
        #expect(OrbExpression.forPresented("*laughs* Quite.", voice: lively) == .laugh)
        #expect(OrbExpression.forPresented("*laughs* Quite.", voice: earnest) == .laugh)
        // The first event with a face decides
        #expect(OrbExpression.forPresented("*sighs* *smiles* Fine.", voice: lively) == .smile)
        // No cue: the older readings still apply
        #expect(OrbExpression.forPresented("*shakes head* Not that one.", voice: lively) == .shake)
        #expect(OrbExpression.forPresented("Yes, that one.", voice: lively) == .nod)
        #expect(OrbExpression.forPresented("*sighs* No.", voice: lively) == .shake)
    }
}
