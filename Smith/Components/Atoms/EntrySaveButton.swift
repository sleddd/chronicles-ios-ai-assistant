import SwiftUI

/// The quick entry's save: a round arrow. A quiet grey ring until there is something to save, then
/// an accent ring and arrow, filling with the accent while pressed.
struct EntrySaveButton: View {
    let canSave: Bool
    let isSaving: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isSaving { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.right").font(.system(size: 16, weight: .semibold)) }
            }
            .frame(width: 40, height: 40)
        }
        .buttonStyle(SaveRingStyle(isActive: canSave && !isSaving))
        .disabled(!canSave || isSaving)
        .accessibilityLabel(isSaving ? "Saving" : "Save entry")
        .help("Save entry (⌘ Return)")
        .keyboardShortcut(.return, modifiers: .command)
    }

    private struct SaveRingStyle: ButtonStyle {
        let isActive: Bool
        func makeBody(configuration: Configuration) -> some View {
            let filled = isActive && configuration.isPressed
            configuration.label
                .foregroundStyle(filled ? Theme.planButtonText : isActive ? EntryStyle.accent : EntryStyle.textMuted)
                .background(Circle().fill(filled ? EntryStyle.accent : .clear))
                .overlay(Circle().strokeBorder(isActive ? EntryStyle.accent : EntryStyle.borderCard, lineWidth: 1))
                .contentShape(Circle())
        }
    }
}
