import Testing
import Foundation
@testable import SmithCore

@Suite struct JournalLibraryTests {
    let topics = [1: "Journal", 2: "Task", 3: "Media", 4: "AI Memory"]

    func entry(_ id: Int, _ content: String, _ metadata: JSONValue, created: String = "2026-12-01T10:00:00.000Z") -> LiveEntry {
        LiveEntry(id: id, content: content, metadata: metadata, createdAt: created, updatedAt: created)
    }

    @Test func journalNewestFirstWithoutSmithsOwn() {
        let entries = [
            entry(1, "<p>Walk by the river</p><p>Cold but bright</p>", ["_taxonomyId": 1, "_customFields": ["tags": ["walks"]]]),
            entry(2, "<p>Call the vet</p>", ["_taxonomyId": 2, "_customFields": ["taskDescription": "Call the vet"]], created: "2026-12-05T10:00:00.000Z"),
            entry(3, "<p>A memory</p>", ["_taxonomyId": 4]),
            entry(4, "<p>chat</p>", ["_taxonomyId": 1, "_widgetType": "saved-chat"]),
        ]
        let items = JournalLibrary.items(entries, topics: topics)
        #expect(items.map(\.id) == [2, 1])
        #expect(items[1].title == "Walk by the river" && items[1].excerpt == "Cold but bright" && items[1].tags == ["walks"])
        #expect(JournalLibrary.filter(items, topicID: 1).map(\.id) == [1])
        #expect(JournalLibrary.filter(items, tag: "WALKS").map(\.id) == [1])
        #expect(JournalLibrary.filter(items, search: "vet call").map(\.id) == [2])
        #expect(JournalLibrary.counts(items) == [1: 1, 2: 1])
    }

    @Test func entryPictures() {
        #expect(JournalLibrary.picture(["_photoCopy": ["jpeg": "QUJD"]]) == "data:image/jpeg;base64,QUJD")
        #expect(JournalLibrary.picture(["_customFields": ["cover": ["dataUrl": "data:image/jpeg;base64,Rk9V"]]]) == "data:image/jpeg;base64,Rk9V")
        #expect(JournalLibrary.picture(["_customFields": ["cover": ["dataUrl": "https://elsewhere/x.jpg"]]]) == nil)
        #expect(JournalLibrary.pictureData("data:image/jpeg;base64,QUJD") == Data("ABC".utf8))
    }

    @Test func mediaCards() {
        let entries = [
            entry(5, "<p>Arrival</p>", ["_taxonomyId": 3, "_customFields": ["mediaTitle": "Arrival", "mediaType": "movie", "genre": "Sci-Fi",
                                                                             "rating": 4.9, "progress": 30, "cover": ["dataUrl": "data:image/jpeg;base64,AA=="]]]),
            entry(6, "<p>Dune</p>", ["_taxonomyId": 3, "_customFields": ["mediaType": "book", "cover": ["dataUrl": "https://elsewhere/x.jpg"]]]),
            entry(7, "<p>My copy</p>", ["_taxonomyId": 3, "_photoCopy": ["source": "img/a", "jpeg": "QUJD"],
                                        "_customFields": ["mediaType": "book", "cover": ["dataUrl": "data:image/jpeg;base64,Rk9V"]]]),
        ]
        let cards = JournalLibrary.media(entries, topics: topics)
        #expect(cards.count == 3)
        // Their own photo before the cover found
        #expect(cards.first { $0.id == 7 }?.coverDataURL == "data:image/jpeg;base64,QUJD")
        let arrival = cards.first { $0.id == 5 }
        #expect(arrival?.subtitle == "Film · Sci-Fi" && arrival?.rating == 5 && arrival?.progress == 30 && arrival?.coverDataURL != nil)
        #expect(cards.first { $0.id == 6 }?.coverDataURL == nil)
        #expect(Set(JournalLibrary.media(entries, topics: topics, type: "book").map(\.id)) == [6, 7])
        #expect(JournalLibrary.media(entries, topics: topics, shelf: "current").isEmpty)
    }

    @Test func editingKeepsWhatTheFormDoesntShow() throws {
        let original = entry(7, "<p><strong>Walk</strong> by the river</p>",
                             ["_taxonomyId": 1, "_aiHidden": true, "_images": ["k1"], "_createdAt": "2026-12-01T10:00:00.000Z",
                              "_customFields": ["tags": ["walks"], "somethingElse": 1]])
        let form = JournalLibrary.formValues(original, topicName: "Journal")
        #expect(form.text == "Walk by the river" && form.tags == ["walks"])

        // Only the tags changed: the formatting stays
        let retagged = try #require(JournalLibrary.edited(original, input: EntryInput(topicID: 1, topicName: "Journal", text: form.text, tags: ["river"]), fields: []))
        #expect(retagged.content == original.content)
        #expect(retagged.metadata["_customFields"]?["tags"] == ["river"])
        #expect(retagged.metadata["_customFields"]?["somethingElse"] == 1)
        #expect(retagged.metadata["_aiHidden"] == true && retagged.metadata["_images"] == ["k1"])

        // The words changed: the new text, and no tags left when they were all taken off
        let rewritten = try #require(JournalLibrary.edited(original, input: EntryInput(topicID: 1, topicName: "Journal", text: "A long walk"), fields: []))
        #expect(rewritten.content == "<p>A long walk</p>")
        #expect(rewritten.metadata["_customFields"]?["tags"] == nil)
    }
}
