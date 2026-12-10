import SwiftUI
import SmithCore

/// Letters: write (or don't), receive a letter and hear it read first, the
/// lines appearing as they're spoken. Every exchange — what you wrote and the
/// letter back — is saved in the Letters box; the heart marks favourites.
struct LettersView: View {
    @Environment(AppModel.self) private var app
    @State private var letter: String?
    @State private var shownLines = 0
    /// Lines revealed so far; they fade in one by one up to here.
    @State private var revealTo = 0
    @State private var writing = false
    @State private var writingTask: Task<Void, Never>?
    /// The voice is loading: the letter appears once its first words are heard.
    @State private var waitingForVoice = false
    @State private var hearing = false
    @State private var error: String?
    /// The saved exchange shown now (for the heart).
    @State private var savedID: UUID?
    /// What they wrote showed signs of risk: help is shown with the letter.
    @State private var risk: RiskResult?

    /// The letter rules are showing instead of the letter.
    @State private var rulesOpen = false
    /// The page is on screen (a letter that arrives after they've left is kept, not read out).
    @State private var onPage = true

    var compact = false

    var body: some View {
        let name = app.store.settings.letterName
        // What they're writing is kept with the app, so it's still here after a look at another page
        @Bindable var drafts = app
        Group {
            if app.lettersBoxOpen {
                LettersBox { app.lettersBoxOpen = false }
            } else if rulesOpen {
                LetterRulesPage { rulesOpen = false }
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text("Letters from \(name)").font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                        Spacer()
                        Button { rulesOpen = true } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "list.bullet").foregroundStyle(Theme.teal)
                                if !compact { Text("Rules").foregroundStyle(Theme.text) }
                            }
                            .font(Theme.rounded(15)).padding(.horizontal, compact ? 8 : 10).frame(height: 44)
                        }
                        .buttonStyle(.tap).help("The rules every letter follows").accessibilityLabel("Letter rules")
                        Button { app.lettersBoxOpen = true } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "tray").foregroundStyle(Theme.teal)
                                Text("Letters box").foregroundStyle(Theme.text)
                            }
                            .font(Theme.rounded(15)).padding(.leading, 10).frame(height: 44)
                        }
                        .buttonStyle(.tap)
                    }
                    ScrollView {
                        VStack(spacing: 14) {
                            // Help is shown the moment it's called for; it never waits for the voice
                            if let risk {
                                ResourcesCard(kind: risk.kind, urgent: risk.rating == .urgent)
                            }
                            if let letter, !waitingForVoice {
                                paper(letter)
                            } else if waitingForVoice {
                                loading("\(name) is getting ready to read it to you…")
                            } else if writing {
                                loading("\(name) is writing…")
                            } else {
                                TextField("", text: $drafts.pageDrafts.letter, prompt: Text("Write to \(name)…").foregroundStyle(Theme.faint), axis: .vertical)
                                    .textFieldStyle(.plain).font(Theme.serif(15).italic()).lineSpacing(8).lineLimit(5...16)
                                    .focusEffectDisabled()
                                    .accessibilityLabel("Write to \(name)")
                                    .padding(.horizontal, 40).padding(.vertical, 30)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .smithCard()
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    if let error { Text(error).font(Theme.rounded(13)).foregroundStyle(Theme.rose) }
                    VStack(spacing: 12) {
                        if let letter, !waitingForVoice {
                            if savedID != nil { Caption("Saved in your Letters box", size: 9, color: Theme.faint) }
                            HStack(spacing: 26) {
                                HearButton(busy: hearing && app.voice.state == .speaking, loading: hearing && app.voice.preparing) {
                                    hear(letter)
                                } stop: { app.voice.stopSpeaking() }
                                let isFavorite = savedID.flatMap { letterID in app.store.letters.first { $0.id == letterID } }?.isFavorite == true
                                Button { if let letterID = savedID { app.store.setFavorite(letterID, !isFavorite) } } label: {
                                    Label(isFavorite ? "Favorited" : "Favorite", systemImage: isFavorite ? "heart.fill" : "heart")
                                        .foregroundStyle(isFavorite ? Theme.magenta : Theme.text)
                                }.disabled(savedID == nil)
                                CopyButton(text: letter)
                                Button { reset() } label: { Label("Write again", systemImage: "square.and.pencil") }
                            }
                            .buttonStyle(.tap).font(Theme.rounded(15, .medium)).foregroundStyle(Theme.text)
                            if hearing && app.voice.preparing { VoiceLoading(name: name) }
                        } else if letter == nil {
                            Button { receive() } label: {
                                // The word, spaced out, over a sealed letter: an envelope with a heart where the flap closes
                                VStack(spacing: 10) {
                                    Text("SEND").font(Theme.rounded(12, .semibold)).tracking(7).padding(.leading, 7)
                                        .foregroundStyle(Theme.soft)
                                    LetterHeart().stroke(Theme.text, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                                        .frame(width: 48, height: 32)
                                }
                                .padding(12)
                            }
                            .buttonStyle(.tap).disabled(writing).opacity(writing ? 0.45 : 1)
                            .help("Receive a letter").accessibilityLabel("Receive a letter")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .foregroundStyle(Theme.text)
        // A letter being written is not cut off by leaving the page: it finishes and is kept
        // in the Letters box, just not read out
        .onDisappear { onPage = false; app.voice.stopSpeaking() }
        .onAppear { onPage = true }
    }

    private func loading(_ text: String) -> some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(text).font(Theme.serif(16)).italic().foregroundStyle(Theme.dim).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 80)
        .smithCard()
    }

    private func paper(_ text: String) -> some View {
        let lines = text.components(separatedBy: "\n")
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(lines.prefix(shownLines).enumerated()), id: \.offset) { _, line in
                Text(line.isEmpty ? " " : line).font(Theme.serif(15).italic()).lineSpacing(8)
                    .transition(.opacity)
            }
        }
        .textSelection(.enabled)
        .padding(.horizontal, 40).padding(.vertical, 34)
        .frame(maxWidth: .infinity, alignment: .leading)
        .smithCard()
        // Done reading: the letter is put away (it stays in the Letters box)
        .overlay(alignment: .topTrailing) {
            Button { reset() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.dim)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.tap).padding(10)
            .help("Close this letter").accessibilityLabel("Close this letter")
        }
        // Lines fade in one by one, up to what's been reached in the reading
        .task(id: revealTo) {
            while shownLines < min(revealTo, lines.count) {
                withAnimation(.easeIn(duration: 0.7)) { shownLines += 1 }
                try? await Task.sleep(for: .milliseconds(450))
            }
        }
    }

    private func receive() {
        writing = true; error = nil
        app.voice.stopSpeaking()
        writingTask?.cancel()
        let message = app.pageDrafts.letter
        writingTask = Task {
            defer { writing = false }
            do {
                let written = try await HenryWriter.write(store: app.store, message: message)
                let text = written.text.trimmingCharacters(in: .whitespacesAndNewlines)
                // Stopped part-way, locked meanwhile, or nothing came back: there is no whole
                // letter, so nothing is saved (a cut-off one would stay in the box and sync)
                guard !Task.isCancelled, app.chronicles.isUnlocked else { return }
                guard !text.isEmpty else { error = "The letter didn’t come through. Please try once more."; return }
                risk = written.risk.isRisk ? written.risk : nil
                // Every exchange is kept: what you wrote, and the letter back
                let saved = Letter(yourMessage: message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : message, text: text)
                app.store.keep(saved)
                // Answered: the box is empty for the next one (unless they've typed something new)
                if app.pageDrafts.letter == message { app.pageDrafts.letter = "" }
                savedID = saved.id
                shownLines = 0; revealTo = 0
                letter = text
                if onPage { readAloud(text) }
            } catch is CancellationError {
                // Taken back: nothing to show
            } catch { self.error = error.localizedDescription }
        }
    }

    /// Reads the new letter paragraph by paragraph; each paragraph's lines
    /// appear as its audio starts. Muted: shown at once.
    private func readAloud(_ text: String) {
        let reading = LetterReading(text)
        guard !app.store.settings.muted else { revealTo = reading.lineCount; return }
        waitingForVoice = true
        hearing = true
        for paragraph in reading.paragraphs {
            app.voice.speak(paragraph.said, as: app.henrySpeaker) {
                waitingForVoice = false
                revealTo = max(revealTo, paragraph.upToLine)
            }
        }
        // Lines left after the last spoken paragraph (blank ones) appear at the end
        app.voice.whenDoneSpeaking { waitingForVoice = false; revealTo = reading.lineCount }
    }

    private func hear(_ text: String) {
        hearing = true
        app.voice.preview(app.henrySpeaker, text: text)
    }

    private func reset() {
        app.voice.stopSpeaking()
        letter = nil; app.pageDrafts.letter = ""; savedID = nil; hearing = false; waitingForVoice = false; risk = nil
        shownLines = 0; revealTo = 0
    }
}
