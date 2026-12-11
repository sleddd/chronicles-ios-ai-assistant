import SwiftUI
import SmithCore

/// One line of text in an outlined box ("Add author…").
struct EntryTextField: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: entryPrompt(placeholder))
            .textFieldStyle(.plain).focusEffectDisabled().focused($isFocused)
            .accessibilityLabel(label)
            .entryBox(isFocused: isFocused)
    }
}

/// Several lines of writing in an outlined box (notes, a review, a quote): at least 112 tall,
/// growing as it fills. A quote is a little larger.
struct EntryTextArea: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var isQuote = false
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: entryPrompt(placeholder), axis: .vertical)
            .textFieldStyle(.plain).focusEffectDisabled().focused($isFocused)
            .lineLimit(3...)
            .lineSpacing(isQuote ? 9 : 8)
            .font(Theme.openSans(isQuote ? 18 : 16))
            .accessibilityLabel(label)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .entryBox(isFocused: isFocused, minHeight: 112, verticalPadding: 14)
    }
}

/// A number: digits only, "0" until something is typed. What is kept is a number when it reads as one.
struct EntryNumberField: View {
    let label: String
    @Binding var value: JSONValue?
    var placeholder = "0"
    @State private var typed = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $typed, prompt: entryPrompt(placeholder))
            .textFieldStyle(.plain).focusEffectDisabled().focused($isFocused)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
            .accessibilityLabel(label)
            .entryBox(isFocused: isFocused)
            .onAppear { typed = value.map(TopicFieldText.display) ?? "" }
            .onChange(of: typed) { _, newText in
                let kept = TopicFields.numberValue(newText)
                if case .string(let rawText) = kept, rawText != newText { typed = rawText }
                value = kept
            }
    }
}

/// An amount of money: "$" inside the box before it, "0.00" until typed. Kept as typed.
struct EntryMoneyField: View {
    let label: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: "$").foregroundStyle(EntryStyle.textMuted)
            TextField("", text: $text, prompt: entryPrompt("0.00"))
                .textFieldStyle(.plain).focusEffectDisabled().focused($isFocused)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .accessibilityLabel(label)
        }
        .entryBox(isFocused: isFocused)
        .frame(maxWidth: 200, alignment: .leading)
    }
}

/// A web address: "https://" shown inside the box before what is typed.
struct EntryURLField: View {
    let label: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 2) {
            Text(verbatim: "https://").foregroundStyle(EntryStyle.textMuted)
            TextField("", text: Binding(get: { text.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression) },
                                        set: { text = $0 }),
                      prompt: entryPrompt("goodreads.com/book/show/…"))
                .textFieldStyle(.plain).focusEffectDisabled().focused($isFocused)
                #if os(iOS)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                #endif
                .accessibilityLabel(label)
        }
        .entryBox(isFocused: isFocused)
    }
}

/// A day, kept as Chronicles keeps it ("2026-12-10"). Empty until one is picked; it can be cleared.
struct EntryDateField: View {
    let label: String
    @Binding var day: String

    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var body: some View {
        HStack(spacing: 10) {
            if let date = Self.dayFormat.date(from: day) {
                DatePicker(label, selection: Binding(get: { date }, set: { day = Self.dayFormat.string(from: $0) }), displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.compact).tint(EntryStyle.accent)
                Spacer(minLength: 0)
                Button { day = "" } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).foregroundStyle(EntryStyle.textMuted) }
                    .buttonStyle(.plain).accessibilityLabel("Clear \(label)")
            } else {
                Button { day = Self.dayFormat.string(from: Date()) } label: {
                    HStack {
                        Text(verbatim: "Add a date").foregroundStyle(EntryStyle.textHint)
                        Spacer(minLength: 0)
                        Image(systemName: "calendar").foregroundStyle(EntryStyle.textMuted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Add \(label)")
            }
        }
        .entryBox(isFocused: false)
        .frame(maxWidth: 260, alignment: .leading)
    }
}

/// A value as a field shows it.
enum TopicFieldText {
    static func display(_ value: JSONValue) -> String {
        switch value {
        case .string(let text): text
        case .number(let number): number.rounded() == number && abs(number) < 1e15 ? String(Int64(number)) : String(number)
        default: ""
        }
    }
}
