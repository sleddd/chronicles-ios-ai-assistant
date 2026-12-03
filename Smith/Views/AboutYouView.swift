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
                .buttonStyle(.plain)
                Spacer()
                Toggle("Learning", isOn: Binding(get: { !store.aboutYou.paused }, set: { store.aboutYou.paused = !$0 }))
                    .toggleStyle(.switch).font(Theme.rounded(12)).fixedSize()
            }
            .padding(.top, 10)

            ForEach(Fact.Category.allCases, id: \.self) { c in
                let facts = store.aboutYou.facts.filter { $0.category == c && (search.isEmpty || $0.text.localizedCaseInsensitiveContains(search)) }
                if !facts.isEmpty {
                    SectionLabel(c.label)
                    VStack(spacing: 24) { ForEach(facts) { f in factRow(f) } }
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
                        HStack { Caps(Day.short(c.day), size: 8.5); Spacer()
                            Button("Edit") { editingSummary = c }.buttonStyle(.plain).foregroundStyle(Theme.violet)
                            Button { store.deleteConversation(c.id) } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                                .help("Delete this summary").accessibilityLabel("Delete this summary")
                        }.font(Theme.rounded(12, .medium))
                        Text(c.text).font(Theme.rounded(14))
                    }
                }
            }

            if !store.aboutYou.dontLearn.isEmpty {
                SectionLabel("Won't learn again")
                // Each can be removed: these words go along with every request, so they're yours to clear
                ForEach(store.aboutYou.dontLearn) { d in
                    HStack {
                        Text(d.marker).font(Theme.rounded(12)).foregroundStyle(Theme.dim)
                        Spacer()
                        Button { store.aboutYou.removeDontLearn(d.id) } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).foregroundStyle(Theme.dim)
                            .accessibilityLabel("Remove \(d.marker)")
                    }
                }
            }

            Button("Clear everything") { confirmClear = true }.buttonStyle(.plain).foregroundStyle(Theme.rose).font(Theme.rounded(13, .medium)).padding(.top, 24)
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
                Caps("\(f.sourceLabel), \(f.updatedAt.formatted(.dateTime.day().month(.abbreviated)))", size: 8, color: Theme.faint)
                if !f.confirmed {
                    HStack(spacing: 14) {
                        Button("Keep") { store.aboutYou.confirm(f.id) }.foregroundStyle(Theme.violet)
                        Button("Not right") { store.aboutYou.delete(f.id) }.foregroundStyle(Theme.dim)
                    }.buttonStyle(.plain).font(Theme.rounded(12, .medium))
                }
            }
            Spacer()
            Button { editing = f } label: { Image(systemName: "pencil") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                .help("Edit").accessibilityLabel("Edit")
            Button { undo = store.aboutYou.delete(f.id) } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.dim)
                .help("Delete").accessibilityLabel("Delete")
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(.ultraThinMaterial.opacity(0.5), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(.white.opacity(f.confirmed ? 0.09 : 0.3), style: StrokeStyle(lineWidth: 1, dash: f.confirmed ? [] : [4, 4])))
    }
}
