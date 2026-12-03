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
        shown = all.filter { l in
            (!favoritesOnly || l.isFavorite) && (search.isEmpty
                || l.text.localizedCaseInsensitiveContains(search) || (l.yourMessage ?? "").localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        let name = app.store.settings.letterName
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("LETTERS BOX").font(Theme.rounded(13, .semibold)).tracking(2.4).foregroundStyle(Theme.text)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.soft)
                        .frame(width: 44, height: 44).overlay(Circle().stroke(.white.opacity(0.13)))
                }
                .buttonStyle(.plain).help("Back to letters").accessibilityLabel("Back to letters")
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
                LazyVStack(spacing: 18) {
                    if shown.isEmpty {
                        Text(total == 0 ? "Letters you send and receive will be here." : "No letters match.")
                            .font(Theme.rounded(15)).foregroundStyle(Theme.dim).padding(.top, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(shown) { l in card(l, name: name) }
                }
            }
            .scrollIndicators(.hidden)
        }
        .alert("Delete this letter?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) { if let l = confirmDelete { app.store.deleteLetter(l.id) }; confirmDelete = nil }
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
        .buttonStyle(.plain)
    }

    /// The letter's paragraphs (split at blank lines).
    private func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private func card(_ l: Letter, name: String) -> some View {
        let open = expanded.contains(l.id)
        let paras = paragraphs(l.text)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 20) {
                Text(l.date.formatted(date: .abbreviated, time: .shortened).uppercased())
                    .font(Theme.rounded(11, .medium)).tracking(1.6).foregroundStyle(Theme.dim)
                Spacer()
                Button { app.store.setFavorite(l.id, !l.isFavorite) } label: {
                    Image(systemName: l.isFavorite ? "heart.fill" : "heart").foregroundStyle(l.isFavorite ? Theme.magenta : Theme.soft)
                }.buttonStyle(.plain).help(l.isFavorite ? "Unfavorite" : "Favorite").accessibilityLabel(l.isFavorite ? "Unfavorite" : "Favorite")
                HearButton(busy: hearingID == l.id && app.voice.state == .speaking,
                           loading: hearingID == l.id && app.voice.preparing, compact: true) {
                    hearingID = l.id
                    app.voice.preview(app.henrySpeaker, text: l.text)
                } stop: { app.voice.stopSpeaking() }
                .foregroundStyle(hearingID == l.id && app.voice.state == .speaking ? Theme.teal : Theme.soft)
                CopyButton(text: l.text, compact: true).foregroundStyle(Theme.soft)
                Button { confirmDelete = l } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.soft)
                    .help("Delete").accessibilityLabel("Delete this letter")
            }
            .font(.system(size: 14))
            if let m = l.yourMessage {
                Caps("You wrote", size: 9, color: Theme.faint)
                Text(m).font(Theme.serif(14)).foregroundStyle(Theme.dim).lineSpacing(4)
                    .lineLimit(open ? nil : 3)
                Caps("\(name) wrote back", size: 9, color: Theme.faint).padding(.top, 2)
            }
            if hearingID == l.id && app.voice.preparing { VoiceLoading(name: name) }
            // Closed: the greeting and the start of the letter; open: all of it
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array((open ? paras : Array(paras.prefix(2))).enumerated()), id: \.offset) { i, p in
                    Text(p).font(Theme.serif(15)).lineSpacing(5)
                        .lineLimit(open || i == 0 ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            if paras.count > 1 || l.text.count > 200 {
                Button(open ? "Show less" : "Read the whole letter") {
                    withAnimation(.easeInOut(duration: 0.25)) { if open { expanded.remove(l.id) } else { expanded.insert(l.id) } }
                }
                .buttonStyle(.plain).font(Theme.rounded(13, .semibold)).foregroundStyle(Theme.teal)
            }
        }
        .padding(.horizontal, 30).padding(.vertical, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .smithCard()
    }
}
