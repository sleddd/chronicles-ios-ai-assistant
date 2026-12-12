import SwiftUI

/// Several answers that can be chosen together, as pills that wrap onto new lines. With a
/// maximum, the ones not chosen step back once it's reached, until one is let go.
struct ChoicePills: View {
    struct Choice: Identifiable, Equatable {
        let id: String
        let title: String
    }

    let choices: [Choice]
    let selectedIDs: [String]
    /// The most that can be chosen at once; nil for as many as they like.
    var maximum: Int?
    let toggle: (_ choiceID: String) -> Void

    var body: some View {
        FlowLayout(spacing: Theme.Space.small) {
            ForEach(choices) { choice in
                let isSelected = selectedIDs.contains(choice.id)
                FilterPill(title: choice.title, systemImage: isSelected ? "checkmark" : nil, isSelected: isSelected) { toggle(choice.id) }
                    .disabled(!isSelected && isFull)
            }
        }
    }

    private var isFull: Bool {
        guard let maximum else { return false }
        return selectedIDs.count >= maximum
    }
}
