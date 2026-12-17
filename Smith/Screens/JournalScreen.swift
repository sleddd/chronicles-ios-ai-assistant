import SwiftUI
import SmithCore

/// The Journal tab: the entries (a list to search and narrow to a topic), the media journal (cards
/// with their covers, or a list), and the topics (each opening its entries). Every entry opens in
/// the quick entry's form to edit, as in Chronicles. Only what Chronicles lets Smith see is here.
struct JournalScreen: View {
    enum Tab: String, CaseIterable { case entries, media, topics
        var title: String { rawValue.capitalized }
        var icon: String {
            switch self { case .entries: "doc.text"; case .media: "photo"; case .topics: "square.3.layers.3d" }
        }
    }

    @Environment(AppModel.self) private var app
    @State private var tab = Tab.entries
    @State private var entries: [LiveEntry] = []
    @State private var topicNames: [Int: String] = [:]
    /// The entries as the lists show them, and how many each topic has: made once each time the
    /// entries are loaded, not on every redraw or letter typed in the search.
    @State private var items: [JournalLibrary.Item] = []
    @State private var entryCountByTopic: [Int: Int] = [:]
    @State private var search = ""
    @State private var topicFilter: Int?
    @State private var mediaType: String?
    @State private var mediaShelf: String?
    @State private var mediaAsGrid = true
    @State private var editing: EditedEntry?
    @State private var newestFirst = true
    @State private var entriesAsGrid = false
    @State private var isSearching = false
    @State private var entryToDelete: Int?
    /// How many entries are drawn: twenty, and twenty more each time the end comes into view.
    @State private var entriesShown = Self.entryPage
    private static let entryPage = 20
    /// The topic open on Topics (the first on a wide page until one is chosen).
    @State private var chosenTopic: Int?
    @State private var isAddingTopic = false
    @State private var newTopicName = ""
    @State private var topicProblem: String?
    /// How wide the page's content is: the topics sit beside the entries from this wide on.
    @State private var contentWidth: CGFloat = 0
    private static let topicsBesideFrom: CGFloat = 900

    /// An entry opened to edit.
    struct EditedEntry: Identifiable { let entry: LiveEntry; var id: Int { entry.id } }

    var body: some View {
        ScreenTemplate(title: "Journal", showsWallpaper: true) {
            // A line about it, then the tabs as boxes, each its icon over its name
            VStack(alignment: .leading, spacing: 30) {
                Text(verbatim: "Your thoughts, reflections, and moments over time.")
                    .font(Theme.openSans(16)).foregroundStyle(Theme.planText.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                SegmentTabs(tabs: Tab.allCases, selection: $tab, title: { $0.title }, icon: { $0.icon })
            }
            .padding(.top, 4).padding(.bottom, 10)
        } content: {
            Group {
                if !app.chronicles.isUnlocked {
                    SmithText("Unlock Smith to see your journal.", .detail)
                } else {
                    switch tab {
                    case .entries: entriesTab
                    case .media: mediaTab
                    case .topics: topicsTab
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { newWidth in
                if abs(newWidth - contentWidth) >= 1 { contentWidth = newWidth }
            }
        }
        // Another search, topic or order starts again from the first twenty
        .onChange(of: search) { entriesShown = Self.entryPage }
        .onChange(of: topicFilter) { entriesShown = Self.entryPage }
        .onChange(of: newestFirst) { entriesShown = Self.entryPage }
        .alert("Delete this entry?", isPresented: Binding(get: { entryToDelete != nil }, set: { if !$0 { entryToDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let entryID = entryToDelete { Task { _ = await app.chronicles.deleteEntry(entryID) } }
                entryToDelete = nil
            }
            Button("Cancel", role: .cancel) { entryToDelete = nil }
        } message: { Text("It goes from Chronicles. A copy is kept in Chronicles’ list of the AI app’s changes, to put back.") }
        // Read again whenever Smith has synced (an edit saved here, or a change in Chronicles)
        .task(id: app.chronicles.lastSync) {
            let journal = await app.chronicles.journal()
            entries = journal.entries; topicNames = journal.topics
            items = JournalLibrary.items(journal.entries, topics: journal.topics)
            entryCountByTopic = JournalLibrary.counts(items)
        }
        .sheet(item: $editing) { opened in EntryEditorView(editing: opened.entry).smithSheet().environment(app) }
    }

    /// Room between the tabs and the filters under them, and between the filters and the list.
    static let underTabs: CGFloat = 8
    static let overList: CGFloat = 16
    private func open(_ entryID: Int) { if let entry = entries.first(where: { $0.id == entryID }) { editing = EditedEntry(entry: entry) } }
    private func icon(_ topicID: Int?) -> String { TopicIcons.symbol(for: topicID.flatMap { app.store.snapshot?.topicIcons?[String($0)] }) }

    // MARK: entries

    @ViewBuilder private var entriesTab: some View {
        if contentWidth >= Self.topicsBesideFrom {
            // The entries, and the topics beside them
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) { entriesColumn(excerptLines: 2) }.frame(maxWidth: .infinity)
                VStack(spacing: 20) {
                    JournalTopicsCard(topics: topicRows, onTopic: { topicFilter = $0; search = "" }, onViewAll: { tab = .topics })
                    ExploreTopicsCard { withAnimation(.easeInOut(duration: 0.2)) { tab = .topics } }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 340)
            }
        } else {
            entriesColumn(excerptLines: 1)
        }
    }

    /// "Entries", its search, order and list | grid; the topic it's narrowed to; then the entries.
    @ViewBuilder private func entriesColumn(excerptLines: Int) -> some View {
        let shown = JournalLibrary.sorted(JournalLibrary.filter(items, topicID: topicFilter, search: search), newestFirst: newestFirst)
        HStack(spacing: 14) {
            Text(verbatim: "Entries").font(Theme.workSans(28, .light)).foregroundStyle(Theme.planText)
            Spacer(minLength: 0)
            Button { withAnimation(.easeInOut(duration: 0.2)) { isSearching.toggle(); if !isSearching { search = "" } } } label: {
                Image(systemName: isSearching ? "xmark" : "magnifyingglass").font(.system(size: 18, weight: .light))
                    .foregroundStyle(isSearching ? Theme.planAccent : Theme.planText).frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.tap).accessibilityLabel(isSearching ? "Close the search" : "Search entries")
            orderMenu
            layoutSwitch
        }
        .padding(.top, 6)
        if isSearching { JournalSearchField(text: $search) }
        if let topicFilter {
            // The topic it's narrowed to, a tap to show every topic again
            Button { self.topicFilter = nil } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon(topicFilter)).font(.system(size: 14, weight: .light))
                    Text(verbatim: topicNames[topicFilter] ?? "Topic")
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                }
                .font(Theme.openSans(14)).foregroundStyle(Theme.planAccent)
                .padding(.horizontal, 14).frame(height: 32)
                .overlay(Capsule().strokeBorder(Theme.planAccent, lineWidth: 1))
            }
            .buttonStyle(.tap).accessibilityLabel("Show every topic")
        }
        if shown.isEmpty {
            SmithText(items.isEmpty ? "No entries yet. The + below writes one." : "Nothing matches.", .detail).padding(.top, 8)
        } else if entriesAsGrid {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14, alignment: .top)], spacing: 14) {
                ForEach(shown.prefix(entriesShown)) { item in
                    JournalEntryTile(item: item, icon: icon(item.topicID), onOpen: { open(item.id) }, onFavorite: { star(item) })
                }
            }
            moreEntries(shown.count)
        } else {
            // No cards: a line between entries; twenty at first, more as the end comes into view
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.prefix(entriesShown).enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Rectangle().fill(Theme.planDivider).frame(height: 1) }
                    JournalEntryCard(item: item, icon: icon(item.topicID), excerptLines: excerptLines,
                                     onOpen: { open(item.id) }, onFavorite: { star(item) }, onDelete: { entryToDelete = item.id })
                        .padding(.vertical, 14)
                }
            }
            moreEntries(shown.count)
        }
    }

    /// The next twenty, when there are more and the end of the list is on screen.
    @ViewBuilder private func moreEntries(_ total: Int) -> some View {
        if total > entriesShown {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 14)
                .onScrollVisibilityChange(threshold: 0.5) { visible in if visible { entriesShown += Self.entryPage } }
                .accessibilityLabel("Loading more entries")
        }
    }

    /// Each topic in use, with how many entries it has and its icon, A–Z.
    private var topicRows: [(id: Int, name: String, count: Int, icon: String)] {
        entryCountByTopic.compactMap { id, count in topicNames[id].map { (id: id, name: $0, count: count, icon: icon(id)) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func star(_ item: JournalLibrary.Item) {
        Task { _ = await app.chronicles.setEntryFavorite(item.id, !item.isFavorite) }
    }

    /// Newest or Oldest first.
    private var orderMenu: some View {
        Menu {
            Button("Newest") { newestFirst = true }
            Button("Oldest") { newestFirst = false }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: newestFirst ? "Newest" : "Oldest")
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
            }
            .font(Theme.openSans(15, weightValue: 500)).foregroundStyle(Theme.planAccent)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Order of the entries")
    }

    /// List | grid, as a pair of boxes, the chosen one lit.
    private var layoutSwitch: some View {
        HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { asGrid in
                Button { entriesAsGrid = asGrid } label: {
                    Image(systemName: asGrid ? "square.grid.2x2" : "list.bullet").font(.system(size: 15, weight: .regular))
                        .foregroundStyle(entriesAsGrid == asGrid ? Theme.planAccent : Theme.planSecondary)
                        .frame(width: 38, height: 32)
                        .background(entriesAsGrid == asGrid ? Theme.planAccent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain).accessibilityLabel(asGrid ? "Show as tiles" : "Show as a list")
                .accessibilityAddTraits(entriesAsGrid == asGrid ? .isSelected : [])
            }
        }
        .padding(3)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }

    // MARK: media

    @ViewBuilder private var mediaTab: some View {
        let cards = JournalLibrary.media(entries, topics: topicNames, type: mediaType, shelf: mediaShelf)
        HStack(spacing: 18) {
            mediaMenu
            shelfMenu
            Spacer(minLength: 0)
            layoutButton(asGrid: false, symbol: "line.3.horizontal", label: "Show as a list")
            layoutButton(asGrid: true, symbol: "square.grid.2x2", label: "Show as cards")
        }
        .padding(.top, Self.underTabs).padding(.bottom, Self.overList)
        if cards.isEmpty {
            SmithText("Nothing here yet. Add a book, film, show or album with the + below, in your Media topic.", .detail).padding(.top, 8)
        } else if mediaAsGrid {
            // As many cards across as fit, never more than four
            let across = min(4, max(1, Int((contentWidth + 16) / (160 + 16))))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: across), spacing: 16) {
                ForEach(cards) { card in
                    Button { open(card.id) } label: { MediaCardView(card: card) }.buttonStyle(.tap)
                }
            }
        } else {
            DividedRows(rowPadding: 12) {
                ForEach(cards) { card in
                    Button { open(card.id) } label: { MediaRowView(card: card) }.buttonStyle(.tap)
                }
            }
        }
    }

    private static let mediaChoices: [(type: String?, name: String)] = [(nil, "All Media"), ("book", "Books"), ("movie", "Films"), ("tv", "Series"), ("music", "Music")]

    private var mediaMenu: some View {
        Menu {
            ForEach(Self.mediaChoices, id: \.name) { choice in Button(choice.name) { mediaType = choice.type } }
        } label: {
            HStack(spacing: 10) {
                Text(verbatim: Self.mediaChoices.first { $0.type == mediaType }?.name ?? "All Media")
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold))
            }
            .font(Theme.openSans(17)).foregroundStyle(mediaType == nil ? Theme.planText : Theme.planAccent)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Show one kind of media")
    }

    /// "All shelves ⌄", or the shelf it's narrowed to (Active, Want to, Finished…).
    private var shelfMenu: some View {
        Menu {
            Button("All shelves") { mediaShelf = nil }
            ForEach(JournalLibrary.shelves, id: \.value) { shelf in Button(shelf.label) { mediaShelf = shelf.value } }
        } label: {
            HStack(spacing: 10) {
                Text(verbatim: JournalLibrary.shelves.first { $0.value == mediaShelf }?.label ?? "All shelves").lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold))
            }
            .font(Theme.openSans(17)).foregroundStyle(mediaShelf == nil ? Theme.planText : Theme.planAccent)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Show one shelf")
    }

    private func layoutButton(asGrid: Bool, symbol: String, label: String) -> some View {
        Button { mediaAsGrid = asGrid } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .light))
                .foregroundStyle(mediaAsGrid == asGrid ? Theme.planAccent : Theme.planText)
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.tap).accessibilityLabel(label).accessibilityAddTraits(mediaAsGrid == asGrid ? .isSelected : [])
    }

    // MARK: topics

    /// Each topic (but Smith's own), with how many entries it has and its icon, A–Z.
    private var allTopics: [(id: Int, name: String, count: Int, icon: String)] {
        topicNames.filter { SmithTopics.which($0.value) == nil }
            .map { (id: $0.key, name: $0.value, count: entryCountByTopic[$0.key] ?? 0, icon: icon($0.key)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @ViewBuilder private var topicsTab: some View {
        let topics = allTopics
        if contentWidth >= Self.topicsBesideFrom {
            // The topics, and the one chosen beside them (the first until one is)
            HStack(alignment: .top, spacing: 20) {
                WidgetPanel { topicList(topics, marksChosen: true) }.fixedSize(horizontal: false, vertical: true).frame(width: 380)
                // The chosen topic and its entries sit on the page, no card behind them
                Group {
                    if let chosen = topics.first(where: { $0.id == chosenTopic }) ?? topics.first { topicDetail(chosen) }
                    else { SmithText("No topics yet. + adds one.", .detail) }
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else if let chosen = topics.first(where: { $0.id == chosenTopic }) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { chosenTopic = nil } } label: {
                Label("Topics", systemImage: "chevron.left").font(Theme.openSans(16, weightValue: 500)).foregroundStyle(Theme.planAccent)
            }
            .buttonStyle(.tap)
            topicDetail(chosen)
        } else {
            WidgetPanel { topicList(topics, marksChosen: false) }
        }
    }

    /// "Topics", what they're for and + to add one, then every topic with its count.
    private func topicList(_ topics: [(id: Int, name: String, count: Int, icon: String)], marksChosen: Bool) -> some View {
        let lit = marksChosen ? (chosenTopic ?? topics.first?.id) : nil
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Topics").font(Theme.workSans(26, .light)).foregroundStyle(Theme.planText)
                    Text(verbatim: "Organize and explore your journal by theme.").font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary)
                }
                Spacer()
                Button { newTopicName = ""; isAddingTopic = true } label: {
                    Image(systemName: "plus").font(.system(size: 20, weight: .light)).foregroundStyle(Theme.planText)
                        .frame(width: 48, height: 48).background(Theme.planAccent.opacity(0.22), in: Circle())
                }
                .buttonStyle(.tap).accessibilityLabel("Add a topic")
            }
            if let topicProblem { SmithText(topicProblem, .detail, color: Theme.rose) }
            VStack(spacing: 4) {
                ForEach(topics, id: \.id) { topic in
                    let isLit = topic.id == lit
                    Button { withAnimation(.easeInOut(duration: 0.2)) { chosenTopic = topic.id } } label: {
                        HStack(spacing: 16) {
                            Image(systemName: topic.icon).font(.system(size: 20, weight: .light)).foregroundStyle(Theme.planAccent).frame(width: 28)
                            Text(verbatim: topic.name).font(Theme.openSans(17)).foregroundStyle(Theme.planText).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: "\(topic.count)").font(Theme.openSans(15)).foregroundStyle(Theme.planText)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.planSecondary)
                        }
                        .padding(.leading, 16).padding(.trailing, 8).frame(height: 50)
                        .activeMark(isLit)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.planDivider).frame(height: 1).padding(.leading, 16) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.tap)
                    .accessibilityLabel("\(topic.name), \(topic.count) entries")
                    .accessibilityAddTraits(isLit ? .isSelected : [])
                }
            }
        }
        .alert("New topic", isPresented: $isAddingTopic) {
            TextField("Name", text: $newTopicName)
            Button("Add") { addTopic() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It's made in Chronicles, with your other topics.") }
    }

    /// One topic: its icon, name, how many entries and what it holds, then its entries.
    @ViewBuilder private func topicDetail(_ topic: (id: Int, name: String, count: Int, icon: String)) -> some View {
        let entries = JournalLibrary.sorted(JournalLibrary.filter(items, topicID: topic.id), newestFirst: newestFirst)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 18) {
                Image(systemName: topic.icon).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.planAccent)
                    .frame(width: 80, height: 80).background(Theme.planAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: topic.name).font(Theme.workSans(32, .light)).foregroundStyle(Theme.planText).lineLimit(1)
                    Text(verbatim: (["\(topic.count) \(topic.count == 1 ? "entry" : "entries")"] + [Self.about(topic.name)].compactMap { $0 }).joined(separator: " • "))
                        .font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Menu {
                    Button { topicFilter = topic.id; search = ""; tab = .entries } label: { Label("Show in Entries", systemImage: "doc.text") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 17)).foregroundStyle(Theme.planText)
                        .frame(width: 48, height: 48).background(Color.white.opacity(0.06), in: Circle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More for \(topic.name)")
            }
            Rectangle().fill(Theme.planDivider).frame(height: 1).padding(.vertical, 20)
            HStack {
                Text(verbatim: "Entries (\(entries.count))").font(Theme.workSans(24, .light)).foregroundStyle(Theme.planText)
                Spacer()
                orderMenu
            }
            .padding(.bottom, 6)
            if entries.isEmpty {
                SmithText("Nothing here yet. The + below writes one.", .detail).padding(.top, 8)
            } else {
                DividedRows(rowPadding: 14) {
                    ForEach(entries) { item in
                        Button { open(item.id) } label: {
                            HStack(spacing: 18) {
                                Image(systemName: "doc.text").font(.system(size: 20, weight: .light)).foregroundStyle(Theme.planText.opacity(0.85)).frame(width: 26)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: item.title.isEmpty ? "Untitled" : item.title).font(Theme.openSans(17)).foregroundStyle(Theme.planText).lineLimit(1)
                                    if !item.excerpt.isEmpty {
                                        Text(verbatim: item.excerpt).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Text(verbatim: item.created.formatted(.dateTime.month(.abbreviated).day().year()))
                                    .font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).fixedSize()
                                Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.planSecondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.tap)
                    }
                }
            }
        }
    }

    /// What a topic holds, by its kind (none for a topic of words alone, but the journal).
    static func about(_ topicName: String) -> String? {
        if topicName.trimmingCharacters(in: .whitespaces).lowercased() == "journal" { return "Your thoughts and reflections." }
        guard let kind = EntryKind.of(topicName: topicName) else { return nil }
        switch kind {
        case .task: return "What needs doing."
        case .goal: return "What you're working toward."
        case .milestone: return "Steps along the way to your goals."
        case .food: return "What you eat."
        case .medication: return "Your medications and doses."
        case .symptom: return "How you're feeling, and when."
        case .exercise: return "Your activity, progress, and movement."
        case .event: return "Plans and occasions."
        case .meeting: return "Meetings and who was there."
        case .allergy: return "What you react to."
        case .shoppingList: return "What to buy."
        case .recipe: return "Recipes to cook."
        case .priorities: return "What matters most each day."
        case .wins: return "What went well."
        case .wellness: return "Your daily check-ins."
        case .menuPlan: return "What you'll eat each week."
        case .change: return "Changes you've made."
        case .routine: return "Your exercise routines."
        case .trainingPlan: return "Training toward something."
        case .timeTracking: return "Where your time goes."
        case .media: return "Books, films, shows, and music."
        case .habit: return "What you keep doing."
        case .condition: return "Health conditions you have."
        }
    }

    private func addTopic() {
        let name = newTopicName
        topicProblem = nil
        Task {
            if let problem = await app.chronicles.createTopic(named: name) { topicProblem = problem }
        }
    }
}

/// The journal's search box: a magnifying glass, then what to look for.
struct JournalSearchField: View {
    @Binding var text: String
    var prompt = "Search entries"
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(Theme.planSecondary)
            TextField("", text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Theme.planSecondary))
                .textFieldStyle(.plain).focusEffectDisabled().focused($isFocused)
                .font(Theme.openSans(16)).foregroundStyle(Theme.planText)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.planSecondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .overlay(Capsule().strokeBorder(isFocused ? Theme.planAccent : Color.white.opacity(0.14), lineWidth: 1))
    }
}

/// One entry in the journal: its topic's icon, its name, a line or two of it, and when and where.
struct JournalEntryRow: View {
    let item: JournalLibrary.Item
    let icon: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon).font(.system(size: 18, weight: .light)).foregroundStyle(Theme.planAccent).frame(width: 26).padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: item.title.isEmpty ? "Untitled" : item.title)
                    .font(Theme.openSans(17, weightValue: 600)).foregroundStyle(Theme.planText).lineLimit(2)
                if !item.excerpt.isEmpty {
                    Text(verbatim: item.excerpt).font(Theme.openSans(15)).foregroundStyle(Theme.planSecondary).lineLimit(2).lineSpacing(3)
                }
                Text(verbatim: ([item.created.formatted(.dateTime.month(.abbreviated).day().year()), item.topicName] + item.tags.prefix(3).map { "#\($0)" })
                    .joined(separator: " · "))
                    .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary.opacity(0.85)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.isFavorite { Image(systemName: "heart.fill").font(.system(size: 13)).foregroundStyle(Theme.planAccent).padding(.top, 4) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
