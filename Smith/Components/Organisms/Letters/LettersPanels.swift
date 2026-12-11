import SwiftUI
import SmithCore

/// A letter writer's picture: their Chronicles wallpaper, or (none chosen) a dark wash with their initial.
struct WriterPicture: View {
    let writer: LetterWriter
    let name: String
    var thumbnail = true
    @Environment(AppModel.self) private var app

    var body: some View {
        let server = app.store.settings.chroniclesServer ?? ChroniclesConnection.defaultServer
        // The size it's given, the photo cropped to it (never its own, larger size)
        Color.clear.overlay {
          ZStack {
            LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom)
            // The initial on the small pictures only: across a header it would float in the middle
            if thumbnail { Text(verbatim: String(name.prefix(1)).uppercased()).font(Theme.workSans(22, .light)).foregroundStyle(Theme.planSecondary) }
            if let id = writer.wallpaperID, let address = ChroniclesWallpapers.address(id, server: server, thumbnail: thumbnail) {
                AsyncImage(url: address) { phase in
                    if let image = phase.image { Color.clear.overlay { image.resizable().scaledToFill() }.clipped().transition(.opacity) }
                }
            }
          }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// When a letter came: its time today, "Yesterday", or its day ("Dec 8").
func letterWhen(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if calendar.isDateInYesterday(date) { return "Yesterday" }
    return date.formatted(.dateTime.month(.abbreviated).day())
}

/// One letter in the inbox: its writer's picture, its title, who wrote it, its first words,
/// when it came, and its star.
struct LetterRow: View {
    let letter: Letter
    let writer: LetterWriter
    let writerName: String
    let isSelected: Bool
    let onFavorite: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            WriterPicture(writer: writer, name: writerName)
                .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: LetterLibrary.title(letter)).font(Theme.openSans(17, weightValue: 600)).foregroundStyle(Theme.planText).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: letterWhen(letter.date)).font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
                }
                Text(verbatim: writerName).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                HStack(alignment: .bottom) {
                    Text(verbatim: LetterLibrary.excerpt(letter)).font(Theme.openSans(14)).foregroundStyle(Theme.planText.opacity(0.8)).lineLimit(1)
                    Spacer(minLength: 8)
                    Button(action: onFavorite) {
                        Image(systemName: letter.isFavorite ? "star.fill" : "star").font(.system(size: 17, weight: .light))
                            .foregroundStyle(letter.isFavorite ? Theme.planAccent : Theme.planSecondary)
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.tap).accessibilityLabel(letter.isFavorite ? "Remove from favorites" : "Favorite")
                }
            }
        }
        .padding(.vertical, 10).padding(.leading, 16).padding(.trailing, 6)
        // The open letter: an accent bar down its left edge
        .activeMark(isSelected)
        .contentShape(Rectangle())
    }
}

/// A letter open to read: its writer's picture across the top (with its star, hear, copy and
/// delete), its title, who it's from and when, and the letter.
struct LetterReader: View {
    let letter: Letter
    let writer: LetterWriter
    let writerName: String
    let isHearing: Bool
    let onFavorite: () -> Void
    let onHear: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    /// Closes the letter when it's open on its own (on a phone); none when it sits in a panel.
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                WriterPicture(writer: writer, name: writerName, thumbnail: false)
                    .frame(height: 190).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .mask(LinearGradient(colors: [.black, .black, .black.opacity(0)], startPoint: .top, endPoint: .bottom))
                if let onClose {
                    action("xmark", "Close", onClose)
                        .keyboardShortcut(.cancelAction)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 4) {
                    action(letter.isFavorite ? "star.fill" : "star", letter.isFavorite ? "Remove from favorites" : "Favorite", onFavorite)
                    action(isHearing ? "stop.fill" : "speaker.wave.2", isHearing ? "Stop" : "Hear this letter", onHear)
                    action("doc.on.doc", "Copy", onCopy)
                    action("trash", "Delete", onDelete)
                }
                .padding(10)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: LetterLibrary.title(letter)).font(Theme.workSans(30, .light)).foregroundStyle(Theme.planText)
                Text(verbatim: "From \(writerName) · \(letter.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary)
                Rectangle().fill(Theme.planDivider).frame(height: 1).padding(.vertical, 12)
                Text(verbatim: letter.text)
                    .font(Theme.openSans(17)).foregroundStyle(Theme.planText).lineSpacing(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(.top, 4).padding(.bottom, 28)
        }
        // No card: the picture's corners rounded, the letter on the page
    }

    private func action(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(.white)
                .frame(width: 38, height: 38).background(.black.opacity(0.25), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.tap).accessibilityLabel(label)
    }
}

/// What the inbox shows: every letter, the favourites, or one writer's.
enum InboxFilter: Hashable {
    case all, favorites
    case writer(UUID)
}

/// The inbox's side: Inbox and Favorites with their counts, then each writer with theirs.
struct InboxSidebar: View {
    let letters: [Letter]
    let writers: [(writer: LetterWriter, name: String)]
    @Binding var filter: InboxFilter

    var body: some View {
        let counts = LetterLibrary.counts(letters)
        VStack(alignment: .leading, spacing: 4) {
            row(.all, "tray", "Inbox", letters.count)
            row(.favorites, "star", "Favorites", letters.filter(\.isFavorite).count)
            Rectangle().fill(Theme.planDivider).frame(height: 1).padding(.vertical, 14)
            Text(verbatim: "By Character").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).padding(.horizontal, 12).padding(.bottom, 6)
            ForEach(writers, id: \.writer.id) { entry in
                row(.writer(entry.writer.id), "person.2", entry.name, counts[entry.writer.id] ?? 0)
            }
        }
    }

    private func row(_ choice: InboxFilter, _ icon: String, _ title: String, _ count: Int) -> some View {
        let isChosen = filter == choice
        return Button { filter = choice } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 18, weight: .light)).frame(width: 24)
                Text(verbatim: title).font(Theme.openSans(16)).lineLimit(1)
                Spacer(minLength: 8)
                if count > 0 { Text(verbatim: "\(count)").font(Theme.openSans(14, weightValue: 600)) }
            }
            .foregroundStyle(isChosen ? Theme.planAccent : Theme.planText)
            .padding(.leading, 16).padding(.trailing, 8).frame(height: 44)
            .activeMark(isChosen)
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The letter writers, each with their picture; + adds one, and ⋯ removes one (never the first).
struct CharacterList: View {
    let writers: [(writer: LetterWriter, name: String)]
    @Binding var selected: UUID
    let onAdd: () -> Void
    let onRemove: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: "Characters").font(Theme.workSans(22, .light)).foregroundStyle(Theme.planText)
                Spacer()
                Button(action: onAdd) {
                    Image(systemName: "plus").font(.system(size: 20, weight: .light)).foregroundStyle(Theme.planAccent)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.tap).accessibilityLabel("Add a character")
            }
            .padding(.bottom, 6)
            ForEach(writers, id: \.writer.id) { entry in
                let isChosen = entry.writer.id == selected
                HStack(spacing: 14) {
                    WriterPicture(writer: entry.writer, name: entry.name)
                        .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text(verbatim: entry.name).font(Theme.openSans(17)).foregroundStyle(Theme.planText).lineLimit(1)
                    Spacer(minLength: 8)
                    if entry.writer.id != LetterWriter.firstID {
                        Menu {
                            Button(role: .destructive) { onRemove(entry.writer.id) } label: { Label("Remove", systemImage: "trash") }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 16)).foregroundStyle(Theme.planSecondary).frame(width: 28, height: 28)
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("More for \(entry.name)")
                    }
                }
                .padding(.vertical, 8).padding(.leading, 16).padding(.trailing, 4)
                .activeMark(isChosen)
                .contentShape(Rectangle())
                .onTapGesture { selected = entry.writer.id }
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                .accessibilityAction { selected = entry.writer.id }
            }
        }
    }
}

/// The chosen writer at a glance: their picture with their name and tone over it, then their
/// profile (who they are, tone, style, samples) and what letters can draw on.
struct CharacterProfile: View {
    let writer: LetterWriter
    let name: String

    var body: some View {
        let persona = writer.persona
        VStack(alignment: .leading, spacing: 16) {
            // The header is exactly this tall: the picture, a shade over its lower half, the name on it
            WriterPicture(writer: writer, name: name, thumbnail: false)
                .frame(maxWidth: .infinity).frame(height: 200)
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: name).font(Theme.workSans(40, .thin)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                        Text(verbatim: LetterPrompts.tone(romance: persona.romance, poetry: persona.poetry))
                            .font(Theme.openSans(16)).foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(20)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            WidgetPanel {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Character Profile", systemImage: "doc.text").font(Theme.openSans(18, weightValue: 600)).foregroundStyle(Theme.planText)
                    Text(verbatim: persona.description.isEmpty ? "No description yet. Add one in Character Settings: their voice, how they speak to you, your history together." : persona.description)
                        .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    Rectangle().fill(Theme.planDivider).frame(height: 1)
                    HStack(alignment: .top, spacing: 16) {
                        fact("bubble.left", "Tone", LetterPrompts.tone(romance: persona.romance, poetry: persona.poetry))
                        fact("square.3.layers.3d", "Style", ["note": "A note", "letter": "A letter", "longLetter": "A long letter"][persona.length.rawValue] ?? "A letter")
                        fact("book", "Samples", persona.samples.isEmpty ? "None yet" : "\(persona.samples.count) to learn from")
                    }
                }
            }
        }
    }

    private func fact(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 20, weight: .light)).foregroundStyle(Theme.planAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(Theme.openSans(15, weightValue: 600)).foregroundStyle(Theme.planText)
                Text(verbatim: detail).font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Chronicles' wallpapers as small pictures to choose a writer's from (or none).
struct WallpaperChooser: View {
    let selected: String?
    let onChoose: (String?) -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        let server = app.store.settings.chroniclesServer ?? ChroniclesConnection.defaultServer
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
            Button { onChoose(nil) } label: {
                Image(systemName: "nosign").font(.system(size: 18, weight: .light)).foregroundStyle(Theme.planSecondary)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected == nil ? Theme.planAccent : Color.white.opacity(0.12), lineWidth: selected == nil ? 2 : 1))
            }
            .buttonStyle(.tap).accessibilityLabel("No picture")
            ForEach(ChroniclesWallpapers.ids, id: \.self) { id in
                Button { onChoose(id) } label: {
                    Color.white.opacity(0.05)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .overlay {
                            AsyncImage(url: ChroniclesWallpapers.address(id, server: server, thumbnail: true)) { phase in
                                if let image = phase.image { Color.clear.overlay { image.resizable().scaledToFill() }.clipped() }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected == id ? Theme.planAccent : .clear, lineWidth: 2))
                }
                .buttonStyle(.tap).accessibilityLabel("Picture \((ChroniclesWallpapers.ids.firstIndex(of: id) ?? 0) + 1)")
                .accessibilityAddTraits(selected == id ? .isSelected : [])
            }
        }
    }
}
