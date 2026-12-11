import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import SmithCore

@Suite struct CoverLookupTests {
    @Test func onlyTheFixedCatalogues() {
        #expect(CoverLookup.isAllowed(URL(string: "https://covers.openlibrary.org/b/id/1-L.jpg")!))
        #expect(CoverLookup.isAllowed(URL(string: "https://ia800.us.archive.org/x.jpg")!))
        #expect(CoverLookup.isAllowed(URL(string: "https://is1-ssl.mzstatic.com/a.jpg")!))
        #expect(!CoverLookup.isAllowed(URL(string: "http://openlibrary.org/search.json")!))
        #expect(!CoverLookup.isAllowed(URL(string: "https://evil.example/archive.org")!))
        #expect(!CoverLookup.isAllowed(URL(string: "https://notarchive.org/x.jpg")!))
    }

    @Test func searchAddresses() {
        let books = CoverLookup.openLibrarySearch(title: " Dune ", author: "Frank Herbert")!.absoluteString
        #expect(books.hasPrefix("https://openlibrary.org/search.json?title=Dune&limit=6&"))
        #expect(books.contains("author=Frank%20Herbert"))
        #expect(CoverLookup.itunesSearch(title: "Blue", artist: "Joni Mitchell")!.absoluteString.contains("term=Blue%20Joni%20Mitchell"))
        #expect(CoverLookup.itunesArtwork("https://is1.mzstatic.com/a/100x100bb.jpg") == "https://is1.mzstatic.com/a/600x600bb.jpg")
        #expect(CoverLookup.wikipediaGuesses(title: "Severance", type: "tv", year: "") == ["Severance (TV series)", "Severance (American TV series)", "Severance (British TV series)", "Severance (miniseries)", "Severance"])
        #expect(CoverLookup.wikipediaSummary(page: "Inception (film)")!.absoluteString == "https://en.wikipedia.org/api/rest_v1/page/summary/Inception_%28film%29")
    }

    @Test func readingTheAnswers() {
        let books = CoverLookup.parseOpenLibrary(["docs": [
            ["title": "Dune", "cover_i": 123, "author_name": ["Frank Herbert"], "first_publish_year": 1965, "subject": ["Science fiction", "Deserts"]],
            ["title": "No cover"],
        ]])
        #expect(books.count == 1)
        #expect(books[0].details == CoverLookup.Details(creator: "Frank Herbert", year: "1965", genre: "Science fiction", album: nil))
        #expect(books[0].detail == "Frank Herbert · 1965")

        let songs = CoverLookup.parseItunes(["results": [
            ["wrapperType": "track", "trackName": "River", "collectionName": "Blue", "artistName": "Joni Mitchell",
             "artworkUrl100": "https://is1.mzstatic.com/a/100x100bb.jpg", "releaseDate": "1971-06-22T07:00:00Z", "primaryGenreName": "Pop"],
        ]])
        #expect(songs.first?.title == "Blue")
        #expect(songs.first?.details.album == "Blue")

        let film = CoverLookup.parseWikipediaSummary(["title": "Inception", "description": "2010 film by Christopher Nolan",
                                                      "thumbnail": ["source": "https://upload.wikimedia.org/a.jpg?x=1"]])
        #expect(film?.imageURL.absoluteString == "https://upload.wikimedia.org/a.jpg")
        #expect(film?.details.creator == "Christopher Nolan" && film?.details.year == "2010")
        #expect(CoverLookup.parseWikipediaSearch(["query": ["search": [["title": "Dune"], ["title": "Dune (disambiguation)"]]]]) == ["Dune"])
    }

    @Test func filmBeforePeople() {
        func candidate(_ title: String, _ detail: String) -> CoverLookup.Candidate {
            .init(title: title, detail: detail, imageURL: URL(string: "https://upload.wikimedia.org/x.jpg")!, source: "wikipedia", details: .init())
        }
        let ranked = CoverLookup.rankWikipedia([candidate("Ann Nolan", "American actress"), candidate("Inception soundtrack", "2010 soundtrack"),
                                               candidate("Inception", "2010 film by Christopher Nolan")], type: "movie")
        #expect(ranked.map(\.title) == ["Inception", "Inception soundtrack", "Ann Nolan"])
    }

    @Test func shrinksToASmallJPEG() throws {
        let context = try #require(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        let image = try #require(context.makeImage())
        let png = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil); _ = CGImageDestinationFinalize(destination)
        let shrunk = try #require(CoverLookup.shrink(png as Data))
        #expect(shrunk.width == 480 && shrunk.height == 320)
        #expect(shrunk.jpeg.starts(with: [0xFF, 0xD8]))
    }

    @Test func fillsOnlyWhatIsBlank() {
        let result = CoverLookup.filling(["creator": "Me", "year": ""], from: .init(creator: "Frank Herbert", year: "1965", genre: "Science fiction", album: nil))
        #expect(result.values["creator"] == "Me")
        #expect(result.filled == ["year", "genre"])
    }

    @Test func templateAndTraining() throws {
        var counter = 0
        let template = KindForms.mountaineeringTemplate { counter += 1; return "id\(counter)" }
        let categories = try #require(template["categories"]?.array)
        let phases = try #require(template["phases"]?.array)
        #expect(categories.compactMap { $0["name"]?.string } == ["Aerobic", "Leg & glute", "Core stability", "Ankle mobility & balance", "Anaerobic power"])
        #expect(phases.count == 4 && phases[0]["targets"]?["id1"] == "5" && phases[1]["targets"] == [:])
        #expect(KindForms.rows(for: .routine)?.contains { $0.label == "Training" } == false)
        let context = KindForms.Context(trainingCategories: ["Aerobic"])
        #expect(KindForms.rows(for: .routine, context: context)?.contains { $0.label == "Training" } == true)
        #expect(KindForms.rows(for: .exercise, context: context)?.contains { $0.label == "Training" } == true)
        let offer = KindCondition.allOf([.isEmptyList("categories"), .isEmptyList("phases")])
        #expect(offer.holds([:]) && !offer.holds(["phases": [["id": "p"]]]))
    }

    @Test func trainingCategoriesFromPlans() throws {
        let document: JSONValue = [
            "app": "chronicles", "kind": "full-export", "version": 1, "exportedAt": "2026-12-10T12:00:00.000Z",
            "topics": [["id": 3, "name": "Training plan"]],
            "entries": [
                ["id": 1, "content": "<p>Mt Hood</p>", "metadata": ["_taxonomyId": 3, "_customFields": ["categories": [["id": "a", "name": "Aerobic"], ["id": "b", "name": "aerobic"], ["id": "c", "name": "Core"]]]]],
            ],
            "settings": [:],
        ]
        #expect(try ExportParser.parse(document).snapshot.trainingCategories == ["Aerobic", "Core"])
    }
}
