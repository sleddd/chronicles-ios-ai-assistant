import SwiftUI

/// A widget row's ×, quiet at the row's end: it takes the row off its list.
struct RowRemoveButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.planSecondary.opacity(0.7))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .accessibilityLabel(label)
        .help(label)
    }
}

extension View {
    /// A row that can be removed: its × at the end, and Remove when it's right-clicked or long-pressed.
    func removable(_ label: String, enabled: Bool = true, remove: (() -> Void)?) -> some View {
        HStack(spacing: 8) {
            self
            if let remove, enabled { RowRemoveButton(label: label, action: remove) }
        }
        .contextMenu {
            if let remove, enabled { Button(role: .destructive, action: remove) { Label("Remove", systemImage: "trash") } }
        }
    }
}
