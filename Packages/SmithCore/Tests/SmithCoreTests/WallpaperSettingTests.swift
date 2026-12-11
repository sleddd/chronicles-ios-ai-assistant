import Foundation
import Testing
@testable import SmithCore

/// Chronicles' saved `wallpaper` setting comes in several shapes; each must give the photo
/// Chronicles itself shows.
struct WallpaperSettingTests {
    @Test func aChosenPhotoIsShown() {
        #expect(ChroniclesLiveSync.wallpaperID("own-12-sunset-dock") == "own-12-sunset-dock")
    }

    @Test func neverChosenOrDefaultShowsChroniclesDefaultPhoto() {
        #expect(ChroniclesLiveSync.wallpaperID(nil) == ChroniclesLiveSync.defaultWallpaper)
        #expect(ChroniclesLiveSync.wallpaperID("default") == ChroniclesLiveSync.defaultWallpaper)
        #expect(ChroniclesLiveSync.wallpaperID(.null) == ChroniclesLiveSync.defaultWallpaper)
    }

    @Test func noneShowsNoPhoto() {
        #expect(ChroniclesLiveSync.wallpaperID("none") == nil)
    }

    @Test func aChoiceSavedBesideTheirOwnPhotoIsRead() {
        #expect(ChroniclesLiveSync.wallpaperID(["choice": "own-12-sunset-dock", "custom": ["id": "x"]]) == "own-12-sunset-dock")
        #expect(ChroniclesLiveSync.wallpaperID(["choice": "custom", "custom": ["id": "x"]]) == ChroniclesLiveSync.defaultWallpaper)
    }

    @Test func anIdThatCouldBreakTheAddressIsNotUsed() {
        #expect(ChroniclesLiveSync.wallpaperID("../secret") == ChroniclesLiveSync.defaultWallpaper)
    }

    /// A tiny made-up JPEG (its header bytes), as Chronicles would save it.
    private static let jpegBase64 = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]).base64EncodedString()
    private static let ownPhotoChosen: JSONValue = ["choice": "custom", "custom": ["key": "img/photo-a"]]

    @Test func theirOwnPhotosCopyIsShownWhileItIsTheBackground() {
        let copy: JSONValue = ["source": "img/photo-a", "jpeg": .string(Self.jpegBase64)]
        #expect(ChroniclesLiveSync.wallpaperPhoto(Self.ownPhotoChosen, copy: copy) == Data(base64Encoded: Self.jpegBase64))
    }

    @Test func aCopyOfAnotherPhotoIsNotShown() {
        let staleCopy: JSONValue = ["source": "img/photo-b", "jpeg": .string(Self.jpegBase64)]
        #expect(ChroniclesLiveSync.wallpaperPhoto(Self.ownPhotoChosen, copy: staleCopy) == nil)
    }

    @Test func noCopyIsUsedWhenAnotherBackgroundIsChosen() {
        let copy: JSONValue = ["source": "img/photo-a", "jpeg": .string(Self.jpegBase64)]
        #expect(ChroniclesLiveSync.wallpaperPhoto(["choice": "own-12-sunset-dock", "custom": ["key": "img/photo-a"]], copy: copy) == nil)
    }

    @Test func somethingThatIsNotAJPEGIsNotShown() {
        let copy: JSONValue = ["source": "img/photo-a", "jpeg": .string(Data("<html>".utf8).base64EncodedString())]
        #expect(ChroniclesLiveSync.wallpaperPhoto(Self.ownPhotoChosen, copy: copy) == nil)
    }
}
