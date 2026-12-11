import SwiftUI
import SmithCore

/// An entry's tags, as Chronicles' quick entry shows them in its foot: each tag a 32-tall pill
/// with an accent edge and a ×, then "Add tag" (a tag and the words, a little faded), which opens
/// a dashed accent box to type one. Return or a comma adds it.
struct EntryTagsField: View {
    @Binding var tags: [String]
    @State private var isAdding = false
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        FlowLayout(spacing: 10) {
            ForEach(tags, id: \.self) { tag in
                Button { tags.removeAll { $0 == tag } } label: {
                    HStack(spacing: 8) {
                        Text(verbatim: tag)
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                    }
                    .font(Theme.openSans(14)).foregroundStyle(EntryStyle.accent)
                    .padding(.horizontal, 14).frame(height: 32)
                    .overlay(Capsule().strokeBorder(EntryStyle.accent, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityLabel("Remove tag \(tag)")
            }
            if isAdding {
                TextField("", text: $typed, prompt: entryPrompt("Tag"))
                    .textFieldStyle(.plain).focusEffectDisabled().focused($isTyping)
                    .font(Theme.openSans(14)).foregroundStyle(EntryStyle.textSecondary)
                    .padding(.horizontal, 14).frame(width: 160, height: 32)
                    .overlay(Capsule().strokeBorder(EntryStyle.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .onSubmit(commit)
                    .onChange(of: typed) { _, newText in if newText.contains(",") { commit() } }
                    .onChange(of: isTyping) { _, typing in if !typing { commit(); isAdding = false } }
                    .accessibilityLabel("New tag")
            } else if tags.count < EntryTags.perEntry {
                Button { isAdding = true; isTyping = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "tag").font(.system(size: 16, weight: .light))
                        Text(verbatim: "Add tag")
                    }
                    .font(Theme.openSans(15)).foregroundStyle(EntryStyle.textMuted)
                    .frame(height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func commit() {
        for piece in typed.split(separator: ",") { tags = EntryTags.adding(String(piece), to: tags) }
        typed = ""
    }
}
