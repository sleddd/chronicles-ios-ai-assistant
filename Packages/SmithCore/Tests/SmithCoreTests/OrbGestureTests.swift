import Testing
@testable import SmithCore

/// A plain yes nods, a plain no shakes the head; everyday phrases that start with "no" don't.
@Suite struct OrbGestureTests {
    @Test func plainYesNods() {
        for s in ["Yes, that's the one.", "Exactly.", "Absolutely, let's do it.", "Of course!", "Yep", "Agreed — the second one."] {
            #expect(OrbExpression.fromWords(s) == .nod, "\(s)")
        }
    }

    @Test func plainNoShakes() {
        for s in ["No, I don't think that's right.", "Nope.", "Not really.", "Absolutely not.", "I don't think so.", "No."] {
            #expect(OrbExpression.fromWords(s) == .shake, "\(s)")
        }
    }

    @Test func otherSentencesLeaveTheHeadAlone() {
        for s in ["No problem, it's done.", "No worries.", "Nobody saw that coming.", "Notably, it rained.", "Yesterday was long.",
                  "The answer is yes.", "Not a bad idea at all."] {
            #expect(OrbExpression.fromWords(s) == nil, "\(s)")
        }
    }

    @Test func cuesNodAndShake() {
        #expect(OrbExpression.fromCue("*nods* Right.") == .nod)
        #expect(OrbExpression.fromCue("*shakes head* Not that one.") == .shake)
        #expect(OrbExpression.fromCue("*smiles*") == .smile)
    }
}
