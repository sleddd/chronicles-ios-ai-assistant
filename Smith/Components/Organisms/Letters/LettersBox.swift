import SwiftUI
import SmithCore

/// Every letter you've sent and received, newest first.
struct LettersBox: View {
    @Environment(AppModel.self) private var app
    var onClose: () -> Void = {}
    @State private var favoritesOnly = false
    @State private var search = ""
    @State private var expanded: Set<UUID> = []
    @State private var confirmDelete: Letter?
    /// The letter being read aloud (for its loading / stop button).
    @State private var hearingID: UUID?
    /// The letters to show, newest first. Sorted and searched when the letters, the search
    /// or the filter change, not each time the page is redrawn.
    @State private var shown: [Letter] = []
    @State private var total = 0
    @State private var favorites = 0

    private func refresh() {
        let all = app.store.letters.sorted { $0.date > $1.date }
        total = all.count
        favorites = all.count(where: \.isFavorite)
        shown = all.filter { letter in
            (!favoritesOnly || letter.isFavorite) && (search.isEmpty
                || letter.text.localizedCaseInsensitiveContains(search) || (letter.yourMessage ?? "").localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        let name = app.store.settings.letterName
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("Letters box").font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.soft)
                        .frame(width: 44, height: 44).overlay(Circle().stroke(.white.opacity(0.13)))
                }
                .buttonStyle(.tap).help("Back to letters").accessibilityLabel("Back to letters")
            }
            HStack(spacing: 14) {
                SearchPill(text: $search, prompt: "Search letters", radius: 16)
                // All / favourites
                HStack(spacing: 4) {
                    filterPill(Text("All \(total)"), on: !favoritesOnly) { favoritesOnly = false }
                    filterPill(Text("\(Image(systemName: "heart.fill")) \(favorites)"), on: favoritesOnly) { favoritesOnly = true }
                        .accessibilityLabel("Favorites, \(favorites)")
                }
                .padding(4)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.09)))
            }
            ScrollView {
                // Built as they scroll into view: every letter ever received is kept
                LazyVStack(spacing: 30) {
                    if shown.isEmpty {
                        Text(total == 0 ? "Letters you send and receive will be here." : "No letters match.")
                            .font(Theme.rounded(15)).foregroundStyle(Theme.dim).padding(.top, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(shown) { letter in card(letter, name: name) }
                }
                // A little room between the search row and the first letter
                .padding(.top, 10)
            }
            .scrollIndicators(.hidden)
        }
        .alert("Delete this letter?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) { if let letter = confirmDelete { app.store.deleteLetter(letter.id) }; confirmDelete = nil }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: { Text("It’s removed from this device and, after the next sync, from your other one.") }
        .onDisappear { if hearingID != nil { app.voice.stopSpeaking() } }
        .onChange(of: app.store.letters, initial: true) { refresh() }
        .onChange(of: search) { refresh() }
        .onChange(of: favoritesOnly) { refresh() }
    }

    private func filterPill(_ label: Text, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label.font(Theme.rounded(13, .medium)).foregroundStyle(on ? Theme.teal : Theme.soft)
                .padding(.horizontal, 12).frame(height: 32)
                .background(on ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.tap)
    }

    /// The letter's paragraphs (split at blank lines).
    private func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private func card(_ letter: Letter, name: String) -> some View {
        let open = expanded.contains(letter.id)
        let letterParagraphs = paragraphs(letter.text)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 20) {
                Text(letter.date.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.rounded(13, .medium)).foregroundStyle(Theme.dim)
                Spacer()
                Button { app.store.setFavorite(letter.id, !letter.isFavorite) } label: {
                    Image(systemName: letter.isFavorite ? "heart.fill" : "heart").foregroundStyle(letter.isFavorite ? Theme.magenta : Theme.soft)
                }.buttonStyle(.tap).help(letter.isFavorite ? "Unfavorite" : "Favorite").accessibilityLabel(letter.isFavorite ? "Unfavorite" : "Favorite")
                HearButton(busy: hearingID == letter.id && app.voice.state == .speaking,
                           loading: hearingID == letter.id && app.voice.preparing, compact: true) {
                    hearingID = letter.id
                    app.voice.preview(app.henrySpeaker, text: letter.text)
                } stop: { app.voice.stopSpeaking() }
                .foregroundStyle(hearingID == letter.id && app.voice.state == .speaking ? Theme.teal : Theme.soft)
                CopyButton(text: letter.text, compact: true).foregroundStyle(Theme.soft)
                Button { confirmDelete = letter } label: { Image(systemName: "trash") }.buttonStyle(.tap).foregroundStyle(Theme.soft)
                    .help("Delete").accessibilityLabel("Delete this letter")
            }
            .font(.system(size: 14))
            // Room between the row of icons and where the letters begin
            .padding(.bottom, 14)
            if let yourMessage = letter.yourMessage {
                Caption("You wrote", size: 9, color: Theme.faint)
                Text(yourMessage).font(Theme.serif(14)).italic().foregroundStyle(Theme.dim).lineSpacing(9)
                    .lineLimit(open ? nil : 3)
                // Theirs above the line, the letter that came back below it
                Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.vertical, 12)
                Caption("\(name) wrote back", size: 9, color: Theme.faint)
            }
            if hearingID == letter.id && app.voice.preparing { VoiceLoading(name: name) }
            // Closed: the greeting and the start of the letter; open: all of it
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array((open ? letterParagraphs : Array(letterParagraphs.prefix(2))).enumerated()), id: \.offset) { paragraphIndex, paragraph in
                    Text(paragraph).font(Theme.serif(15)).italic().lineSpacing(10)
                        .lineLimit(open || paragraphIndex == 0 ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            if letterParagraphs.count > 1 || letter.text.count > 200 {
                // An arrow, no words: down opens the whole letter, up closes it again
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { if open { expanded.remove(letter.id) } else { expanded.insert(letter.id) } }
                } label: {
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 14, weight: .semibold))
                        .frame(width: 36, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.tap).foregroundStyle(Theme.teal)
                .frame(maxWidth: .infinity)
                .help(open ? "Show less" : "Read the whole letter")
                .accessibilityLabel(open ? "Show less" : "Read the whole letter")
            }
        }
        .padding(.horizontal, 30).padding(.vertical, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .smithCard()
    }
}
