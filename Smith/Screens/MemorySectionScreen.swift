import SwiftUI
import SmithCore

/// The memories behind one part of the memory summary ("Interests", "Current endeavors"), each
/// to read in full, change or delete.
struct MemorySectionScreen: View {
    @Environment(AppModel.self) private var app
    let section: MemorySummary.Section

    var body: some View {
        let store = app.store
        let companion = CompanionName.resolved(store.settings.name)
        let memories = MemorySummary.inputs(store.aboutYou)[section] ?? []
        let shown = store.memorySummary.shown(store.aboutYou, hasMaterial: store.settings.memoryEnabled, chosen: app.brain.chosenInSettings)
            .first { item in item.section == section }
        ScreenTemplate(title: section.title(name: companion, user: SmithContext.userName(store.snapshot)), showsBack: true) {
            // This part of the summary as written, in full, then the memories saved under it
            SurfaceCard {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    if let text = shown?.fullText {
                        Text(verbatim: text)
                            .font(Theme.openSans(17)).foregroundStyle(Theme.planText).lineSpacing(6)
                            .multilineTextAlignment(.leading).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if shown?.isCurrent == false { SmithText("Waiting to be brought up to date.", .caption) }
                    } else {
                        SmithText(memories.isEmpty ? "Nothing written for this part yet." : "This part of the summary is still to be written.", .detail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            SectionHeading(title: "Saved memories")
            // A part about them is written from everything there is to go on, not only saved memories
            if section.isWrittenFromEverything {
                SmithText(memories.isEmpty
                          ? "\(companion) hasn't saved anything under this yet. This part of the summary is written from your entries, your conversations and what you chose in Settings."
                          : "Change or delete any of these and this part is written again. It also draws on your entries, your conversations and what you chose in Settings.",
                          .caption)
            }
            MemoryList(memories: memories, emptyText: "No saved memories here yet.")
        }
    }
}
