import Foundation

/// The Journal tab's reading of the entries Smith holds (only what Chronicles lets it see):
/// each entry as a line in the journal, the media items as cards, and an entry turned back
/// into the quick entry's form to edit it. Pure: the screens and tests give it the entries.
public enum JournalLibrary {
    /// One entry in the journal list.
    public struct Item: Identifiable, Equatable, Sendable {
        public let id: Int
        public let topicID: Int?
        public let topicName: String
        /// Its name: the kind's name field, else its first line.
        public let title: String
        /// What follows the name, for a line or two under it.
        public let excerpt: String
        public let created: Date
        public let tags: [String]
        public let isFavorite: Bool
        /// Its picture as a data address: Chronicles' copy of its own photo, else a cover found for it.
        public let picture: String?

        public init(id: Int, topicID: Int?, topicName: String, title: String, excerpt: String, created: Date, tags: [String], isFavorite: Bool,
                    picture: String? = nil) {
            self.id = id; self.topicID = topicID; self.topicName = topicName; self.title = title; self.excerpt = excerpt
            self.created = created; self.tags = tags; self.isFavorite = isFavorite; self.picture = picture
        }
    }

    /// The journal, newest first: every entry but Smith's own records and saved chats.
    public static func items(_ entries: [LiveEntry], topics: [Int: String]) -> [Item] {
        entries.compactMap { entry -> Item? in
            let metadata = entry.metadata
            let widget = metadata["_widgetType"]?.string
            if widget == "saved-chat" || widget == WellnessDay.appleHealthWidget { return nil }
            let topicID = ExportParser.topicNumber(metadata)
            let topicName = topicID.flatMap { topics[$0] } ?? "Journal"
            if SmithTopics.which(topicName) != nil || SmithTopics.isLegacyLetters(topicName) { return nil }
            let lines = ExportParser.plainText(fromHTML: entry.content).split(separator: "\n").map(String.init)
            let kind = EntryKind.of(topicName: topicName)
            let named = kind?.nameField.flatMap { metadata["_customFields"]?[$0]?.string }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = named.isEmpty ? (lines.first ?? "") : named
            let rest = lines.first == title ? Array(lines.dropFirst()) : lines
            return Item(id: entry.id, topicID: topicID, topicName: topicName, title: String(title.prefix(200)),
                        excerpt: String(rest.joined(separator: " ").prefix(240)),
                        created: ExportParser.parseISO(entry.createdAt) ?? ExportParser.parseISO(metadata["_createdAt"]?.string ?? "") ?? .distantPast,
                        tags: EntryTags.of(metadata["_customFields"]), isFavorite: metadata["_isFavorite"]?.bool == true,
                        picture: picture(metadata))
        }
        .sorted { $0.created != $1.created ? $0.created > $1.created : $0.id > $1.id }
    }

    /// An entry's picture: Chronicles' copy of its own photo (`_photoCopy`), else a cover found for it.
    public static func picture(_ metadata: JSONValue) -> String? {
        if let jpeg = metadata["_photoCopy"]?["jpeg"]?.string, jpeg.range(of: #"^[A-Za-z0-9+/=]+$"#, options: .regularExpression) != nil {
            return "data:image/jpeg;base64,\(jpeg)"
        }
        let cover = metadata["_customFields"]?["cover"]?["dataUrl"]?.string
        return cover?.hasPrefix("data:image/") == true ? cover : nil
    }

    /// A picture's bytes, from its data address.
    public static func pictureData(_ dataURL: String?) -> Data? {
        guard let dataURL, let comma = dataURL.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    }

    /// Newest first, or oldest first.
    public static func sorted(_ items: [Item], newestFirst: Bool) -> [Item] {
        newestFirst ? items : items.reversed()
    }

    /// The journal narrowed: to a topic, to entries with a tag, to words in the name or text.
    public static func filter(_ items: [Item], topicID: Int? = nil, tag: String? = nil, search: String = "") -> [Item] {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return items.filter { item in
            if let topicID, item.topicID != topicID { return false }
            if let tag, !item.tags.contains(where: { EntryTags.same($0, tag) }) { return false }
            let haystack = "\(item.title) \(item.excerpt) \(item.tags.joined(separator: " "))".lowercased()
            return words.allSatisfy(haystack.contains)
        }
    }

    /// How many entries each topic has.
    public static func counts(_ items: [Item]) -> [Int: Int] {
        Dictionary(items.compactMap(\.topicID).map { ($0, 1) }, uniquingKeysWith: +)
    }

    // MARK: media

    /// One card on the media shelf.
    public struct MediaCard: Identifiable, Equatable, Sendable {
        public let id: Int
        public let title: String
        /// book, movie, tv or music
        public let type: String
        public let genre: String
        public let creator: String
        public let rating: Double
        public let progress: Int
        public let shelf: String
        /// Its cover as Chronicles keeps it (a data address), when it has one.
        public let coverDataURL: String?
        public let created: Date

        public init(id: Int, title: String, type: String, genre: String, creator: String, rating: Double, progress: Int,
                    shelf: String, coverDataURL: String?, created: Date) {
            self.id = id; self.title = title; self.type = type; self.genre = genre; self.creator = creator; self.rating = rating
            self.progress = progress; self.shelf = shelf; self.coverDataURL = coverDataURL; self.created = created
        }

        /// "Film", "Book", "Series", "Music": what the card calls its type.
        public var typeWord: String { ["book": "Book", "movie": "Film", "tv": "Series", "music": "Music"][type] ?? "Book" }
        /// "Film · Sci-Fi"
        public var subtitle: String { [typeWord, genre].filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    /// The shelves to show, by Chronicles' names across every type (shelfFilterLabel).
    public static let shelves = [KindOption("current", "Active"), KindOption("want", "Want to"), KindOption("done", "Finished"),
                                 KindOption("paused", "Paused"), KindOption("dnf", "Didn’t finish")]

    /// The media entries as cards, newest first, of one type or all, on one shelf or all.
    public static func media(_ entries: [LiveEntry], topics: [Int: String], type: String? = nil, shelf: String? = nil) -> [MediaCard] {
        entries.compactMap { entry -> MediaCard? in
            guard let topicID = ExportParser.topicNumber(entry.metadata), EntryKind.of(topicName: topics[topicID]) == .media else { return nil }
            let fields = entry.metadata["_customFields"] ?? [:]
            let itemType = fields["mediaType"]?.string ?? "book"
            if let type, itemType != type { return nil }
            if let shelf, (fields["shelf"]?.string ?? "") != shelf { return nil }
            let named = (fields["mediaTitle"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let firstLine = ExportParser.plainText(fromHTML: entry.content).split(separator: "\n").first.map(String.init) ?? ""
            let rating = fields["rating"]?.double ?? Double(fields["rating"]?.string ?? "") ?? 0
            let progress = fields["progress"]?.int ?? Int(fields["progress"]?.string ?? "") ?? 0
            // Their own photo first (Chronicles' copy of it, as it keeps the bucket's keys to itself), else the cover found
            let photo = entry.metadata["_photoCopy"]?["jpeg"]?.string.flatMap { jpeg in
                jpeg.range(of: #"^[A-Za-z0-9+/=]+$"#, options: .regularExpression) != nil ? "data:image/jpeg;base64,\(jpeg)" : nil
            }
            let cover = photo ?? fields["cover"]?["dataUrl"]?.string
            return MediaCard(id: entry.id, title: named.isEmpty ? firstLine : named, type: itemType,
                             genre: fields["genre"]?.string ?? "", creator: fields["creator"]?.string ?? "",
                             rating: max(0, min(5, (rating * 2).rounded() / 2)), progress: max(0, min(100, progress)),
                             shelf: fields["shelf"]?.string ?? "",
                             coverDataURL: cover?.hasPrefix("data:image/") == true ? cover : nil,
                             created: ExportParser.parseISO(entry.createdAt) ?? .distantPast)
        }
        .sorted { $0.created != $1.created ? $0.created > $1.created : $0.id > $1.id }
    }

    // MARK: editing

    /// An entry as the quick entry's form holds it: its writing as lines, its tags, its own fields
    /// (by field id) and its kind's fields. Media keeps its tags among its fields; any other topic
    /// has them as the entry's tags.
    public static func formValues(_ entry: LiveEntry, topicName: String) -> (text: String, tags: [String], fieldValues: [String: JSONValue], kindFields: [String: JSONValue]) {
        let customFields = entry.metadata["_customFields"]?.object ?? [:]
        let isMedia = EntryKind.of(topicName: topicName) == .media
        var kindFields = customFields
        if !isMedia { kindFields["tags"] = nil }
        kindFields["_userFields"] = nil
        return (ExportParser.plainText(fromHTML: entry.content), isMedia ? [] : EntryTags.of(entry.metadata["_customFields"]),
                customFields["_userFields"]?.object ?? [:], kindFields)
    }

    /// An entry edited in the form, as it is saved: the form's text and fields over what the
    /// entry had. Its formatting stays when its words weren't changed; anything the form doesn't
    /// show (pictures, Hide from AI, favourite, links, a cover…) is kept as it was.
    public static func edited(_ original: LiveEntry, input: EntryInput, fields: [TopicField], now: Date = Date()) -> EntryComposer.Composed? {
        guard let composed = EntryComposer.compose(input, fields: fields, now: now) else { return nil }
        var metadata = original.metadata.object ?? [:]
        var customFields = metadata["_customFields"]?.object ?? [:]
        let newFields = composed.metadata["_customFields"]?.object ?? [:]
        // What the form manages is replaced; the rest stays
        if EntryKind.of(topicName: input.topicName) == nil || EntryKind.of(topicName: input.topicName) == .media {
            customFields["tags"] = nil
        }
        customFields["_userFields"] = nil
        customFields.merge(newFields) { _, edited in edited }
        metadata["_customFields"] = customFields.isEmpty ? nil : .object(customFields)
        metadata["_taxonomyId"] = composed.metadata["_taxonomyId"]
        let sameWords = ExportParser.plainText(fromHTML: original.content) == ExportParser.plainText(fromHTML: composed.content)
        return EntryComposer.Composed(content: sameWords ? original.content : composed.content, metadata: .object(metadata))
    }
}
