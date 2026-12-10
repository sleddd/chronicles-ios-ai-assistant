import SwiftUI
import SmithCore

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
            .onChange(of: value) { _, savedValue in if !focused { text = savedValue } }
            .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
            .onSubmit(save)
            .onDisappear(perform: save)
    }

    private func save() { if text != value { commit(text) } }
}
