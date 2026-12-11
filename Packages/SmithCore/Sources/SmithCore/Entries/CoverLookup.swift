import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Covers for the media journal, as Chronicles finds them (client/src/services/coverLookup.ts):
/// four fixed catalogues, never an address anyone typed.
///   books    Open Library (search and covers; the cover files redirect to archive.org)
///   music    Apple's iTunes Search API (artwork on mzstatic.com)
///   TV       TVmaze (posters on static.tvmaze.com), then Wikipedia
///   movies   Wikipedia (the article's lead image, the poster)
/// Only the title (and the creator, for books and music) is sent, and only when the person asks.
/// The chosen image is fetched once, shrunk to a small JPEG and kept inside the encrypted entry,
/// so showing it never calls out again.
public enum CoverLookup {
    public static let hosts: Set<String> = [
        "openlibrary.org", "covers.openlibrary.org", "archive.org", "itunes.apple.com",
        "api.tvmaze.com", "static.tvmaze.com", "en.wikipedia.org", "upload.wikimedia.org",
    ]
    /// Hosts whose every subdomain is allowed (archive.org's cover mirrors, Apple's artwork CDN).
    static let hostSuffixes = [".archive.org", ".mzstatic.com"]

    public static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return hosts.contains(host) || hostSuffixes.contains { host.hasSuffix($0) }
    }

    /// What a catalogue says about something, to fill fields left blank.
    public struct Details: Equatable, Sendable {
        public var creator: String?
        public var year: String?
        public var genre: String?
        public var album: String?
    }

    public struct Candidate: Equatable, Sendable {
        public let title: String
        /// "Frank Herbert · 1965", "2010 film by Christopher Nolan"
        public let detail: String
        public let imageURL: URL
        /// "openlibrary", "itunes", "tvmaze" or "wikipedia"
        public let source: String
        public let details: Details
    }

    /// The catalogue's name, for "Filled year from Open Library."
    public static func sourceName(_ source: String) -> String {
        ["openlibrary": "Open Library", "itunes": "Apple’s music catalogue", "tvmaze": "TVmaze", "wikipedia": "Wikipedia"][source] ?? "the catalogue"
    }

    /// Where a type's title is sent, for the note beside Find cover.
    public static func catalogueName(_ type: String) -> String {
        switch type {
        case "book": "Open Library"
        case "music": "Apple’s music catalogue"
        case "tv": "TVmaze (or Wikipedia)"
        default: "Wikipedia"
        }
    }

    static let limit = 6

    // MARK: search addresses

    static func query(_ pairs: [(String, String)]) -> String {
        var components = URLComponents()
        components.queryItems = pairs.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") ?? ""
    }

    static func openLibrarySearch(title: String, author: String) -> URL? {
        var pairs = [("title", title.trimmed), ("limit", "\(limit)"), ("fields", "title,author_name,cover_i,first_publish_year,subject")]
        if !author.trimmed.isEmpty { pairs.append(("author", author.trimmed)) }
        return URL(string: "https://openlibrary.org/search.json?\(query(pairs))")
    }

    static func itunesSearch(title: String, artist: String) -> URL? {
        let term = [title.trimmed, artist.trimmed].filter { !$0.isEmpty }.joined(separator: " ")
        return URL(string: "https://itunes.apple.com/search?\(query([("term", term), ("media", "music"), ("entity", "album,song"), ("limit", "\(limit)")]))")
    }

    /// The 100×100 artwork, asked for at a usable size.
    static func itunesArtwork(_ small: String) -> String {
        small.replacingOccurrences(of: #"/\d+x\d+(bb)?(-\d+)?\.(jpg|png|webp)$"#, with: "/600x600bb.jpg", options: [.regularExpression, .caseInsensitive])
    }

    static func tvmazeSearch(title: String) -> URL? {
        URL(string: "https://api.tvmaze.com/search/shows?\(query([("q", title.trimmed)]))")
    }

    static func wikipediaSearch(title: String, type: String, year: String) -> URL? {
        let kind = type == "tv" ? "TV series" : "film"
        let term = ["intitle:\"\(title.trimmed.replacingOccurrences(of: "\"", with: ""))\"", year.trimmed, kind].filter { !$0.isEmpty }.joined(separator: " ")
        return URL(string: "https://en.wikipedia.org/w/api.php?\(query([("action", "query"), ("list", "search"), ("srsearch", term), ("srlimit", "\(limit * 2)"), ("format", "json")]))")
    }

    /// Wikipedia's own names for a film or show, tried straight.
    static func wikipediaGuesses(title: String, type: String, year: String) -> [String] {
        let name = title.trimmed, when = year.trimmed
        let guesses = type == "tv"
            ? ["\(name) (TV series)", when.isEmpty ? "" : "\(name) (\(when) TV series)", "\(name) (American TV series)", "\(name) (British TV series)", "\(name) (miniseries)", name]
            : ["\(name) (film)", when.isEmpty ? "" : "\(name) (\(when) film)", name]
        return guesses.filter { !$0.isEmpty }
    }

    static func wikipediaSummary(page: String) -> URL? {
        let path = page.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
        return URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(path)")
    }

    // MARK: reading the answers

    static let genreWords = [
        "science fiction", "fantasy", "mystery", "thriller", "romance", "horror", "historical fiction", "literary fiction", "crime",
        "biography", "memoir", "history", "poetry", "self-help", "business", "philosophy", "psychology", "science", "travel", "cooking",
        "humor", "classics", "children's", "young adult", "essays", "graphic novel", "nonfiction", "fiction",
    ]
    static let screenGenres = ["science fiction", "romantic comedy", "comedy-drama", "crime drama", "psychological thriller", "thriller", "horror", "comedy",
                               "drama", "documentary", "animated", "fantasy", "western", "musical", "romance", "action", "adventure", "mystery", "war", "sitcom"]

    static func capitalizedFirst(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// The first Open Library subject that reads as a genre.
    static func genre(fromSubjects subjects: JSONValue?) -> String? {
        let lowered = (subjects?.array ?? []).compactMap(\.string).map { $0.lowercased() }
        for word in genreWords where lowered.contains(where: { $0 == word || $0.hasPrefix(word + " ") || $0.hasSuffix(" " + word) || $0 == word + "s" }) {
            return capitalizedFirst(word)
        }
        return nil
    }

    /// "2010 film by Christopher Nolan" → year, director, genre.
    static func details(fromDescription text: String) -> Details {
        var found = Details()
        if let year = text.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) { found.year = String(text[year]) }
        for pattern in [#"(?:film|movie|series)\s+(?:by|directed by|created by)\s+([^,.;()]+)"#, #"\b(?:directed|created)\s+by\s+([^,.;()]+)"#] {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let range = Range(match.range(at: 1), in: text) {
                found.creator = text[range].trimmingCharacters(in: .whitespaces); break
            }
        }
        let lowered = text.lowercased()
        if let genre = screenGenres.first(where: { lowered.contains($0) }) { found.genre = capitalizedFirst(genre) }
        return found
    }

    static func parseOpenLibrary(_ answer: JSONValue) -> [Candidate] {
        (answer["docs"]?.array ?? []).compactMap { document in
            guard let coverID = document["cover_i"]?.int, let title = document["title"]?.string,
                  let image = URL(string: "https://covers.openlibrary.org/b/id/\(coverID)-L.jpg") else { return nil }
            let authors = (document["author_name"]?.array ?? []).compactMap(\.string).prefix(2).joined(separator: ", ")
            let year = document["first_publish_year"]?.int.map(String.init) ?? ""
            var details = Details()
            if !authors.isEmpty { details.creator = authors }
            if !year.isEmpty { details.year = year }
            details.genre = genre(fromSubjects: document["subject"])
            return Candidate(title: title, detail: [authors, year].filter { !$0.isEmpty }.joined(separator: " · "), imageURL: image, source: "openlibrary", details: details)
        }
    }

    static func parseItunes(_ answer: JSONValue) -> [Candidate] {
        var seen = Set<String>()
        return (answer["results"]?.array ?? []).compactMap { result in
            guard let small = result["artworkUrl100"]?.string, !small.isEmpty,
                  let name = result["collectionName"]?.string ?? result["trackName"]?.string, !name.isEmpty else { return nil }
            let artwork = itunesArtwork(small)
            guard !seen.contains(artwork), let image = URL(string: artwork) else { return nil }
            seen.insert(artwork)
            let artist = result["artistName"]?.string ?? ""
            let year = String((result["releaseDate"]?.string ?? "").prefix(4))
            let isSong = result["wrapperType"]?.string == "track"
            var details = Details()
            if !artist.isEmpty { details.creator = artist }
            if !year.isEmpty { details.year = year }
            details.genre = result["primaryGenreName"]?.string
            if isSong { details.album = result["collectionName"]?.string }
            return Candidate(title: name, detail: [artist, year, isSong ? "Song" : "Album"].filter { !$0.isEmpty }.joined(separator: " · "),
                             imageURL: image, source: "itunes", details: details)
        }
    }

    static func parseTvmaze(_ answer: JSONValue) -> [Candidate] {
        (answer.array ?? []).compactMap { result in
            let show = result["show"]
            guard let name = show?["name"]?.string,
                  let address = show?["image"]?["original"]?.string ?? show?["image"]?["medium"]?.string, let image = URL(string: address) else { return nil }
            let year = String((show?["premiered"]?.string ?? "").prefix(4))
            let channel = show?["network"]?["name"]?.string ?? show?["webChannel"]?["name"]?.string ?? ""
            let genres = (show?["genres"]?.array ?? []).compactMap(\.string).prefix(2).joined(separator: ", ")
            var details = Details()
            if !year.isEmpty { details.year = year }
            if !genres.isEmpty { details.genre = genres }
            return Candidate(title: name, detail: [year, channel, genres].filter { !$0.isEmpty }.joined(separator: " · "), imageURL: image, source: "tvmaze", details: details)
        }
    }

    static func parseWikipediaSearch(_ answer: JSONValue) -> [String] {
        (answer["query"]?["search"]?.array ?? []).compactMap { $0["title"]?.string }
            .filter { !$0.isEmpty && $0.range(of: #"\(disambiguation\)$"#, options: [.regularExpression, .caseInsensitive]) == nil }
    }

    static func parseWikipediaSummary(_ answer: JSONValue) -> Candidate? {
        guard let title = answer["title"]?.string, answer["type"]?.string != "disambiguation" else { return nil }
        // The original when it's poster-sized, else the thumbnail
        let original = answer["originalimage"]?["source"]?.string
        let source = original != nil && (answer["originalimage"]?["width"]?.int ?? 9999) <= 1200 ? original : answer["thumbnail"]?["source"]?.string
        guard let address = source?.split(separator: "?").first, let image = URL(string: String(address)) else { return nil }
        let description = answer["description"]?.string ?? ""
        return Candidate(title: title, detail: description, imageURL: image, source: "wikipedia", details: details(fromDescription: description))
    }

    /// The film or series itself first, then its parts (episodes, seasons, soundtrack), then
    /// anything else, people last (a show's name is often someone's surname).
    static func rankWikipedia(_ candidates: [Candidate], type: String) -> [Candidate] {
        let kindWord = type == "tv" ? #"television|tv series|miniseries|sitcom|anime|web series"# : #"\bfilm\b|movie"#
        func matches(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        func score(_ candidate: Candidate) -> Int {
            let isPart = matches(candidate.detail, #"\b(episode|season|accolades|soundtrack|list of)\b"#) || matches(candidate.title, #"\b(episode|season|accolades|soundtrack|list of)\b"#)
            if matches(candidate.detail, kindWord) && !isPart { return 0 }
            if matches(candidate.detail, #"\b(film|movie|television|tv series|miniseries|series|sitcom|anime|documentary)\b"#) || isPart { return 1 }
            if matches(candidate.detail, #"\b(actor|actress|model|singer|musician|born|politician|footballer|player|writer|author)\b"#) { return 3 }
            return 2
        }
        // Stable: within a score, the order the catalogue gave
        return candidates.enumerated().map { (offset: $0.offset, score: score($0.element), candidate: $0.element) }
            .sorted { $0.score != $1.score ? $0.score < $1.score : $0.offset < $1.offset }
            .map(\.candidate)
    }

    // MARK: network

    /// No cache, no cookies, nothing saved: nothing of the lookup stays on disk.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    public struct NotAllowed: Error {}

    /// The most a catalogue's answer is read to (a search or a summary is a few kilobytes).
    static let maxJSONBytes = 5 * 1024 * 1024
    /// The most a cover image is downloaded to before it is shrunk.
    static let maxCoverBytes = 10 * 1024 * 1024

    static func json(_ url: URL?) async throws -> JSONValue {
        guard let url, isAllowed(url) else { throw NotAllowed() }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try JSONValue.parse(try await download(request, limit: maxJSONBytes))
    }

    /// A body from an allowed host, at most `limit` bytes: the answer must be a 200, and a
    /// redirect must still land on an allowed host (Open Library's covers go to archive.org).
    /// Too large, said up front or found while reading: nothing is kept.
    static func download(_ request: URLRequest, limit: Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url.map(isAllowed) ?? false else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        guard response.expectedContentLength <= Int64(limit) else { bytes.task.cancel(); throw URLError(.dataLengthExceedsMaximum) }
        var body = Data()
        if response.expectedContentLength > 0 { body.reserveCapacity(Int(response.expectedContentLength)) }
        for try await byte in bytes {
            guard body.count < limit else { bytes.task.cancel(); throw URLError(.dataLengthExceedsMaximum) }
            body.append(byte)
        }
        return body
    }

    /// Candidates for a title, as the catalogue ranks them.
    public static func search(type: String, title: String, creator: String, year: String = "") async throws -> [Candidate] {
        guard !title.trimmed.isEmpty else { return [] }
        if type == "book" { return parseOpenLibrary(try await json(openLibrarySearch(title: title, author: creator))).filter { isAllowed($0.imageURL) } }
        if type == "music" { return parseItunes(try await json(itunesSearch(title: title, artist: creator))).filter { isAllowed($0.imageURL) } }
        if type == "tv" {
            // TVmaze has a poster for nearly every show
            let shows = ((try? await json(tvmazeSearch(title: title))).map(parseTvmaze) ?? []).filter { isAllowed($0.imageURL) }
            if !shows.isEmpty { return Array(shows.prefix(limit)) }
        }
        // The article's own name first (a missing one is skipped), then what search turns up
        async let searched = (try? await json(wikipediaSearch(title: title, type: type, year: year))).map(parseWikipediaSearch) ?? []
        let direct = await summaries(wikipediaGuesses(title: title, type: type, year: year))
        let found = direct + (await summaries(Array(await searched.prefix(limit * 2))))
        var seen = Set<String>()
        let unique = found.filter { isAllowed($0.imageURL) && seen.insert($0.title).inserted }
        return Array(rankWikipedia(unique, type: type).prefix(limit))
    }

    /// Each page's summary, looked up together, in the pages' order (a missing one left out).
    static func summaries(_ pages: [String]) async -> [Candidate] {
        await withTaskGroup(of: (Int, Candidate?).self) { group in
            for (index, page) in pages.enumerated() {
                group.addTask { (index, (try? await json(wikipediaSummary(page: page))).flatMap(parseWikipediaSummary)) }
            }
            var hits: [(Int, Candidate)] = []
            for await (index, hit) in group { if let hit { hits.append((index, hit)) } }
            return hits.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// The cover as Chronicles keeps it: {dataUrl, source, width, height}, a JPEG at most 480 on its longest side.
    public static func fetchCover(_ candidate: Candidate) async throws -> JSONValue {
        guard isAllowed(candidate.imageURL) else { throw NotAllowed() }
        let data = try await download(URLRequest(url: candidate.imageURL), limit: maxCoverBytes)
        guard let shrunk = shrink(data) else { throw URLError(.cannotDecodeContentData) }
        return ["dataUrl": .string("data:image/jpeg;base64,\(shrunk.jpeg.base64EncodedString())"), "source": .string(candidate.source),
                "width": .number(Double(shrunk.width)), "height": .number(Double(shrunk.height))]
    }

    static let maxEdge = 480
    static let quality = 0.82

    /// An image made a small JPEG: at most 480 on its longest side, never larger than it was.
    static func shrink(_ data: Data) -> (jpeg: Data, width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxEdge]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (output as Data, image.width, image.height)
    }

    /// The fields a pick fills: only those still blank ("creator", "year"…), and which they were.
    public static func filling(_ values: [String: JSONValue], from details: Details) -> (values: [String: JSONValue], filled: [String]) {
        var updated = values, filled: [String] = []
        for (key, value) in [("creator", details.creator), ("year", details.year), ("genre", details.genre), ("album", details.album)] {
            guard let value, !value.trimmed.isEmpty, (values[key]?.string ?? "").trimmed.isEmpty else { continue }
            updated[key] = .string(value); filled.append(key)
        }
        return (updated, filled)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
