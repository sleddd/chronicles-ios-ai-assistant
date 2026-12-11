import SwiftUI
import SmithCore

/// Letters: the inbox of letters kept, a form to have a new one written, and who writes them.
struct LettersScreen: View {
    @Environment(AppModel.self) private var app
    enum Tab: String, CaseIterable { case inbox, create, characters
        var title: String { rawValue.capitalized }
    }
    @State private var tab = Tab.inbox
    @State private var favoritesOnly = false
    @State private var hearingID: UUID?
    @State private var letterToDelete: Letter?
    @State private var isWriting = false
    @State private var writingTask: Task<Void, Never>?
    @State private var problem: String?
    @State private var risk: RiskResult?
    @State private var newSample = ""

    var body: some View {
        ScreenTemplate(title: "Letters", showsBack: true) {
            TabStrip(tabs: Tab.allCases, selection: $tab) { $0.title }
        } content: {
            switch tab {
            case .inbox: inbox
            case .create: create
            case .characters: characters
            }
        }
        .alert("Delete this letter?", isPresented: Binding(get: { letterToDelete != nil }, set: { if !$0 { letterToDelete = nil } })) {
            Button("Delete", role: .destructive) { if let letter = letterToDelete { app.store.deleteLetter(letter.id) }; letterToDelete = nil }
            Button("Cancel", role: .cancel) { letterToDelete = nil }
        } message: { Text("It is removed from the Letters box, and from Chronicles at the next sync.") }
        .onDisappear { writingTask = nil; app.voice.stopSpeaking() }
    }

    private var signedName: String { app.store.settings.letterName }

    // MARK: inbox

    @ViewBuilder private var inbox: some View {
        let letters = app.store.letters.sorted { $0.date > $1.date }
        let favorites = letters.filter(\.isFavorite)
        let shown = favoritesOnly ? favorites : letters
        if let risk { ResourcesCard(kind: risk.kind, urgent: risk.rating == .urgent) }
        ZStack(alignment: .bottomLeading) {
            SunriseHero()
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "heart").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.text)
                SmithText("A Letter for You", .heroTitle)
                SmithText("A letter to uplift, inspire, or simply make you feel seen.", .detail, color: Theme.text.opacity(0.85))
            }
            .padding(Theme.Space.large)
        }
        .frame(height: 170).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        HStack(spacing: Theme.Space.medium) {
            FilterPill(title: "All \(letters.count)", isSelected: !favoritesOnly) { favoritesOnly = false }
            FilterPill(title: "Favorites \(favorites.count)", systemImage: "heart.fill", isSelected: favoritesOnly) { favoritesOnly = true }
        }
        if shown.isEmpty {
            SurfaceCard {
                SmithText(favoritesOnly ? "No favorites yet. Tap the heart on a letter to keep it here." : "No letters yet. Create one and it will be kept here.", .detail)
            }
        }
        ForEach(shown) { letter in
            LetterCard(letter: letter, isHearing: hearingID == letter.id && app.voice.state == .speaking,
                       onFavorite: { app.store.setFavorite(letter.id, !letter.isFavorite) },
                       onHear: { hear(letter) },
                       onCopy: { Clipboard.copy(letter.text) },
                       onDelete: { letterToDelete = letter })
        }
    }

    private func hear(_ letter: Letter) {
        if hearingID == letter.id && app.voice.state == .speaking { app.voice.stopSpeaking(); hearingID = nil; return }
        hearingID = letter.id
        app.voice.preview(app.henrySpeaker, text: letter.text)
    }

    // MARK: create

    @ViewBuilder private var create: some View {
        let store = app.store
        let henry = store.settings.henry
        @Bindable var model = app
        HeroCard(title: "Create a Letter", subtitle: "A personalized letter written just for you.", glows: true) {
            LetterHeart().stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).frame(width: 50, height: 34)
        }
        LabeledField(label: "Signed by") {
            CommitField(value: henry.name, prompt: CompanionName.resolved(store.settings.name)) { name in store.updateSettings { $0.henry.name = name } }
                .textFieldStyle(.plain).fieldSurface().accessibilityLabel("Signed by")
        }
        LabeledField(label: "Who they are") {
            CommitField(value: henry.description, prompt: "Their voice, how they speak to you, your history together, what they would never say…", axis: .vertical) { description in
                store.updateSettings { $0.henry.description = description } }
                .textFieldStyle(.plain).lineLimit(3...10).fieldSurface().accessibilityLabel("Who they are")
        }
        LabeledField(label: "Tone & Style") {
            VStack(spacing: Theme.Space.medium) {
                RangeRow(lowLabel: "Playful", highLabel: "Romantic", value: Binding(get: { henry.romance }, set: { value in store.updateSettings { $0.henry.romance = value } }))
                RangeRow(lowLabel: "Plain", highLabel: "Poetic", value: Binding(get: { henry.poetry }, set: { value in store.updateSettings { $0.henry.poetry = value } }))
            }
        }
        LabeledField(label: "Length") {
            SegmentedChoice(choices: HenryPersona.Length.allCases, selection: store.setting(\.henry.length)) { length in
                switch length { case .note: "A note"; case .letter: "A letter"; case .longLetter: "A long letter" }
            }
        }
        samples(henry)
        LinkRow(route: .letterRules, title: "Letter Rules", detail: "Guidance, themes, or anything to include") {
            Image(systemName: "slider.horizontal.3").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.soft)
        }
        .surface()
        LabeledField(label: "A note to them (optional)") {
            TextField("", text: $model.pageDrafts.letter, prompt: Text("Anything you want to tell them first…").foregroundStyle(Theme.dim), axis: .vertical)
                .textFieldStyle(.plain).font(Theme.openSans(16)).lineLimit(2...8).focusEffectDisabled().fieldSurface()
        }
        if let problem { SmithText(problem, .detail, color: Theme.rose) }
        if !app.hasAI { SmithText("Letters are written by your AI. Set one up in AI & Providers first.", .detail, color: Theme.amber) }
        PrimaryButton(title: isWriting ? "Writing…" : "Create Letter", systemImage: "envelope", isBusy: isWriting) { createLetter() }
            .disabled(!app.hasAI || !app.chronicles.isUnlocked)
    }

    @ViewBuilder private func samples(_ henry: HenryPersona) -> some View {
        LabeledField(label: "Sample Letter (optional)") {
            VStack(spacing: Theme.Space.small) {
                ForEach(Array(henry.samples.enumerated()), id: \.offset) { index, sample in
                    HStack(alignment: .top) {
                        SmithText(sample, .detail, color: Theme.soft).lineLimit(3)
                        Spacer()
                        Button { removeSample(sample, at: index) } label: { Image(systemName: "minus.circle").foregroundStyle(Theme.soft) }
                            .buttonStyle(.tap).accessibilityLabel("Remove sample \(index + 1)")
                    }
                    .fieldSurface()
                }
                if henry.samples.count < SettingsLettersCard.maxSamples {
                    HStack {
                        TextField("", text: $newSample, prompt: Text("Paste a sample letter…").foregroundStyle(Theme.dim), axis: .vertical)
                            .textFieldStyle(.plain).font(Theme.openSans(16)).lineLimit(1...6).focusEffectDisabled()
                        Button("Add") { addSample() }.buttonStyle(.tap).font(Theme.openSans(15, .medium)).foregroundStyle(Theme.accent)
                            .disabled(newSample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .fieldSurface()
                }
            }
        }
    }

    private func addSample() {
        let sample = String(newSample.trimmingCharacters(in: .whitespacesAndNewlines).prefix(SettingsLettersCard.maxSampleLength))
        guard !sample.isEmpty else { return }
        app.store.updateSettings { $0.henry.samples.append(sample) }
        newSample = ""
    }

    /// Only if this sample is still the one at this place in the list.
    private func removeSample(_ sample: String, at index: Int) {
        app.store.updateSettings { settings in
            if settings.henry.samples.indices.contains(index), settings.henry.samples[index] == sample { settings.henry.samples.remove(at: index) }
        }
    }

    private func createLetter() {
        isWriting = true; problem = nil; risk = nil
        app.voice.stopSpeaking()
        let message = app.pageDrafts.letter
        writingTask?.cancel()
        writingTask = Task {
            defer { isWriting = false }
            do {
                let written = try await HenryWriter.write(store: app.store, message: message)
                let text = written.text.trimmingCharacters(in: .whitespacesAndNewlines)
                // Stopped part-way, or locked meanwhile: no whole letter, so nothing is kept
                guard !Task.isCancelled, app.chronicles.isUnlocked else { return }
                guard !text.isEmpty else { problem = "The letter didn’t come through. Please try once more."; return }
                risk = written.risk.isRisk ? written.risk : nil
                app.store.keep(Letter(yourMessage: message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : message, text: text))
                if app.pageDrafts.letter == message { app.pageDrafts.letter = "" }
                tab = .inbox; favoritesOnly = false
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    // MARK: characters

    @ViewBuilder private var characters: some View {
        let henry = app.store.settings.henry
        SmithText("Who writes your letters", .sectionTitle)
        HStack(spacing: Theme.Space.large) {
            ChroniclesRing(size: 56)
            VStack(alignment: .leading, spacing: 3) {
                SmithText(signedName, .heroTitle)
                SmithText(henry.description.isEmpty ? "No description yet." : henry.description, .detail, color: Theme.soft).lineLimit(4)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.large).surface()
        RowGroup {
            ListRow(icon: "doc.text", title: "Sample letters", accessory: .count(henry.samples.count))
            LinkRow(.letterRules, icon: "list.bullet", title: "Letter rules", detail: "\(henry.letterRules.count) rules every letter follows")
            ActionRow(icon: "pencil", title: "Edit this character", detail: "Name, voice, tone and length") { tab = .create }
        }
    }
}
