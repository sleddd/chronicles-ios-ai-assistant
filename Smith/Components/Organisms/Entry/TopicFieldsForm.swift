import SwiftUI
import SmithCore

/// A topic's own fields (the ones the person added in Chronicles), each in its row, drawn as
/// Chronicles draws them: a switch for yes/no, a number box, a date, a web address, a box of
/// several lines for notes and quotes, and a one-line box for the rest. The topic's title field
/// isn't asked for: the first line of the writing is its name.
struct TopicFieldsForm: View {
    let fields: [TopicField]
    @Binding var values: [String: JSONValue]

    var body: some View {
        let titleID = TopicFields.titleField(of: fields)?.id
        ForEach(fields.filter { $0.id != titleID }) { field in
            EntryFieldRow(label: field.displayLabel, labelTop: field.type == .boolean ? 3 : 9) { control(for: field) }
        }
    }

    @ViewBuilder private func control(for field: TopicField) -> some View {
        let label = field.displayLabel
        switch field.type {
        case .boolean:
            EntrySwitch(label: label, isOn: Binding(get: { values[field.id]?.bool ?? false }, set: { values[field.id] = .bool($0) }))
        case .number:
            EntryNumberField(label: label, value: Binding(get: { values[field.id] }, set: { values[field.id] = $0 }))
        case .date:
            EntryDateField(label: label, day: text(field))
        case .url:
            EntryURLField(label: label, text: text(field))
        case .text where field.isLongText:
            EntryTextArea(label: label, text: text(field), placeholder: "Add \(field.label.lowercased())…", isQuote: field.isQuote)
        case .text:
            EntryTextField(label: label, text: text(field), placeholder: "Add \(field.label.lowercased())…")
        }
    }

    private func text(_ field: TopicField) -> Binding<String> {
        Binding(get: { values[field.id]?.string ?? "" }, set: { values[field.id] = .string($0) })
    }
}
