import SwiftUI
import SmithCore

/// Context: what the companion carries from one conversation to the next.
struct ContextScreen: View {
    @Environment(AppModel.self) private var app
    enum Tab: String, CaseIterable { case memory, threads, insights
        var title: String { switch self { case .memory: "Memory"; case .threads: "Threads"; case .insights: "Insights" } }
    }
    @State private var tab = Tab.memory

    var body: some View {
        ScreenTemplate(title: "Context", showsBack: true) {
            TabStrip(tabs: Tab.allCases, selection: $tab) { $0.title }
        } content: {
            switch tab {
            case .memory: MemoryOverview()
            case .threads: threads
            case .insights: insights
            }
        }
    }

    /// The memories about what is under way, as written in the memory summary.
    @ViewBuilder private var threads: some View {
        let sections = MemorySummary.inputs(app.store.aboutYou)
        let underway = (sections[.endeavors] ?? []) + (sections[.circumstances] ?? [])
        if underway.isEmpty {
            SurfaceCard { SmithText("Nothing under way yet. Threads appear as you talk about what you are working on.", .detail) }
        } else {
            RowGroup {
                ForEach(underway) { memory in ListRow(icon: "clock", title: memory.text, accessory: .none) }
            }
        }
    }

    /// How the memory is made up: how many memories of each kind.
    @ViewBuilder private var insights: some View {
        let sections = MemorySummary.inputs(app.store.aboutYou)
        let companion = CompanionName.resolved(app.store.settings.name)
        RowGroup {
            ForEach(MemorySummary.Section.allCases, id: \.self) { section in
                ListRow(icon: "circle.hexagongrid", title: section.title(name: companion), accessory: .count(sections[section]?.count ?? 0))
            }
        }
    }
}
