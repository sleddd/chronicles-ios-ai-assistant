import Foundation

/// Today's headlines from the newsrooms' own RSS feeds (BBC News and NPR): free, no account or
/// key, and the same whichever AI service Smith uses. Nothing of theirs is sent: each request is
/// a plain fetch of a public feed.
public enum NewsFeeds {
    public struct Feed: Sendable { public let source: String; public let url: URL }
    public struct Item: Sendable, Equatable {
        public var title: String
        public var summary: String
        public var published: Date?
        public var source: String
    }

    private static func bbc(_ path: String) -> Feed { Feed(source: "BBC", url: URL(string: "https://feeds.bbci.co.uk/\(path)/rss.xml")!) }
    private static func npr(_ id: Int) -> Feed { Feed(source: "NPR", url: URL(string: "https://feeds.npr.org/\(id)/rss.xml")!) }

    /// Each topic and where its headlines come from.
    public static let topics: [(name: String, feeds: [Feed])] = [
        ("top", [bbc("news"), npr(1001)]),
        ("world", [bbc("news/world"), npr(1004)]),
        ("us", [npr(1003), bbc("news/world/us_and_canada")]),
        ("business", [bbc("news/business"), npr(1006)]),
        ("technology", [bbc("news/technology"), npr(1019)]),
        ("science", [bbc("news/science_and_environment"), npr(1007)]),
        ("health", [bbc("news/health"), npr(1128)]),
        ("entertainment", [bbc("news/entertainment_and_arts"), npr(1008)]),
        ("sport", [bbc("sport"), npr(1055)]),
        ("formula1", [bbc("sport/formula1")]),
        ("football", [bbc("sport/football")]),
        ("tennis", [bbc("sport/tennis")]),
        ("golf", [bbc("sport/golf")]),
        ("cricket", [bbc("sport/cricket")]),
    ]

    /// The items of an RSS feed, in the order given. Anything that isn't an RSS item is ignored.
    public static func parse(_ data: Data, source: String) -> [Item] {
        let reader = RSSReader(source: source)
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        parser.parse()
        return reader.items
    }

    private final class RSSReader: NSObject, XMLParserDelegate {
        let source: String
        var items: [Item] = []
        private var inItem = false
        private var field: String?
        private var text = ""
        private var current = Item(title: "", summary: "", published: nil, source: "")
        init(source: String) { self.source = source }

        private static let dates: [DateFormatter] = ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z"].map {
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = $0; return formatter
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "item" { inItem = true; current = Item(title: "", summary: "", published: nil, source: source) }
            else if inItem, ["title", "description", "pubDate"].contains(name) { field = name; text = "" }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if field != nil { text += string } }
        func parser(_ parser: XMLParser, foundCDATA block: Data) { if field != nil { text += String(decoding: block, as: UTF8.self) } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "item" {
                inItem = false
                if !current.title.isEmpty { items.append(current) }
            } else if name == field {
                let clean = ExportParser.plainText(fromHTML: text).split(whereSeparator: \.isNewline).joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                switch name {
                case "title": current.title = String(clean.prefix(300))
                case "description": current.summary = String(clean.prefix(400))
                default: current.published = Self.dates.lazy.compactMap { $0.date(from: clean) }.first
                }
                field = nil
            }
        }
    }

    /// The headlines as Smith is given them: newest first, each source's own story once.
    public static func text(_ items: [Item], topic: String, now: Date, query: String?, limit: Int = 14) -> String {
        var seen = Set<String>()
        var list = items.filter { seen.insert($0.title.lowercased()).inserted }
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        // Not days-old stories when today's are there
        let recent = list.filter { ($0.published.map { now.timeIntervalSince($0) } ?? 0) < 36 * 3600 }
        if recent.count >= 5 { list = recent }
        if let loweredQuery = query?.lowercased(), !loweredQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            let words = loweredQuery.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 1 }
            list = list.filter { item in
                let searchText = (item.title + " " + item.summary).lowercased()
                return words.contains { searchText.contains($0) }
            }
            if list.isEmpty { return "No \(topic) headline mentions \"\(loweredQuery)\" right now." }
        }
        guard !list.isEmpty else { return "No \(topic) headlines came back." }
        let relativeFormatter = RelativeDateTimeFormatter()
        relativeFormatter.unitsStyle = .short
        return "\(topic.prefix(1).uppercased() + topic.dropFirst()) headlines:\n" + list.prefix(limit).map { item in
            let when = item.published.map { " (\(item.source), \(relativeFormatter.localizedString(for: $0, relativeTo: now)))" } ?? " (\(item.source))"
            return "- \(item.title)\(when)" + (item.summary.isEmpty ? "" : ": \(item.summary)")
        }.joined(separator: "\n")
    }

    /// Feeds fetched in the last ten minutes aren't fetched again.
    private actor Cache {
        var kept: [URL: (at: Date, items: [Item])] = [:]
        func get(_ url: URL, now: Date) -> [Item]? { kept[url].flatMap { now.timeIntervalSince($0.at) < 600 ? $0.items : nil } }
        func put(_ url: URL, _ items: [Item], now: Date) { kept[url] = (now, items) }
    }
    private static let cache = Cache()

    /// A topic's headlines, fetched now (or from the last ten minutes). Feeds that fail are left out.
    public static func fetch(topic: String, now: Date = Date()) async -> [Item] {
        let feeds = topics.first { $0.name == topic }?.feeds ?? topics[0].feeds
        return await withTaskGroup(of: [Item].self) { group in
            for feed in feeds {
                group.addTask {
                    if let kept = await cache.get(feed.url, now: now) { return kept }
                    var request = URLRequest(url: feed.url, timeoutInterval: 10)
                    request.setValue("Smith", forHTTPHeaderField: "User-Agent")
                    guard let (data, response) = try? await URLSession.shared.data(for: request),
                          (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
                    let items = parse(data, source: feed.source)
                    if !items.isEmpty { await cache.put(feed.url, items, now: now) }
                    return items
                }
            }
            var all: [Item] = []
            for await items in group { all += items }
            return all
        }
    }
}

/// Today's news headlines, from BBC News and NPR.
public struct NewsTool: LocalTool {
    let fetch: @Sendable (String) async -> [NewsFeeds.Item]
    let now: @Sendable () -> Date
    public init(fetch: @escaping @Sendable (String) async -> [NewsFeeds.Item] = { await NewsFeeds.fetch(topic: $0) },
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.fetch = fetch; self.now = now
    }
    public var name: String { "news" }
    /// Headlines are written by people outside this conversation.
    public var readsUntrustedText: Bool { true }
    public var description: String {
        "Today's news headlines with a line about each, from BBC News and NPR, newest first and with how long ago each was "
            + "published: the top stories, a section, or a sport (Formula 1, football, tennis, golf, cricket). Words narrow it "
            + "to the headlines that mention them, such as a team, a person or an event. Race and match results are in the "
            + "sport headlines once they're reported."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "topic": ["type": "string", "enum": .array(NewsFeeds.topics.map { .string($0.name) }), "description": "Default top"],
            "query": ["type": "string", "description": "Words a headline must mention. Optional."],
        ], "additionalProperties": false]
    }
    public func run(_ input: JSONValue) async throws -> String {
        let topic = input["topic"]?.string.flatMap { askedTopic in NewsFeeds.topics.contains { $0.name == askedTopic } ? askedTopic : nil } ?? "top"
        let items = await fetch(topic)
        guard !items.isEmpty else { return "The news feeds couldn't be reached just now." }
        return NewsFeeds.text(items, topic: topic == "formula1" ? "Formula 1" : topic == "us" ? "US" : topic, now: now(), query: input["query"]?.string)
    }
}
