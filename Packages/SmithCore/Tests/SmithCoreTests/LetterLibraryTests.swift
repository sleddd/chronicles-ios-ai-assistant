import Testing
import Foundation
@testable import SmithCore

@Suite struct LetterLibraryTests {
    @Test func titlesAndBodies() {
        let titled = Letter(yourMessage: nil, text: "Dear one,\nYou've kept going.", title: "A Quiet Progress")
        #expect(LetterLibrary.title(titled) == "A Quiet Progress")
        let older = Letter(yourMessage: nil, text: "My love,\nThe evening came slowly over the hills today and I thought of you")
        #expect(LetterLibrary.title(older) == "The evening came slowly over…")
        #expect(LetterLibrary.excerpt(older).hasPrefix("The evening came"))
        #expect(older.writer == LetterWriter.firstID)
    }

    @Test func cleaningTitles() {
        #expect(LetterTitles.clean("\"A Quiet Progress.\"") == "A Quiet Progress")
        #expect(LetterTitles.clean("Title: On Rest\nmore") == "On Rest")
        #expect(LetterTitles.clean("") == nil)
        #expect(LetterTitles.clean("this is far too many words to be any kind of title") == nil)
    }

    @Test func filteringAndCounting() {
        let other = UUID()
        let letters = [
            Letter(date: Date(timeIntervalSince1970: 100), yourMessage: nil, text: "a", favorite: true),
            Letter(date: Date(timeIntervalSince1970: 300), yourMessage: nil, text: "b", writerID: other),
            Letter(date: Date(timeIntervalSince1970: 200), yourMessage: nil, text: "c"),
        ]
        #expect(LetterLibrary.shown(letters).map(\.text) == ["b", "c", "a"])
        #expect(LetterLibrary.shown(letters, sort: .oldest).map(\.text) == ["a", "c", "b"])
        #expect(LetterLibrary.shown(letters, favoritesOnly: true).map(\.text) == ["a"])
        #expect(LetterLibrary.shown(letters, writer: other).map(\.text) == ["b"])
        #expect(LetterLibrary.counts(letters) == [LetterWriter.firstID: 2, other: 1])
        let titled = [Letter(yourMessage: nil, text: "The tide came in", title: "On Rest"), Letter(yourMessage: nil, text: "Morning light")]
        #expect(LetterLibrary.matching(titled, search: "rest TIDE").count == 1)
        #expect(LetterLibrary.matching(titled, search: "  ").count == 2)
    }

    @Test func lettersKeepWriterAndTitleThroughChronicles() throws {
        let writer = UUID()
        let letter = Letter(yourMessage: "hello", text: "Dear one,\nA letter.", writerID: writer, title: "A Small Hello")
        let fields = SmithRecord.letter(letter).entryFields()
        #expect(fields["writerId"] == .string(writer.uuidString))
        #expect(fields["title"] == "A Small Hello")
    }

    @Test func wallpaperAddresses() {
        #expect(ChroniclesWallpapers.address("own-12-sunset-dock", server: "https://example.org", thumbnail: true)?.absoluteString
                == "https://example.org/wallpapers/thumbs/own-12-sunset-dock.jpg")
        #expect(ChroniclesWallpapers.address("not-one", server: "https://example.org") == nil)
        #expect(ChroniclesWallpapers.address("own-12-sunset-dock", server: "http://example.org") == nil)
    }
}
