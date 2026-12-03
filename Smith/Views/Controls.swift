import SwiftUI
import UniformTypeIdentifiers
import SmithCore

/// Small pieces shared by the pages: fields that save when you finish typing, the
/// search pill, the "add one" field, and the alerts and switches used in more than one place.

/// What's typed on the Letters, Reminders and Today pages. Kept with the app, not the page:
/// a page is rebuilt each time its tab is opened, and a half-written letter must survive that.
struct PageDrafts {
    var letter = ""
    var reminder = ""
    var priority = ""
    var win = ""
    var shoppingItem = ""
}

extension SmithStore {
    /// A switch or picker bound straight to one setting (saved as it changes).
    func setting<T>(_ path: WritableKeyPath<SmithSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: path] }, set: { v in self.updateSettings { $0[keyPath: path] = v } })
    }
}

extension AppModel {
    /// Text only, or spoken replies. Muting stops whatever is being said.
    func setMuted(_ on: Bool) {
        store.updateSettings { $0.muted = on }
        if on { voice.stopSpeaking() }
    }
}

/// A text field for a saved value. Typing changes a copy held here; the value is saved
/// when editing ends (Return, leaving the field, or leaving the page). Nothing is written
/// to the device for each letter typed, and nothing half-typed is kept.
struct CommitField: View {
    var title = ""
    let value: String
    var prompt = ""
    var axis: Axis = .horizontal
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt).foregroundStyle(Theme.faint), axis: axis)
            .focused($focused)
            .onAppear { text = value }
            // Changed from elsewhere (a sync, another device): shown, unless they're typing here
            .onChange(of: value) { _, new in if !focused { text = new } }
            .onChange(of: focused) { _, on in if !on { save() } }
            .onSubmit(save)
            .onDisappear(perform: save)
    }

    private func save() { if text != value { commit(text) } }
}

/// A slider for a saved value: it moves freely, and saves once when let go.
struct CommitSlider: View {
    let value: Double
    let commit: (Double) -> Void
    @State private var position = 0.0
    @State private var dragging = false

    var body: some View {
        Slider(value: $position) { editing in
            dragging = editing
            if !editing, position != value { commit(position) }
        }
        .onAppear { position = value }
        .onChange(of: value) { _, new in if !dragging { position = new } }
    }
}

/// The search box on the Me page and in the Letters box.
struct SearchPill: View {
    @Binding var text: String
    let prompt: String
    var radius: CGFloat = 14

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim).accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.faint))
                .textFieldStyle(.plain).focusEffectDisabled()
                .accessibilityLabel(prompt)
        }
        .font(Theme.rounded(14))
        .padding(.horizontal, 16).frame(height: 40)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white.opacity(0.09)))
    }
}

/// A list of words as removable chips, with a field to add one: the words Smith never
/// uses, and the request log's watch words.
struct WordList: View {
    let words: [String]
    let prompt: String
    let add: (String) -> Void
    let remove: (String) -> Void
    @State private var newWord = ""

    var body: some View {
        if !words.isEmpty { FlowChips(items: words, remove: remove) }
        HStack(spacing: 12) {
            TextField("", text: $newWord, prompt: Text(prompt).foregroundStyle(Theme.faint))
                .textFieldStyle(.plain).focusEffectDisabled().onSubmit(submit)
                .accessibilityLabel(prompt)
                .padding(.horizontal, 14).frame(height: 36)
                .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button("Add", action: submit).buttonStyle(.tap).foregroundStyle(Theme.teal)
                .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func submit() {
        let word = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        // The same word in another case is the same word
        if !words.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) { add(word) }
        newWord = ""
    }
}

private struct RemoveChroniclesAlert: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.alert("Remove Chronicles data?", isPresented: $isPresented) {
            Button("Remove", role: .destructive) { app.chronicles.removeChroniclesData(); app.brain.refreshHeadline() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(app.store.settings.name) signs out of Chronicles and deletes your tasks, events, goals, habits, bill dates and journal summaries from this device. What \(app.store.settings.name) knows about you, conversation summaries, letters and settings stay. Connect or import again to bring Chronicles back.")
        }
    }
}

extension View {
    /// "Remove Chronicles data?", asked from the settings wheel and from Settings.
    func removeChroniclesAlert(isPresented: Binding<Bool>) -> some View {
        modifier(RemoveChroniclesAlert(isPresented: isPresented))
    }
}

/// A box that is ticked on the screen at once and saved in Chronicles after. Each tap is
/// its own attempt: if the save fails, the tick goes back only when no newer tap has
/// changed it since.
struct PendingTicks<Value: Equatable> {
    private var shown: [String: (value: Value, attempt: Int)] = [:]
    private var attempts = 0

    subscript(key: String) -> Value? { shown[key]?.value }

    /// Shows the new value; returns this attempt's number for `failed`.
    mutating func set(_ key: String, to value: Value) -> Int {
        attempts += 1
        shown[key] = (value, attempts)
        return attempts
    }

    /// The save didn't go through: back to what Chronicles has, unless tapped again since.
    mutating func failed(_ key: String, attempt: Int) {
        if shown[key]?.attempt == attempt { shown[key] = nil }
    }

    /// Fresh from Chronicles: what it says now wins.
    mutating func clear() { shown = [:] }
}

extension View {
    /// The box a typing field sits in on the settings pages: darker than its card, with an edge.
    func fieldBox() -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.black.opacity(0.4), in: shape).overlay(shape.stroke(.white.opacity(0.12)))
    }
}

/// Smith's plain button: no chrome, and the whole of its label takes the click, with a
/// little room around it. (The system's plain style only takes clicks on what is drawn,
/// so a thin icon could be clicked only on its own strokes.)
struct TapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label
                // The room around it counts as the button, without moving anything
                .padding(TapButtonStyle.reach).contentShape(Rectangle()).padding(-TapButtonStyle.reach)
                .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.6 : 1)
        }
    }

    static let reach: CGFloat = 6
}

extension ButtonStyle where Self == TapButtonStyle {
    static var tap: TapButtonStyle { TapButtonStyle() }
}
