import Foundation

/// Chronicles' background photos, by the ids its wallpaper setting uses (client/src/utils/wallpapers.ts):
/// a letter writer's picture is one of these. Served from the Chronicles server, a small one under thumbs/.
public enum ChroniclesWallpapers {
    public static let ids = [
        "own-4d55c7f5-19c5-4921-9dad-be2b7720b1ac", "own-04da7d03-6dde-4422-a0f9-76f9d365a8ba", "own-12-sunset-dock",
        "own-23800b7b-eaf9-469a-b95c-2e10519f0ded", "own-37030bbf-4088-4fa3-b248-74ce2e6694b3", "own-8b03fbb5-b64e-4504-a678-1bc62378244b",
        "own-9a04f8c0-db99-427c-93f1-568c01c354c9", "own-9b76a2e7-679d-4b73-bdb7-3cc028b2d9b5", "own-a1c13867-4af6-443f-a95e-3bb5d13f5d74",
        "own-autumn-serenity-in-a-zen-rock-garden-4", "own-e2cf6b93-8fb1-4858-b70b-c8f2e6e12173", "own-misty-coastal-bay-with-rocky-shores-6",
        "own-misty-evergreen-mountainscape-3", "own-misty-mountain-meadow-at-sunrise-4", "own-misty-mountain-river-at-golden-dawn-5",
        "own-misty-mountain-valley-at-sunrise-1", "own-misty-woodland-stream-and-cascades-2", "own-serene-stack-of-river-stones-6",
        "own-tranquil-teal-coastline-at-dawn-3", "own-tropical-paradise-with-mountain-coastline-1", "own-tropical-pavilion-zen-retreat-5",
        "own-tropical-rainforest-waterfall-oasis-2",
    ]

    /// The photo, full size or its thumbnail, on a Chronicles server (https only; nil for an unknown id).
    public static func address(_ id: String, server: String, thumbnail: Bool = false) -> URL? {
        guard ids.contains(id), let base = URL(string: server), base.scheme == "https" || base.host == "localhost" else { return nil }
        let folder = thumbnail ? base.appendingPathComponent("wallpapers").appendingPathComponent("thumbs") : base.appendingPathComponent("wallpapers")
        return folder.appendingPathComponent("\(id).jpg")
    }
}

/// A letter's short title, asked for once the letter is written.
public enum LetterTitles {
    public static let maxLength = 60

    /// The request: two to four words, nothing else.
    public static func request(letter: String, model: ClaudeModel) -> ClaudeRequest {
        ClaudeRequest(model: model, maxTokens: 30, effort: "low",
                      system: [SystemBlock("You give a letter a short title. Answer with the title only: two to four words, no quotation marks, no full stop.")],
                      messages: [["role": "user", "content": .string("The letter:\n\n\(letter.prefix(4000))")]])
    }

    /// The answer made a title: one line, no quotes or "Title:", at most six words; nil when nothing usable came back.
    public static func clean(_ answer: String) -> String? {
        // (No emoji in a letter, its title included)
        var line = LetterMemory.withoutEmoji(answer).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        line = line.replacingOccurrences(of: #"^\s*title\s*:\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        line = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’*#.").union(.whitespaces))
        let words = line.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty, words.count <= 6 else { return nil }
        return String(words.joined(separator: " ").prefix(maxLength))
    }
}

/// The Letters inbox's reading of the letters: titles, first lines, and who wrote them.
public enum LetterLibrary {
    /// Its title, or (a letter from before titles) its first words after the greeting.
    public static func title(_ letter: Letter) -> String {
        if let title = letter.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
        let words = body(letter).split(whereSeparator: \.isWhitespace).prefix(5).joined(separator: " ")
        return words.isEmpty ? "A letter" : words + "…"
    }

    /// The letter without its greeting line ("Atlas," / "Dear you,").
    public static func body(_ letter: Letter) -> String {
        let lines = letter.text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = lines.first else { return "" }
        let isGreeting = first.count <= 40 && (first.hasSuffix(",") || first.hasSuffix("—"))
        return (isGreeting ? lines.dropFirst() : lines[...]).joined(separator: "\n")
    }

    /// A line of it for the list.
    public static func excerpt(_ letter: Letter) -> String {
        String(body(letter).replacingOccurrences(of: "\n", with: " ").prefix(140))
    }

    public enum Sort: String, CaseIterable, Sendable { case newest, oldest
        public var title: String { self == .newest ? "Newest" : "Oldest" }
    }

    /// The letters shown: favourites only or all, from one writer or all, newest or oldest first.
    public static func shown(_ letters: [Letter], favoritesOnly: Bool = false, writer: UUID? = nil, sort: Sort = .newest) -> [Letter] {
        letters.filter { (!favoritesOnly || $0.isFavorite) && (writer == nil || $0.writer == writer) }
            .sorted { sort == .newest ? $0.date > $1.date : $0.date < $1.date }
    }

    /// The letters with every word looked for in their title or text (case aside); all of them for no words.
    public static func matching(_ letters: [Letter], search: String) -> [Letter] {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return letters }
        return letters.filter { letter in
            let haystack = "\(title(letter)) \(letter.text)".lowercased()
            return words.allSatisfy(haystack.contains)
        }
    }

    /// How many letters each writer has.
    public static func counts(_ letters: [Letter]) -> [UUID: Int] {
        Dictionary(letters.map { ($0.writer, 1) }, uniquingKeysWith: +)
    }
}
