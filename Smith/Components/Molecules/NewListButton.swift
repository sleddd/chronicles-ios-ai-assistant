import SwiftUI

/// "New list" at the end of a list widget's header: asks first, then starts a fresh list. The old
/// list stays in Chronicles; the new one becomes the one on the widget.
struct NewListButton: View {
    /// What the list is called, for the question ("priorities", "wins").
    let listName: String
    /// Starts the list; nil when saved, else why not.
    let onStart: () async -> String?
    @State private var asks = false
    @State private var starting = false
    @State private var problem: String?

    var body: some View {
        Button { asks = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .regular))
                SmithText(starting ? "Starting…" : "New list", .widgetNote, color: Theme.planAccent).lineLimit(1).fixedSize()
            }
            .foregroundStyle(Theme.planAccent).contentShape(Rectangle())
        }
        .buttonStyle(.tap)
        .disabled(starting)
        .accessibilityLabel("Start a new \(listName) list")
        .confirmationDialog("Start a new \(listName) list?", isPresented: $asks, titleVisibility: .visible) {
            Button("Start a new list") {
                starting = true
                Task {
                    problem = await onStart()
                    starting = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current list stays in Chronicles.")
        }
        .alert("The new list wasn’t started", isPresented: Binding(get: { problem != nil }, set: { shown in if !shown { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }
}
