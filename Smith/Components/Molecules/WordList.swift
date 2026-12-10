import SwiftUI
import SmithCore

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
