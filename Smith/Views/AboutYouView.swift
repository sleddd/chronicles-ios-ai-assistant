import SwiftUI
import SmithCore

/// Me: everything Smith knows about you, to view, edit, confirm, add or delete.
struct AboutYouView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var editing: Fact?
    @State private var adding = false
    @State private var undo: Fact?
    @State private var confirmClear = false
    @State private var editingSummary: ConversationSummary?

    var body: some View {
        @Bindable var store = app.store
        let name = store.settings.name
        GlassSheet(title: "About you") {
            SearchPill(text: $search, prompt: "Search what \(name) knows")
            HStack {
                Button { adding = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").foregroundStyle(Theme.teal)
                        Text("Add something about me").foregroundStyle(Theme.text)
                    }
                    .font(Theme.rounded(14, .medium)).padding(.horizontal, 16).frame(height: 38)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.13)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.tap)
                Spacer()
                Toggle("Learning", isOn: Binding(get: { !store.aboutYou.paused }, set: { store.aboutYou.paused = !$0 }))
                    .toggleStyle(.switch).font(Theme.rounded(12)).fixedSize()
            }
            .padding(.top, 10)

            // In the sections Smith keeps them in: about you first, then his own
            let shown = store.aboutYou.facts.filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) }
            ForEach([false, true], id: \.self) { his in
                let mine = shown.filter { $0.aboutSmith == his }
                let sections = Array(Set(mine.map(\.sectionName))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                ForEach(sections, id: \.self) { section in
                    SectionLabel(his ? "\(name)'s own · \(section)" : section)
                    VStack(spacing: 24) { ForEach(mine.filter { $0.sectionName == section }) { f in factRow(f) } }
                }
            }
            if store.aboutYou.facts.isEmpty {
                Text("Nothing yet. \(name) learns from what you say, and you can add things yourself.")
                    .foregroundStyle(Theme.dim).font(Theme.rounded(14)).padding(.top, 16)
            }

            SectionLabel("Conversations")
            if store.conversations.isEmpty { Text("No conversation summaries yet.").foregroundStyle(Theme.dim).font(Theme.rounded(13)) }
            // Built as they scroll into view: the summaries are never pruned
            LazyVStack(spacing: 24) {
                ForEach(store.conversations.reversed()) { c in
                    GlassCard {
                        HStack { Caption(Day.short(c.day), size: 8.5); Spacer()
                            Button("Edit") { editingSummary = c }.buttonStyle(.tap).foregroundStyle(Theme.violet)
                            Button { store.deleteConversation(c.id) } label: { Image(systemName: "trash") }.buttonStyle(.tap).foregroundStyle(Theme.dim)
                                .help("Delete this summary").accessibilityLabel("Delete this summary")
                        }.font(Theme.rounded(12, .medium))
                        Text(c.text).font(Theme.rounded(14))
                    }
                }
            }

            Button("Clear everything") { confirmClear = true }.buttonStyle(.tap).foregroundStyle(Theme.rose).font(Theme.rounded(13, .medium)).padding(.top, 24)
        }
        .overlay(alignment: .bottom) {
            if let u = undo {
                HStack { Text("Deleted"); Button("Undo") { store.aboutYou.undoDelete(u); undo = nil }.foregroundStyle(Theme.violet) }
                    .font(Theme.rounded(13, .medium)).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 20)
                    .task(id: u.id) { try? await Task.sleep(for: .seconds(5)); if undo?.id == u.id { undo = nil } }
            }
        }
        .sheet(item: $editing) { FactEditor(fact: $0).environment(\.pageClose, nil) }
        .sheet(isPresented: $adding) { FactEditor(fact: nil).environment(\.pageClose, nil) }
        .sheet(item: $editingSummary) { s in SummaryEditor(summary: s).environment(\.pageClose, nil) }
        .alert("Clear everything \(store.settings.name) knows about you?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { store.aboutYou.clearAll(); store.clearConversations() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This deletes every fact and conversation summary on this device and, after the next sync, on the other.") }
    }

    private func factRow(_ f: Fact) -> some View {
        @Bindable var store = app.store
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text(f.text).font(Theme.rounded(14, .regular)).lineSpacing(3)
                Caption("\(f.sourceLabel), \(f.updatedAt.formatted(.dateTime.day().month(.abbreviated)))", size: 8, color: Theme.faint)
            }
            Spacer()
            Button { editing = f } label: { Image(systemName: "pencil") }.buttonStyle(.tap).foregroundStyle(Theme.dim)
                .help("Edit").accessibilityLabel("Edit")
            Button { undo = store.aboutYou.delete(f.id) } label: { Image(systemName: "trash") }.buttonStyle(.tap).foregroundStyle(Theme.dim)
                .help("Delete").accessibilityLabel("Delete")
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(.ultraThinMaterial.opacity(0.5), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(.white.opacity(0.09)))
    }
}
