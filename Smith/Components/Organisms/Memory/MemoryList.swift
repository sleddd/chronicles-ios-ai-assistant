import SwiftUI
import SmithCore

/// Memories as rows: tap one to read it in full, change it or delete it; the bin deletes it
/// straight from the list (after a yes).
struct MemoryList: View {
    @Environment(AppModel.self) private var app
    let memories: [Fact]
    var icon = "circle.hexagongrid"
    var emptyText = "Nothing here yet."
    @State private var opened: Fact?
    @State private var deleting: Fact?

    var body: some View {
        // One view, so the editor and the question hang on it (not on an empty view, which shows nothing)
        VStack(spacing: 0) { rows }
            .sheet(item: $opened) { memory in MemoryEditSheet(memory: memory).smithSheet().environment(app) }
            .alert("Delete this memory?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { memory in
                Button("Delete", role: .destructive) { _ = app.store.aboutYou.delete(memory.id) }
                Button("Cancel", role: .cancel) {}
            } message: { memory in Text(memory.text) }
    }

    /// Every memory's date under it: when it happened if that is known, and when it was saved.
    static func dateLine(_ memory: Fact) -> String {
        let saved = "Saved " + memory.createdAt.formatted(date: .abbreviated, time: .omitted)
        guard let occurredAt = memory.metadata?.occurredAt, !Calendar.current.isDate(occurredAt, inSameDayAs: memory.createdAt) else { return saved }
        return "Happened " + occurredAt.formatted(date: .abbreviated, time: .omitted) + " · " + saved
    }

    @ViewBuilder private var rows: some View {
        if memories.isEmpty {
            SurfaceCard { SmithText(emptyText, .detail) }
        } else {
            RowGroup {
                ForEach(memories) { memory in
                    HStack(spacing: Theme.Space.tiny) {
                        Button { opened = memory } label: {
                            ListRow(icon: icon, title: memory.text, detail: Self.dateLine(memory), accessory: .none)
                        }
                        .buttonStyle(.tap)
                        .accessibilityHint("Opens it to change or delete")
                        IconButton(systemName: "trash", label: "Delete this memory", tint: Theme.dim, symbolSize: 15, tapSize: 40) {
                            deleting = memory
                        }
                    }
                }
            }
        }
    }
}
