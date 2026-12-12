import SwiftUI
import SmithCore

/// The memories behind one part of the memory summary ("Interests", "Current endeavors"), each
/// to read in full, change or delete.
struct MemorySectionScreen: View {
    @Environment(AppModel.self) private var app
    let section: MemorySummary.Section

    var body: some View {
        let companion = CompanionName.resolved(app.store.settings.name)
        let memories = MemorySummary.inputs(app.store.aboutYou)[section] ?? []
        ScreenTemplate(title: section.title(name: companion), showsBack: true) {
            MemoryList(memories: memories, emptyText: "No memories here yet.")
        }
    }
}
