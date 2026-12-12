import SwiftUI
import SmithCore

/// Letters: writing a note to have a letter written (first), the inbox of letters kept, and who
/// writes them (several characters, each with their name, voice, tone, length, samples, rules and
/// picture). On a wide screen the inbox and characters are side-by-side panels; on a phone, stacked.
struct LettersScreen: View {
    @Environment(AppModel.self) private var app
    enum Tab: String, CaseIterable { case create, inbox, characters
        var title: String { rawValue.capitalized }
        var icon: String {
            switch self { case .create: "pencil"; case .inbox: "tray"; case .characters: "person.2" }
        }
    }
    @State private var tab = Tab.create
    @State private var hearingID: UUID?
    @State private var letterToDelete: Letter?
    @State private var isWriting = false
    @State private var writingTask: Task<Void, Never>?
    @State private var problem: String?
    @State private var risk: RiskResult?
    @State private var newSample = ""
    /// Who writes the next letter, and whose settings Characters shows.
    @State private var writerID = LetterWriter.firstID
    @State private var inboxFilter = InboxFilter.all
    @State private var sort = LetterLibrary.Sort.newest
    @State private var openLetterID: UUID?
    /// Words to find letters by.
    @State private var letterSearch = ""
    /// How many letters the list shows: ten, and ten more each time its end comes into view.
    @State private var lettersShown = Self.letterPage
    private static let letterPage = 10
    /// A letter opened on a phone (it reads on its own page).
    @State private var readingAlone: Letter?
    @State private var writerToRemove: LetterWriter?
    /// How wide the page's content is: panels sit side by side from these widths on.
    @State private var contentWidth: CGFloat = 0
    private static let sideBySideFrom: CGFloat = 820
    private static let panelsFrom: CGFloat = 980
    /// Two columns (a tablet held upright, a narrower window) from this wide; one on a phone.
    private static let twoColumnsFrom: CGFloat = 680

    var body: some View {
        ScreenTemplate(title: "Letters", showsBack: true, showsWallpaper: true) {
            // The Journal's tabs: boxes in a row, each its icon over its name
            SegmentTabs(tabs: Tab.allCases, selection: $tab, title: { $0.title }, icon: { $0.icon })
                .padding(.top, 20).padding(.bottom, 10)
        } content: {
            Group {
                switch tab {
                case .inbox: inbox
                case .create: create
                case .characters: characters
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
                if abs(newWidth - contentWidth) >= 1 { contentWidth = newWidth }
            }
        }
        .alert("Delete this letter?", isPresented: Binding(get: { letterToDelete != nil }, set: { if !$0 { letterToDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let letter = letterToDelete { app.store.deleteLetter(letter.id); if openLetterID == letter.id { openLetterID = nil }; readingAlone = nil }
                letterToDelete = nil
            }
            Button("Cancel", role: .cancel) { letterToDelete = nil }
        } message: { Text("It is removed from the Letters box, and from Chronicles at the next sync.") }
        .alert("Remove this character?", isPresented: Binding(get: { writerToRemove != nil }, set: { if !$0 { writerToRemove = nil } })) {
            Button("Remove", role: .destructive) { if let writer = writerToRemove { removeWriter(writer.id) }; writerToRemove = nil }
            Button("Cancel", role: .cancel) { writerToRemove = nil }
        } message: { Text("Their letters stay in the inbox, shown as from your first character.") }
        .sheet(item: $readingAlone) { letter in
            ScrollView { reader(letter, onClose: { readingAlone = nil }).padding(20) }
                .background { ScreenBackground() }
                .environment(\.colorScheme, .dark)
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 600)
                #endif
                .smithSheet()
        }
        // Letters have their own writing: no message box for the companion under them
        .onAppear { app.hidesMessageBar = true }
        // A letter being written is finished and kept even if they leave the page meanwhile
        .onDisappear { app.voice.stopSpeaking(); app.hidesMessageBar = false }
    }

    private var settings: SmithSettings { app.store.settings }
    private var writer: LetterWriter { settings.writer(writerID) }
    private var signedName: String { settings.signature(of: writer) }
    private var writerList: [(writer: LetterWriter, name: String)] { settings.writers.map { ($0, settings.signature(of: $0)) } }

    // MARK: inbox

    @ViewBuilder private var inbox: some View {
        let letters = app.store.letters
        let shown = LetterLibrary.matching(LetterLibrary.shown(letters, favoritesOnly: inboxFilter == .favorites,
                                                               writer: { if case .writer(let id) = inboxFilter { id } else { nil } }(), sort: sort),
                                           search: letterSearch)
        if let risk { ResourcesCard(kind: risk.kind, urgent: risk.rating == .urgent) }
        if contentWidth >= Self.panelsFrom {
            // No cards: the columns on the page, a line between them
            HStack(alignment: .top, spacing: 24) {
                InboxSidebar(letters: letters, writers: writerList, filter: $inboxFilter).frame(width: 230)
                columnLine
                letterList(shown).frame(maxWidth: .infinity)
                columnLine
                Group {
                    if let open = shown.first(where: { $0.id == openLetterID }) ?? shown.first { reader(open) }
                    else { SmithText("Nothing to read here yet.", .detail) }
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            HStack(spacing: 16) {
                filterMenu(letters)
                Spacer(minLength: 0)
                sortMenu
            }
            if contentWidth >= Self.twoColumnsFrom {
                // The list beside the letter open
                HStack(alignment: .top, spacing: 24) {
                    letterList(shown, showsHeading: false).frame(maxWidth: .infinity)
                    columnLine
                    Group {
                        if let open = shown.first(where: { $0.id == openLetterID }) ?? shown.first { reader(open) }
                        else { SmithText("Nothing to read here yet.", .detail) }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                letterList(shown, opensAlone: true)
            }
        }
    }

    /// The thin line between the inbox's columns.
    private var columnLine: some View {
        Rectangle().fill(Theme.planDivider).frame(width: 1).frame(maxHeight: .infinity)
    }

    /// The letters, with Inbox (or the writer's name) and the sort over them.
    @ViewBuilder private func letterList(_ shown: [Letter], opensAlone: Bool = false, showsHeading: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !opensAlone, showsHeading {
                HStack {
                    Text(verbatim: filterName).font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
                    Spacer()
                    sortMenu
                }
                .padding(.bottom, 4)
            }
            JournalSearchField(text: $letterSearch, prompt: "Search letters")
            if shown.isEmpty {
                SmithText(!letterSearch.trimmingCharacters(in: .whitespaces).isEmpty ? "No letters match."
                          : inboxFilter == .favorites ? "No favorites yet. Tap the star on a letter to keep it here." : "No letters yet. Create one and it will be kept here.", .detail)
            }
            // Ten at first, ten more each time the end comes into view; a line between letters
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.prefix(lettersShown).enumerated()), id: \.element.id) { index, letter in
                    if index > 0 { Rectangle().fill(Theme.planDivider).frame(height: 1) }
                    let from = settings.writer(letter.writerID)
                    Button {
                        openLetterID = letter.id
                        if opensAlone { readingAlone = letter }
                    } label: {
                        LetterRow(letter: letter, writer: from, writerName: settings.signature(of: from),
                                  isSelected: !opensAlone && letter.id == (openLetterID ?? shown.first?.id),
                                  onFavorite: { app.store.setFavorite(letter.id, !letter.isFavorite) })
                    }
                    .buttonStyle(.tap)
                    .padding(.vertical, 4)
                }
                if shown.count > lettersShown {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 14)
                        // Only once it's really on screen (being laid out isn't enough)
                        .onScrollVisibilityChange(threshold: 0.5) { visible in if visible { lettersShown += Self.letterPage } }
                        .accessibilityLabel("Loading more letters")
                }
            }
        }
        // Another search, folder or order starts again from the first ten
        .onChange(of: letterSearch) { lettersShown = Self.letterPage }
        .onChange(of: inboxFilter) { lettersShown = Self.letterPage }
        .onChange(of: sort) { lettersShown = Self.letterPage }
    }

    private var filterName: String {
        switch inboxFilter {
        case .all: "Inbox"
        case .favorites: "Favorites"
        case .writer(let id): settings.signature(of: settings.writer(id))
        }
    }

    private func filterMenu(_ letters: [Letter]) -> some View {
        Menu {
            Button("Inbox (\(letters.count))") { inboxFilter = .all }
            Button("Favorites (\(letters.filter(\.isFavorite).count))") { inboxFilter = .favorites }
            Section("By Character") {
                ForEach(writerList, id: \.writer.id) { entry in Button(entry.name) { inboxFilter = .writer(entry.writer.id) } }
            }
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: filterName).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold))
            }
            .font(Theme.openSans(17)).foregroundStyle(Theme.planText)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Show which letters")
    }

    private var sortMenu: some View {
        Menu {
            ForEach(LetterLibrary.Sort.allCases, id: \.self) { order in Button(order.title) { sort = order } }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: sort.title)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
            }
            .font(Theme.openSans(15, weightValue: 500)).foregroundStyle(Theme.planAccent)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Sort letters")
    }

    private func reader(_ letter: Letter, onClose: (() -> Void)? = nil) -> some View {
        let from = settings.writer(letter.writerID)
        return LetterReader(letter: letter, writer: from, writerName: settings.signature(of: from),
                            isHearing: hearingID == letter.id && app.voice.state == .speaking,
                            onFavorite: { app.store.setFavorite(letter.id, !letter.isFavorite) },
                            onHear: { hear(letter) },
                            onCopy: { Clipboard.copy(letter.text) },
                            onDelete: {
                                guard onClose != nil else { letterToDelete = letter; return }
                                // Open on its own: it closes first, so the question can show
                                readingAlone = nil
                                Task { try? await Task.sleep(for: .milliseconds(450)); letterToDelete = letter }
                            },
                            onClose: onClose)
    }

    private func hear(_ letter: Letter) {
        if hearingID == letter.id && app.voice.state == .speaking { app.voice.stopSpeaking(); hearingID = nil; return }
        hearingID = letter.id
        app.voice.preview(app.henrySpeaker, text: letter.text)
    }

    // MARK: create

    @ViewBuilder private var create: some View {
        if contentWidth >= Self.sideBySideFrom {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 22) { writing }.frame(maxWidth: .infinity)
                aboutLetters.frame(width: 340)
            }
        } else {
            VStack(alignment: .leading, spacing: 22) {
                writing
                aboutLetters
            }
        }
    }

    /// The letter asked for: the header, who writes it (with more than one character), a card
    /// with the note to them (and a prompt to start from, if wanted), and Create Letter.
    @ViewBuilder private var writing: some View {
        @Bindable var model = app
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "Create a Letter").font(Theme.workSans(34, .light)).foregroundStyle(Theme.planText)
                // The line about it, in italics and faded, then who writes it
                Text(verbatim: "A personalized letter written just for you, by \(signedName).")
                    .font(Theme.openSans(16)).foregroundStyle(Theme.planSecondary.opacity(0.85)).slanted()
                    .fixedSize(horizontal: false, vertical: true)
            }
            if writerList.count > 1 {
                EntryChips(label: "From", options: writerList.map { KindOption($0.writer.id.uuidString, $0.name) }, selected: writerID.uuidString) { chosen in
                    if let id = UUID(uuidString: chosen) { writerID = id }
                }
                .padding(.top, 12)
            }
        }
        .padding(.bottom, 14)
        WidgetPanel {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Text(verbatim: "A note to them (optional)").font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                    Spacer(minLength: 0)
                    Button { app.pageDrafts.letter = LetterPrompts.next(after: app.pageDrafts.letter) } label: {
                        Label("Need a prompt?", systemImage: "wand.and.sparkles")
                            .font(Theme.openSans(15, weightValue: 500)).foregroundStyle(Theme.planAccent)
                    }
                    .buttonStyle(.tap)
                    .help("Start the note from a prompt")
                }
                EntryTextArea(label: "A note to them", text: $model.pageDrafts.letter, placeholder: "Anything you want to tell them first…")
                    .frame(minHeight: 180, alignment: .top)
            }
        }
        if let problem { SmithText(problem, .detail, color: Theme.rose) }
        if !app.hasAI { SmithText("Letters are written by your AI. Set one up in AI & Providers first.", .detail, color: Theme.amber) }
        PrimaryButton(title: isWriting ? "Writing…" : "Create Letter", systemImage: "envelope", isBusy: isWriting) { createLetter() }
            .disabled(!app.hasAI || !app.chronicles.isUnlocked)
    }

    /// About Letters: what the letters are, and how the chosen character writes them (tap one to change it).
    private var aboutLetters: some View {
        let persona = writer.persona
        return WidgetPanel {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "About Letters").font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
                Text(verbatim: "Personal letters written for you in a thoughtful, narrative voice.")
                    .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                Rectangle().fill(Theme.planDivider).frame(height: 1).padding(.vertical, 18)
                VStack(alignment: .leading, spacing: 18) {
                    aboutRow("envelope", "Kind", persona.kind.title)
                    aboutRow("leaf", "Tone", LetterPrompts.tone(persona))
                    aboutRow("person.2", "From", signedName)
                    aboutRow("square.3.layers.3d", "Style", Self.lengthWords(persona.length))
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    static func lengthWords(_ length: HenryPersona.Length) -> String {
        switch length { case .note: "A note"; case .letter: "A letter"; case .longLetter: "A long letter" }
    }

    private func aboutRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { tab = .characters } } label: {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: icon).font(.system(size: 22, weight: .light)).foregroundStyle(Theme.planAccent).frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(Theme.openSans(17, weightValue: 600)).foregroundStyle(Theme.planText)
                    Text(verbatim: detail).font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityHint("Opens Characters, to change it")
    }

    private func createLetter() {
        isWriting = true; problem = nil; risk = nil
        app.voice.stopSpeaking()
        let message = app.pageDrafts.letter
        let chosen = writer
        writingTask?.cancel()
        writingTask = Task {
            defer { isWriting = false }
            do {
                let written = try await HenryWriter.write(store: app.store, message: message, writer: chosen)
                let text = written.text.trimmingCharacters(in: .whitespacesAndNewlines)
                // Replaced by a newer letter, or locked meanwhile: this one is not kept
                guard !Task.isCancelled, app.chronicles.isUnlocked else { return }
                guard !text.isEmpty else { problem = "The letter didn’t come through. Please try once more."; return }
                risk = written.risk.isRisk ? written.risk : nil
                let letter = Letter(yourMessage: message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : message, text: text,
                                    writerID: chosen.id == LetterWriter.firstID ? nil : chosen.id, title: written.title)
                app.store.keep(letter)
                if app.pageDrafts.letter == message { app.pageDrafts.letter = "" }
                // The new letter, open in the inbox
                inboxFilter = .all; sort = .newest; openLetterID = letter.id
                tab = .inbox
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    // MARK: characters

    @ViewBuilder private var characters: some View {
        let list = CharacterList(writers: writerList, selected: $writerID, onAdd: addWriter,
                                 onRemove: { id in writerToRemove = settings.writers.first { $0.id == id } })
        if contentWidth >= Self.panelsFrom {
            // Each column as tall as what's in it, all from the top
            HStack(alignment: .top, spacing: 20) {
                WidgetPanel { list }.fixedSize(horizontal: false, vertical: true).frame(width: 260)
                CharacterProfile(writer: writer, name: signedName).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                WidgetPanel { characterSettings }.fixedSize(horizontal: false, vertical: true).frame(width: 360)
            }
        } else if contentWidth >= Self.twoColumnsFrom {
            // The list beside the character, their settings under them
            HStack(alignment: .top, spacing: 20) {
                WidgetPanel { list }.fixedSize(horizontal: false, vertical: true).frame(width: 240)
                VStack(alignment: .leading, spacing: 20) {
                    CharacterProfile(writer: writer, name: signedName)
                    WidgetPanel { characterSettings }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            }
        } else {
            WidgetPanel { list }
            CharacterProfile(writer: writer, name: signedName)
            WidgetPanel { characterSettings }
        }
    }

    /// The chosen character's settings: name, who they are, tone, length, picture, what letters
    /// draw on, samples and rules. Each saved as it's changed.
    @ViewBuilder private var characterSettings: some View {
        let persona = writer.persona
        let id = writerID
        VStack(alignment: .leading, spacing: 18) {
            Label("Character Settings", systemImage: "gearshape").font(Theme.openSans(18, weightValue: 600)).foregroundStyle(Theme.planText)
            LabeledField(label: "Name") {
                CommitField(value: persona.name, prompt: id == LetterWriter.firstID ? CompanionName.resolved(settings.name) : "Their name") { name in
                    updateWriter(id) { $0.persona.name = name }
                }
                .textFieldStyle(.plain).fieldSurface().accessibilityLabel("Name")
            }
            LabeledField(label: "Description") {
                CommitField(value: persona.description, prompt: "Their voice, how they speak to you, your history together, what they would never say…", axis: .vertical) { description in
                    updateWriter(id) { $0.persona.description = description }
                }
                .textFieldStyle(.plain).lineLimit(3...10).fieldSurface().accessibilityLabel("Description")
            }
            LabeledField(label: "Kind of letters") {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    // Choosing one takes its ready-made setup: its tone and style, and its built-in rules
                    SegmentedChoice(choices: LetterKind.allCases,
                                    selection: Binding(get: { persona.kind }, set: { kind in updateWriter(id) { $0.persona.choose(kind) } })) { $0.title }
                    Text(verbatim: "Each kind starts with its own tone, style and letter rules; change any of them below.")
                        .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary)
                }
            }
            LabeledField(label: "Tone & Style") {
                VStack(spacing: Theme.Space.medium) {
                    RangeRow(lowLabel: "Playful", highLabel: persona.kind.warmestTone, value: Binding(get: { persona.romance }, set: { value in updateWriter(id) { $0.persona.romance = value } }))
                    RangeRow(lowLabel: "Plain", highLabel: "Poetic", value: Binding(get: { persona.poetry }, set: { value in updateWriter(id) { $0.persona.poetry = value } }))
                }
            }
            LabeledField(label: "Length") {
                SegmentedChoice(choices: HenryPersona.Length.allCases,
                                selection: Binding(get: { persona.length }, set: { value in updateWriter(id) { $0.persona.length = value } })) { Self.lengthWords($0) }
            }
            LabeledField(label: "Picture") {
                WallpaperChooser(selected: writer.wallpaperID) { chosen in updateWriter(id) { $0.wallpaperID = chosen } }
            }
            Toggle(isOn: Binding(get: { persona.drawOnMyDay }, set: { value in updateWriter(id) { $0.persona.drawOnMyDay = value } })) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Draw on your day").font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                    Text(verbatim: "Goals you're working toward and your journal, in a word or two.").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                }
            }
            .toggleStyle(.trailingSwitch)
            samples(persona, id)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "Letter rules").font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                LetterRulesEditor(writerID: id)
            }
        }
    }

    @ViewBuilder private func samples(_ persona: HenryPersona, _ id: UUID) -> some View {
        LabeledField(label: "Sample Letter (optional)") {
            VStack(spacing: Theme.Space.small) {
                ForEach(Array(persona.samples.enumerated()), id: \.offset) { index, sample in
                    HStack(alignment: .top) {
                        SmithText(sample, .detail, color: Theme.soft).lineLimit(3)
                        Spacer()
                        Button { removeSample(sample, at: index, from: id) } label: { Image(systemName: "minus.circle").foregroundStyle(Theme.soft) }
                            .buttonStyle(.tap).accessibilityLabel("Remove sample \(index + 1)")
                    }
                    .fieldSurface()
                }
                if persona.samples.count < SettingsLettersCard.maxSamples {
                    HStack {
                        TextField("", text: $newSample, prompt: Text("Paste a sample letter…").foregroundStyle(Theme.dim), axis: .vertical)
                            .textFieldStyle(.plain).font(Theme.openSans(16)).lineLimit(1...6).focusEffectDisabled()
                        Button("Add") { addSample(to: id) }.buttonStyle(.tap).font(Theme.openSans(15, .medium)).foregroundStyle(Theme.accent)
                            .disabled(newSample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .fieldSurface()
                }
            }
        }
    }

    /// One character changed, the others left as they are.
    private func updateWriter(_ id: UUID, _ change: (inout LetterWriter) -> Void) {
        app.store.updateSettings { settings in
            var writers = settings.writers
            guard let index = writers.firstIndex(where: { $0.id == id }) else { return }
            change(&writers[index])
            settings.writers = writers
        }
    }

    private func addWriter() {
        var persona = HenryPersona()
        persona.name = "New character"
        let added = LetterWriter(persona: persona)
        app.store.updateSettings { $0.writers += [added] }
        writerID = added.id
    }

    private func removeWriter(_ id: UUID) {
        guard id != LetterWriter.firstID else { return }
        app.store.updateSettings { settings in settings.writers = settings.writers.filter { $0.id != id } }
        if writerID == id { writerID = LetterWriter.firstID }
        if inboxFilter == .writer(id) { inboxFilter = .all }
    }

    private func addSample(to id: UUID) {
        let sample = String(newSample.trimmingCharacters(in: .whitespacesAndNewlines).prefix(SettingsLettersCard.maxSampleLength))
        guard !sample.isEmpty else { return }
        updateWriter(id) { $0.persona.samples.append(sample) }
        newSample = ""
    }

    /// Only if this sample is still the one at this place in the list.
    private func removeSample(_ sample: String, at index: Int, from id: UUID) {
        updateWriter(id) { writer in
            if writer.persona.samples.indices.contains(index), writer.persona.samples[index] == sample { writer.persona.samples.remove(at: index) }
        }
    }
}

/// Prompts to start a note to the letter's writer, and the tone in words.
enum LetterPrompts {
    static let all = [
        "Something I’m proud of lately is…",
        "I could use some encouragement about…",
        "Remind me what matters when…",
        "This week felt like…",
        "I’ve been thinking about…",
        "Tell me what you see in me when…",
        "Something small that made me smile was…",
        "I keep coming back to…",
    ]

    /// The note with a prompt: an empty note becomes one, a prompt becomes the next, and words
    /// already written are kept, the prompt going on a new line after them.
    static func next(after current: String) -> String {
        let written = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = all.firstIndex(of: written) { return all[(index + 1) % all.count] }
        let prompt = all[Int.random(in: 0..<all.count)]
        return written.isEmpty ? prompt : "\(written)\n\n\(prompt)"
    }

    /// "Romantic and poetic", "Playful and plain": the letter's tone from its two sliders (a friend's
    /// or a mentor's letter grows heartfelt, never romantic).
    static func tone(_ persona: HenryPersona) -> String {
        let warmth = persona.romance < 0.34 ? "Playful" : persona.romance > 0.66 ? persona.kind.warmestTone : "Warm"
        let voice = persona.poetry < 0.34 ? "plain" : persona.poetry > 0.66 ? "poetic" : "lyrical"
        return "\(warmth) and \(voice)"
    }
}
