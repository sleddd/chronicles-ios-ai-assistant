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
/// topic and the fields its topic has, saved to Chronicles. Given an entry, the same card edits it
/// (opened from the Journal), with Delete beside Close.
struct EntryEditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The entry being edited; nil for a new one.
    var editing: LiveEntry? = nil
    /// The edited entry's form (a new entry's is the app's draft, kept until it's saved).
    @State private var editDraft = EntryDraft()
    @State private var confirmDelete = false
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
                                   context: KindForms.Context(recipes: app.store.snapshot?.recipes ?? [], trainingCategories: app.store.snapshot?.trainingCategories ?? [],
                                                              shoppingLists: (app.store.snapshot?.shoppingLists ?? []).map { list in KindOption(list.entryID, list.title) }),
                                   draft: editing == nil ? $model.entryDraft : $editDraft,
                                   canSave: canSave, isSaving: isSaving, problem: problem, onSave: save) {
                        if editing != nil {
                            Button { confirmDelete = true } label: {
                                Image(systemName: "trash").font(.system(size: 15, weight: .light)).foregroundStyle(EntryStyle.textSecondary)
                                    .frame(width: 32, height: 32).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("Delete this entry").disabled(isSaving)
                        }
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
        .task(id: topic?.id) {
            // Wellness is one check-in a day: a new one opens with what today's already has, and saves into it
            guard editing == nil, EntryKind.of(topicName: topic?.name) == .wellness, model.entryDraft.kindFields.isEmpty,
                  // (The card alone: Apple Health's figures never go onto it)
                  let today = WellnessDay.oneADay((app.store.snapshot?.wellness ?? []).filter { day in !day.fromAppleHealth })
                    .first(where: { day in day.date == Day.key() }) else { return }
            model.entryDraft.kindFields = today.formFields
        }
        .task(id: topic?.finance) {
            // A bill or spending is filed under one of Budget & bills' categories
            if topic?.finance != nil, categories.isEmpty { categories = await app.chronicles.budgetCategories() }
        }
        .task {
            let icons = app.store.snapshot?.topicIcons ?? [:]
            topics = await app.chronicles.entryTopics().map { EntryTopic(id: $0.id, name: $0.name, icon: icons[String($0.id)]) }
            if let editing {
                // The entry as it is, in the form
                let topicID = ExportParser.topicNumber(editing.metadata)
                let form = JournalLibrary.formValues(editing, topicName: topics.first { $0.id == topicID }?.name ?? "")
                editDraft = EntryDraft(text: form.text, tags: form.tags, topicID: topicID ?? topics.first(where: TopicPicker.isJournal)?.id,
                                       fieldValues: form.fieldValues, kindFields: form.kindFields)
                return
            }
            // Budget & bills' forms, kept from AI or not (new ones only: they aren't entries)
            if app.chronicles.financeShared { topics += QuickFinance.allCases.map(EntryTopic.of) }
            // Nothing picked yet: Journal, as in Chronicles
            if model.entryDraft.topicID == nil || !topics.contains(where: { $0.id == model.entryDraft.topicID }) {
                model.entryDraft.topicID = (topics.first(where: TopicPicker.isJournal) ?? topics.first)?.id
            }
        }
        .alert("Delete this entry?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { deleteEntry() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It goes from Chronicles. A copy is kept in Chronicles’ list of the AI app’s changes, to put back.") }
    }

    /// The form showing: the edited entry's, or the new entry's draft.
    private var draft: EntryDraft { editing == nil ? app.entryDraft : editDraft }

    private var topic: EntryTopic? { topics.first { $0.id == draft.topicID } }

    /// The chosen topic's own fields.
    private var fields: [TopicField] {
        guard let topicID = draft.topicID else { return [] }
        return app.store.snapshot?.topicFields?[String(topicID)] ?? []
    }

    private var input: EntryInput? {
        guard let topic else { return nil }
        let draft = self.draft
        return EntryInput(topicID: topic.id, topicName: topic.name, text: draft.text, tags: draft.tags, fieldValues: draft.fieldValues, kindFields: draft.kindFields)
    }

    /// A bill or spending as it would be saved, or why not yet.
    private var financeRecord: Result<JSONValue, QuickFinance.Problem>? {
        topic?.finance.map { $0.record(draft.kindFields, today: Day.key()) }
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
        if editing == nil, canSave, let input, EntryKind.of(topicName: input.topicName) == .wellness {
            isSaving = true; problem = nil
            Task {
                let saved = await app.chronicles.saveWellnessCheckIn(input.kindFields)
                isSaving = false
                if saved { app.entryDraft = EntryDraft(topicID: input.topicID); dismiss() } else { problem = app.chronicles.lastError ?? "Save failed. Your check-in is still here." }
            }
            return
        }
        if let editing, canSave, let input {
            isSaving = true; problem = nil
            Task {
                let saved = await app.chronicles.saveEdit(entryID: editing.id, input: input, fields: fields)
                isSaving = false
                if saved { dismiss() } else { problem = app.chronicles.lastError ?? "Save failed. Your changes are still here." }
            }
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

    private func deleteEntry() {
        guard let editing else { return }
        isSaving = true; problem = nil
        Task {
            let deleted = await app.chronicles.deleteEntry(editing.id)
            isSaving = false
            if deleted { dismiss() } else { problem = app.chronicles.lastError ?? "That didn’t delete." }
        }
    }
}
