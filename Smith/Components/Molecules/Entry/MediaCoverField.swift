import SwiftUI
import ImageIO
import SmithCore

/// A media item's cover, as Chronicles' media form has it: the cover (or the type's mark until
/// there is one), "Find cover & details", which looks the title up in that type's catalogue,
/// keeps a small copy of the first cover found and fills the details still blank, and the
/// other covers found, to pick instead. What is sent where is said under it.
struct MediaCoverField: View {
    /// The title (the writing's first line), the type and the details so far.
    let title: String
    @Binding var values: [String: JSONValue]
    let shown: [String: JSONValue]
    @State private var isSearching = false
    @State private var found: [(candidate: CoverLookup.Candidate, cover: JSONValue)] = []
    @State private var note = ""

    private var type: String { shown["mediaType"]?.string ?? "book" }
    private var creatorLabel: String { KindForms.mediaTypes.first { $0.value == type }?.creator ?? "Author" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                coverBox(shown["cover"], size: 96)
                VStack(alignment: .leading, spacing: 10) {
                    Button(action: find) {
                        HStack(spacing: 8) {
                            if isSearching { ProgressView().controlSize(.small) }
                            Text(verbatim: isSearching ? "Looking…" : shown["cover"]?["dataUrl"] != nil ? "Look up again" : "Find cover & details")
                        }
                        .font(Theme.openSans(15, weightValue: 500))
                        .foregroundStyle(title.isEmpty ? EntryStyle.textMuted : EntryStyle.accent)
                    }
                    .buttonStyle(.plain).disabled(title.isEmpty || isSearching)
                    .help(title.isEmpty ? "Type a title first" : "")
                    if shown["cover"]?["dataUrl"] != nil {
                        Button { values["cover"] = .null; found = []; note = "" } label: {
                            Text(verbatim: "Remove cover").font(Theme.openSans(15)).foregroundStyle(EntryStyle.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if found.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(Array(found.enumerated()), id: \.offset) { _, choice in
                            let isChosen = choice.cover["dataUrl"] == shown["cover"]?["dataUrl"]
                            Button { choose(choice) } label: {
                                coverBox(choice.cover, size: 64)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(isChosen ? EntryStyle.accent : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(choice.candidate.title), \(choice.candidate.detail)")
                            .accessibilityAddTraits(isChosen ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            if !note.isEmpty {
                Text(verbatim: note).font(Theme.openSans(14)).foregroundStyle(EntryStyle.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: "Find cover & details sends the title\(sendsCreator ? " and \(creatorLabel.lowercased())" : "") to \(CoverLookup.catalogueName(type)), fills the empty details from what comes back (nothing you typed is changed) and keeps a small copy of the cover in this entry.")
                .font(Theme.openSans(13)).foregroundStyle(EntryStyle.textMuted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Books and music are looked up with their creator too.
    private var sendsCreator: Bool { (type == "book" || type == "music") && !(shown["creator"]?.string ?? "").isEmpty }

    @ViewBuilder
    private func coverBox(_ cover: JSONValue?, size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if let image = Self.image(cover?["dataUrl"]?.string) {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: ["book": "book", "movie": "film", "tv": "tv", "music": "headphones"][type] ?? "book")
                    .font(.system(size: size * 0.32, weight: .ultraLight)).foregroundStyle(EntryStyle.textMuted)
            }
        }
        .frame(width: type == "music" ? size : size * 0.7, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(EntryStyle.borderCard, lineWidth: 1))
    }

    /// A cover kept as a data address, drawn.
    static func image(_ dataURL: String?) -> CGImage? {
        guard let dataURL, let comma = dataURL.firstIndex(of: ","),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func find() {
        let lookupType = type, creator = shown["creator"]?.string ?? "", year = shown["year"]?.string ?? ""
        isSearching = true; note = ""; found = []
        Task {
            defer { isSearching = false }
            do {
                let candidates = try await CoverLookup.search(type: lookupType, title: title, creator: lookupType == "book" || lookupType == "music" ? creator : "", year: year)
                // Each cover fetched and made small, together, in the catalogue's order
                let fetched = await withTaskGroup(of: (Int, CoverLookup.Candidate, JSONValue?).self) { group in
                    for (index, candidate) in candidates.enumerated() {
                        group.addTask { (index, candidate, try? await CoverLookup.fetchCover(candidate)) }
                    }
                    var covers: [(Int, CoverLookup.Candidate, JSONValue)] = []
                    for await (index, candidate, cover) in group { if let cover { covers.append((index, candidate, cover)) } }
                    return covers.sorted { $0.0 < $1.0 }.map { (candidate: $0.1, cover: $0.2) }
                }
                guard let first = fetched.first else { note = "No cover found for that title."; return }
                found = fetched
                choose(first)
            } catch {
                note = "Couldn’t reach \(CoverLookup.catalogueName(lookupType)). Try again in a moment."
            }
        }
    }

    private func choose(_ choice: (candidate: CoverLookup.Candidate, cover: JSONValue)) {
        values["cover"] = choice.cover
        let filling = CoverLookup.filling(shown, from: choice.candidate.details)
        for key in filling.filled { values[key] = filling.values[key] }
        let names = filling.filled.map { $0 == "creator" ? creatorLabel.lowercased() : $0 }
        note = names.isEmpty ? "" : "Filled \(Self.listWords(names)) from \(CoverLookup.sourceName(choice.candidate.source))."
    }

    /// "year", "year and genre", "author, year and genre"
    static func listWords(_ words: [String]) -> String {
        guard words.count > 1 else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " and " + (words.last ?? "")
    }
}
