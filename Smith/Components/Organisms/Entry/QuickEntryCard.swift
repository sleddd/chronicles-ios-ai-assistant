import SwiftUI
import SmithCore

/// The quick entry, as Chronicles' (EntryForm's quick card): the topic picker on the first line,
/// then what that topic asks for, then a foot with the tags (a text topic) and the round save.
/// A text topic is just the writing; any other topic has its writing in an outlined box in a
/// "Title" or "Text" row, then its fields in rows.
struct QuickEntryCard<Trailing: View>: View {
    let topics: [EntryTopic]
    let fields: [TopicField]
    /// Budget & bills' categories, for a bill or spending.
    var categories: [QuickFinance.Category] = []
    /// What some forms offer from the rest of the data (recipes, training categories).
    var context = KindForms.Context()
    @Binding var draft: EntryDraft
    let canSave: Bool
    let isSaving: Bool
    let problem: String?
    let onSave: () -> Void
    /// What sits at the right of the first line (the close button in the sheet).
    @ViewBuilder var trailing: Trailing
    @State private var cardWidth: CGFloat = 0
    @FocusState private var isWriting: Bool

    /// Chronicles' question in the writing area.
    static var question: String { "What would you like to write down?" }

    private var topic: EntryTopic? { topics.first { $0.id == draft.topicID } }
    private var finance: QuickFinance? { topic?.finance }
    private var kind: EntryKind? { finance == nil ? EntryKind.of(topicName: topic?.name) : nil }
    /// A topic of words alone: no kind, no fields of its own.
    private var isTextOnly: Bool { finance == nil && kind == nil && fields.isEmpty }
    private var sideBySide: Bool { cardWidth >= EntryStyle.rowsSideBySideFrom }
    private var side: CGFloat { sideBySide ? EntryStyle.cardSide : EntryStyle.narrowSide }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            if let finance {
                // Bill or Spending: Budget & bills' own form, no writing
                KindFieldsForm(rows: finance.rows(categories: categories), defaults: finance.defaults(today: Day.key()),
                               values: $draft.kindFields, firstShowsLine: false)
            } else if let kind, !QuickEntryKinds.isReady(kind) {
                comingNote(kind)
            } else {
                if isTextOnly {
                    plainWriting
                } else if !(kind?.hidesText ?? false) {
                    EntryFieldRow(label: kind?.nameField != nil || kind == .shoppingList || TopicFields.titleField(of: fields) != nil ? "Title" : "Text",
                                  labelTop: 22, showsLine: false) { boxedWriting }
                }
                // The kind's own form (a task's priority, an event's when and where…)
                if let kind, let rows = KindForms.rows(for: kind, context: context) {
                    KindFieldsForm(rows: rows, defaults: KindForms.defaults(for: kind), values: $draft.kindFields, firstShowsLine: !kind.hidesText,
                                   recipes: context.recipes, entryTitle: EntryComposer.name(from: draft.text))
                }
                TopicFieldsForm(fields: fields, values: $draft.fieldValues)
            }
            if kind == nil, !fields.isEmpty {
                EntryFieldRow(label: "Tags", labelTop: 8) { EntryTagsField(tags: $draft.tags) }
            }
            foot
        }
        .environment(\.entryRowsSideBySide, sideBySide)
        .padding(.leading, EntryStyle.quickExtraLeft)
        .frame(maxWidth: EntryStyle.labelColumn + EntryStyle.columnGap + EntryStyle.fieldMax + 2 * EntryStyle.cardSide + EntryStyle.quickExtraLeft)
        // No card of its own: the rows sit straight on the page, as Chronicles' journal draws them
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width in
            if abs(width - cardWidth) >= 1 { cardWidth = width }
        }
    }

    // MARK: parts

    private var head: some View {
        HStack(spacing: 12) {
            TopicPicker(topics: topics, selectedID: draft.topicID) { chosen in
                if chosen != draft.topicID { draft.topicID = chosen; draft.fieldValues = [:]; draft.kindFields = [:] }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.leading, side).padding(.trailing, sideBySide ? 26 : 16)
        .padding(.top, sideBySide ? 22 : 18).padding(.bottom, 16)
        // A line under the topic's row, between the card's side margins
        .overlay(alignment: .bottom) {
            Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1).padding(.horizontal, side)
        }
        .padding(.bottom, 8)
    }

    /// A text topic: the writing alone, no box, the question in italics until something is written.
    private var plainWriting: some View {
        writingEditor(minHeight: 64)
            .padding(.top, 16).padding(.horizontal, side).padding(.bottom, 6)
    }

    /// Any other topic: the writing in Chronicles' title box.
    private var boxedWriting: some View {
        writingEditor(minHeight: 80)
            .padding(.top, 22).padding(.leading, 22).padding(.trailing, 16).padding(.bottom, 36)
            .overlay(RoundedRectangle(cornerRadius: EntryStyle.cardRadius, style: .continuous).strokeBorder(EntryStyle.borderCard, lineWidth: 1))
    }

    private func writingEditor(minHeight: CGFloat) -> some View {
        let placeholder = kind == .task ? (kind?.namePlaceholder ?? Self.question)
            : kind == .shoppingList ? "Name this list, or leave it for today’s date" : Self.question
        return ZStack(alignment: .topLeading) {
            if draft.text.isEmpty {
                Text(verbatim: placeholder)
                    .font(EntryStyle.body).foregroundStyle(EntryStyle.textHint.opacity(0.8))
                    .slanted()
                    .padding(.leading, Self.editorInset.leading).padding(.top, Self.editorInset.top)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            TextEditor(text: $draft.text)
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .font(EntryStyle.body).foregroundStyle(EntryStyle.textPrimary).lineSpacing(16 * 0.6 - 4)
                .focused($isWriting)
                .frame(minHeight: minHeight)
                .accessibilityLabel(placeholder)
        }
    }

    /// Where the text editor starts its first line, so the question sits exactly there.
    private static var editorInset: (leading: CGFloat, top: CGFloat) {
        #if os(iOS)
        (5, 8)
        #else
        (5, 0)
        #endif
    }

    private func comingNote(_ kind: EntryKind) -> some View {
        Text(verbatim: "The \(topic?.name ?? "topic") form is coming to the quick entry. For now, add to it in Chronicles\(QuickEntryKinds.widgetHint(kind)).")
            .font(Theme.openSans(15)).foregroundStyle(EntryStyle.textMuted).lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, side).padding(.vertical, 20)
    }

    /// The foot: a text topic's tags at the left, the save at the right. No line above it.
    private var foot: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                if isTextOnly { EntryTagsField(tags: $draft.tags) } else { Spacer(minLength: 0) }
                Spacer(minLength: 0)
                EntrySaveButton(canSave: canSave, isSaving: isSaving, action: onSave)
            }
            if let problem {
                Text(verbatim: problem).font(Theme.openSans(13)).foregroundStyle(EntryStyle.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 14).padding(.bottom, 24).padding(.leading, side).padding(.trailing, sideBySide ? 24 : 16)
    }
}

/// Which built-in kinds the quick entry has a form for yet (they come round by round).
enum QuickEntryKinds {
    /// A kind with its form here, or one led by a name (written as its name and text until its
    /// form comes); a kind made of fields alone waits for its form.
    static func isReady(_ kind: EntryKind) -> Bool {
        KindForms.rows(for: kind) != nil || (kind.nameField != nil && !kind.hidesText)
    }

    /// Where else to add to a kind that has a widget on Home.
    static func widgetHint(_ kind: EntryKind) -> String {
        switch kind {
        case .wellness, .priorities, .wins, .shoppingList, .menuPlan, .exercise: ", or with its widget on Home"
        default: ""
        }
    }
}
