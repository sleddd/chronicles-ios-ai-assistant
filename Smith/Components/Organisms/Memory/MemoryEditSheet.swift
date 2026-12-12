import SwiftUI
import SmithCore

/// One memory, opened to read in full, change or delete. Saved changes go to Chronicles with the
/// rest of the companion's memory.
struct MemoryEditSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let memory: Fact
    @State private var text: String
    @State private var confirmDelete = false

    init(memory: Fact) {
        self.memory = memory
        _text = State(initialValue: memory.text)
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                HStack {
                    Button("Cancel") { dismiss() }.buttonStyle(.tap).font(Theme.openSans(16)).foregroundStyle(Theme.soft)
                    Spacer()
                    SmithText("Memory", .sectionTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Save") { save() }.buttonStyle(.tap).font(Theme.openSans(16, .medium))
                        .foregroundStyle(canSave ? Theme.accent : Theme.faint).disabled(!canSave)
                }
                TextEditor(text: $text)
                    .font(Theme.openSans(16)).foregroundStyle(Theme.text)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 140)
                    .fieldSurface()
                SmithText(details, .caption)
                Button { confirmDelete = true } label: {
                    Label("Delete this memory", systemImage: "trash").font(Theme.openSans(15, .medium))
                }
                .buttonStyle(.tap).foregroundStyle(Theme.rose)
                Spacer(minLength: 0)
            }
            .padding(Theme.Space.extraLarge)
            .frame(maxWidth: Theme.contentColumn).frame(maxWidth: .infinity)
        }
        .foregroundStyle(Theme.text).preferredColorScheme(.dark)
        .alert("Delete this memory?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(CompanionName.resolved(app.store.settings.name)) will no longer remember it. It's removed here and, after the next sync, in Chronicles.")
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmed.isEmpty && trimmed != memory.text }

    /// What kind of memory it is and when it last changed.
    private var details: String {
        "\(memory.category.label) · updated \(memory.updatedAt.formatted(date: .abbreviated, time: .omitted))"
    }

    private func save() {
        guard canSave else { return }
        app.store.aboutYou.edit(memory.id, text: trimmed)
        dismiss()
    }

    private func delete() {
        _ = app.store.aboutYou.delete(memory.id)
        dismiss()
    }
}
