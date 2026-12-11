import SwiftUI
import SmithCore

/// What is typed in the entry editor and not saved yet.
struct EntryDraft: Equatable {
    var text = ""
    var tags: [String] = []
    var topicID: Int?
}

/// The entry editor: its own view, opened by the + on every screen. A topic, the words,
/// and tags; saved to Chronicles. What was typed stays until it is saved.
struct EntryEditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var topics: [(id: Int, name: String)] = []
    @State private var newTag = ""
    @State private var isSaving = false
    @State private var problem: String?
    @FocusState private var isWriting: Bool

    var body: some View {
        @Bindable var model = app
        ZStack {
            ScreenBackground()
            VStack(spacing: 0) {
                HStack {
                    Button("Close") { dismiss() }.buttonStyle(.tap).font(Theme.openSans(16)).foregroundStyle(Theme.soft)
                    Spacer()
                    SmithText("New entry", .sectionTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { save() } label: {
                        if isSaving { ProgressView().controlSize(.small) } else { Text("Save").font(Theme.openSans(16, .medium)) }
                    }
                    .buttonStyle(.tap).foregroundStyle(canSave ? Theme.accent : Theme.faint).disabled(!canSave)
                }
                .padding(.horizontal, Theme.Space.extraLarge).padding(.vertical, Theme.Space.large)
                Hairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
                        if !app.chronicles.isUnlocked {
                            SurfaceCard { SmithText("Unlock Smith to save entries to Chronicles. What you write here is kept until then.", .detail, color: Theme.amber) }
                        }
                        LabeledField(label: "Topic") {
                            Menu {
                                ForEach(topics, id: \.id) { topic in
                                    Button(topic.name) { model.entryDraft.topicID = topic.id }
                                }
                            } label: {
                                HStack {
                                    SmithText(topicName ?? "Choose a topic", .body, color: topicName == nil ? Theme.dim : Theme.text)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)).foregroundStyle(Theme.dim)
                                }
                                .fieldSurface()
                            }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                        }
                        LabeledField(label: "Entry") {
                            TextEditor(text: $model.entryDraft.text)
                                .scrollContentBackground(.hidden)
                                .font(Theme.openSans(16)).foregroundStyle(Theme.text).lineSpacing(5)
                                .focused($isWriting)
                                .frame(minHeight: 260)
                                .padding(Theme.Space.small)
                                .fieldSurface()
                        }
                        LabeledField(label: "Tags") {
                            if !app.entryDraft.tags.isEmpty {
                                FlowLayout(spacing: Theme.Space.small) {
                                    ForEach(app.entryDraft.tags, id: \.self) { tag in
                                        Button { model.entryDraft.tags.removeAll { $0 == tag } } label: {
                                            HStack(spacing: 6) { Text(verbatim: tag); Image(systemName: "xmark").font(.system(size: 10)) }
                                                .font(Theme.openSans(13, .medium)).foregroundStyle(Theme.accent)
                                                .padding(.horizontal, 12).frame(height: 32)
                                                .background(Theme.accentWash, in: Capsule())
                                        }
                                        .buttonStyle(.tap).accessibilityLabel("Remove tag \(tag)")
                                    }
                                }
                            }
                            HStack {
                                TextField("", text: $newTag, prompt: Text("Add a tag").foregroundStyle(Theme.dim))
                                    .textFieldStyle(.plain).font(Theme.openSans(16)).focusEffectDisabled().onSubmit(addTag)
                                Button("Add", action: addTag).buttonStyle(.tap).foregroundStyle(Theme.accent).font(Theme.openSans(15, .medium))
                                    .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            .fieldSurface()
                        }
                        if let problem { SmithText(problem, .detail, color: Theme.rose) }
                    }
                    .padding(Theme.Space.extraLarge)
                    .frame(maxWidth: Theme.contentColumn).frame(maxWidth: .infinity)
                }
            }
        }
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 640)
        #endif
        .task {
            topics = await app.chronicles.entryTopics()
            if model.entryDraft.topicID == nil { model.entryDraft.topicID = topics.first?.id }
        }
    }

    private var topicName: String? { topics.first { $0.id == app.entryDraft.topicID }?.name }

    private var canSave: Bool {
        app.chronicles.isUnlocked && app.entryDraft.topicID != nil && !isSaving
            && !app.entryDraft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func addTag() {
        let tag = EntryTags.clean(newTag)
        newTag = ""
        app.entryDraft.tags = EntryTags.adding(tag, to: app.entryDraft.tags)
    }

    private func save() {
        guard let topicID = app.entryDraft.topicID else { return }
        isSaving = true; problem = nil
        Task {
            let saved = await app.chronicles.saveEntry(topic: topicID, text: app.entryDraft.text, tags: app.entryDraft.tags)
            isSaving = false
            if saved {
                app.entryDraft = EntryDraft(topicID: topicID)
                dismiss()
            } else {
                problem = app.chronicles.lastError ?? "That didn’t save. What you wrote is still here."
            }
        }
    }
}
