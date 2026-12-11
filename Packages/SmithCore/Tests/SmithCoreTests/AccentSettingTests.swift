import Testing
@testable import SmithCore

/// Chronicles keeps the accent colour readable; only a hex colour is ever taken from it.
struct AccentSettingTests {
    @Test func aHexColourIsTaken() {
        #expect(ChroniclesLiveSync.accentHex("#7058A1") == "#7058a1")
        #expect(ChroniclesLiveSync.accentHex("#abc") == "#abc")
    }

    @Test func anythingElseIsNot() {
        #expect(ChroniclesLiveSync.accentHex("lavender") == nil)
        #expect(ChroniclesLiveSync.accentHex("#12345") == nil)
        #expect(ChroniclesLiveSync.accentHex("#gg0000") == nil)
        #expect(ChroniclesLiveSync.accentHex("red; background: url(x)") == nil)
    }
}
