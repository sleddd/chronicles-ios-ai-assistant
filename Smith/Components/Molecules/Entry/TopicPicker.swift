import SwiftUI
import SmithCore

/// A topic the quick entry can write to, or one of Budget & bills' forms (Bill, Spending).
struct EntryTopic: Identifiable, Equatable {
    let id: Int
    let name: String
    /// Chronicles' icon name, when the topic has one.
    let icon: String?
    /// Bill or Spending: saved to Budget & bills, not the journal.
    var finance: QuickFinance? = nil

    /// Bill and Spending in the list, under ids no topic has.
    static func of(_ finance: QuickFinance) -> EntryTopic {
        EntryTopic(id: finance == .bill ? -1 : -2, name: finance.name, icon: finance.icon, finance: finance)
    }
}

/// Chronicles' topic picker: the chosen topic's name in lower case, in the accent, with a small
/// chevron, after its icon. It opens a list with a search box at the top and every topic A–Z,
/// each with its icon.
struct TopicPicker: View {
    let topics: [EntryTopic]
    let selectedID: Int?
    let onSelect: (Int) -> Void
    @State private var isOpen = false
    @State private var search = ""

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 10) {
                // The chosen topic's icon, then its name
                Image(systemName: TopicIcons.symbol(for: selected?.icon)).font(.system(size: 17, weight: .light))
                Text(verbatim: Self.capitalized(selectedName))
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .font(EntryStyle.prompt).foregroundStyle(EntryStyle.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Topic: \(selectedName)")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { list.presentationCompactAdaptation(.popover).smithSheet() }
    }

    private var selected: EntryTopic? { topics.first { $0.id == selectedID } }
    private var selectedName: String { selected?.name ?? "Journal" }

    private var ordered: [EntryTopic] {
        let matching = search.trimmingCharacters(in: .whitespaces).isEmpty ? topics
            : topics.filter { $0.name.localizedCaseInsensitiveContains(search.trimmingCharacters(in: .whitespaces)) }
        // Every topic, Bill and Spending among them, A–Z
        return matching.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The topic's name with a capital first letter ("Event", "Shopping list").
    static func capitalized(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    static func isJournal(_ topic: EntryTopic) -> Bool { topic.name.trimmingCharacters(in: .whitespaces).lowercased() == "journal" }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(EntryStyle.textMuted)
                TextField("", text: $search, prompt: entryPrompt("Type to search topics..."))
                    .textFieldStyle(.plain).focusEffectDisabled()
                    .font(Theme.openSans(14)).foregroundStyle(EntryStyle.textSecondary)
            }
            .padding(.horizontal, 14).frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1) }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(ordered) { topic in
                        Button { onSelect(topic.id); isOpen = false; search = "" } label: {
                            HStack(spacing: 12) {
                                Image(systemName: TopicIcons.symbol(for: topic.icon)).font(.system(size: 15, weight: .light))
                                    .foregroundStyle(EntryStyle.textMuted).frame(width: 17)
                                Text(verbatim: topic.name).font(Theme.openSans(15))
                                    .foregroundStyle(topic.id == selectedID ? EntryStyle.accent : EntryStyle.textSecondary)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .overlay(alignment: .bottom) { Rectangle().fill(EntryStyle.borderSubtle.opacity(0.5)).frame(height: 1) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 320)
        }
        .frame(width: 260)
        .background(EntryStyle.panel)
        .environment(\.colorScheme, .dark)
    }
}
