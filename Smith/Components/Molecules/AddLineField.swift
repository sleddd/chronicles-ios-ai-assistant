import SwiftUI

/// A line at the foot of a list to type a new item into: a lavender + and the field. Return adds
/// it; the field clears and stays ready for the next one.
struct AddLineField: View {
    let placeholder: String
    /// Adds the words; nil when saved, else why not.
    let onAdd: (String) async -> String?

    @State private var text = ""
    @State private var isAdding = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 24) {
                Group {
                    if isAdding { ProgressView().controlSize(.small) } else { Image(systemName: "plus").font(.system(size: 18, weight: .regular)) }
                }
                .foregroundStyle(Theme.planAccent)
                .frame(width: 32, height: 32)
                TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Theme.planSecondary))
                    .textFieldStyle(.plain).font(Theme.openSans(17)).foregroundStyle(Theme.planText)
                    .focused($focused).focusEffectDisabled()
                    .submitLabel(.done)
                    .onSubmit(add)
                    .disabled(isAdding)
            }
            if let problem { SmithText(problem, .widgetDetail, color: Theme.rose) }
        }
    }

    private func add() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !isAdding else { return }
        isAdding = true; problem = nil
        Task {
            let failure = await onAdd(words)
            isAdding = false
            if let failure { problem = failure } else { text = ""; focused = true }
        }
    }
}
