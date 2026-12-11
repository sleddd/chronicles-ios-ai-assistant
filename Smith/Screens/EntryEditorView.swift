import SwiftUI
import SmithCore

/// What is typed in the quick entry and not saved yet: it stays until it is saved.
struct EntryDraft: Equatable {
    var text = ""
    var tags: [String] = []
    var topicID: Int?
    /// The topic's own fields' values, by field id.
    var fieldValues: [String: JSONValue] = [:]
    /// A built-in kind's fields (priority, start date, severity…), by Chronicles' names.
    var kindFields: [String: JSONValue] = [:]
}

/// The quick entry, opened by the + on every screen: Chronicles' quick entry card, for any
/// topic and the fields its topic has, saved to Chronicles.
struct EntryEditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var topics: [EntryTopic] = []
    @State private var categories: [QuickFinance.Category] = []
    @State private var isSaving = false
    @State private var problem: String?

    var body: some View {
        @Bindable var model = app
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.large) {
                    if !app.chronicles.isUnlocked {
                        Text(verbatim: "Unlock Smith to save entries to Chronicles. What you write here is kept until then.")
                            .font(Theme.openSans(14)).foregroundStyle(Theme.amber)
                    }
                    QuickEntryCard(topics: topics, fields: fields, categories: categories,
                                   context: KindForms.Context(recipes: app.store.snapshot?.recipes ?? [], trainingCategories: app.store.snapshot?.trainingCategories ?? []),
                                   draft: $model.entryDraft,
                                   canSave: canSave, isSaving: isSaving, problem: problem, onSave: save) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .regular)).foregroundStyle(EntryStyle.textSecondary)
                                .frame(width: 32, height: 32).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Close")
                        .keyboardShortcut(.cancelAction)
                    }
                }
                .padding(Theme.Space.extraLarge)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(EntryStyle.textPrimary)
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 860, minHeight: 520, idealHeight: 680)
        #endif
        .task(id: topic?.finance) {
            // A bill or spending is filed under one of Budget & bills' categories
            if topic?.finance != nil, categories.isEmpty { categories = await app.chronicles.budgetCategories() }
        }
        .task {
            let icons = app.store.snapshot?.topicIcons ?? [:]
            topics = await app.chronicles.entryTopics().map { EntryTopic(id: $0.id, name: $0.name, icon: icons[String($0.id)]) }
            // Budget & bills' forms, unless it is kept from AI
            if app.chronicles.financeShared { topics += QuickFinance.allCases.map(EntryTopic.of) }
            // Nothing picked yet: Journal, as in Chronicles
            if model.entryDraft.topicID == nil || !topics.contains(where: { $0.id == model.entryDraft.topicID }) {
                model.entryDraft.topicID = (topics.first(where: TopicPicker.isJournal) ?? topics.first)?.id
            }
        }
    }

    private var topic: EntryTopic? { topics.first { $0.id == app.entryDraft.topicID } }

    /// The chosen topic's own fields.
    private var fields: [TopicField] {
        guard let topicID = app.entryDraft.topicID else { return [] }
        return app.store.snapshot?.topicFields?[String(topicID)] ?? []
    }

    private var input: EntryInput? {
        guard let topic else { return nil }
        let draft = app.entryDraft
        return EntryInput(topicID: topic.id, topicName: topic.name, text: draft.text, tags: draft.tags, fieldValues: draft.fieldValues, kindFields: draft.kindFields)
    }

    /// A bill or spending as it would be saved, or why not yet.
    private var financeRecord: Result<JSONValue, QuickFinance.Problem>? {
        topic?.finance.map { $0.record(app.entryDraft.kindFields, today: Day.key()) }
    }

    private var canSave: Bool {
        guard app.chronicles.isUnlocked, !isSaving else { return false }
        if let financeRecord { return (try? financeRecord.get()) != nil }
        guard let input else { return false }
        if let kind = EntryKind.of(topicName: input.topicName), !QuickEntryKinds.isReady(kind) { return false }
        return EntryComposer.canSave(input, fields: fields)
    }

    private func save() {
        if let finance = topic?.finance, case .success(let record)? = financeRecord, canSave {
            saveFinance(finance, record: record)
            return
        }
        guard canSave, let input, let composed = EntryComposer.compose(input, fields: fields) else { return }
        isSaving = true; problem = nil
        Task {
            let saved = await app.chronicles.saveEntry(composed)
            isSaving = false
            if saved {
                app.entryDraft = EntryDraft(topicID: input.topicID)
                dismiss()
            } else {
                problem = app.chronicles.lastError ?? "Save failed. What you wrote is still here."
            }
        }
    }

    private func saveFinance(_ finance: QuickFinance, record: JSONValue) {
        isSaving = true; problem = nil
        let topicID = app.entryDraft.topicID
        Task {
            let saved = await app.chronicles.saveFinance(finance, record: record)
            isSaving = false
            if saved {
                app.entryDraft = EntryDraft(topicID: topicID)
                dismiss()
            } else {
                problem = app.chronicles.lastError ?? "Save failed. What you filled in is still here."
            }
        }
    }
}
