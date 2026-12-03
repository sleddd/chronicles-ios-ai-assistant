import SwiftUI
import SmithCore

/// The letter rules on a page of their own, opened from the Letters page.
struct LetterRulesPage: View {
    var onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("Letter rules").font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.soft)
                        .frame(width: 44, height: 44).overlay(Circle().stroke(.white.opacity(0.13)))
                }
                .buttonStyle(.tap).help("Back to letters").accessibilityLabel("Back to letters")
            }
            ScrollView {
                LetterRulesEditor()
                    .lineSpacing(Theme.readingSpacing)
                    .padding(.horizontal, 30).padding(.vertical, 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .smithCard()
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// Their rules for every letter, in their own words: added, reworded or removed here,
/// kept with the settings (and so on every device). Every draft is checked against them.
struct LetterRulesEditor: View {
    @Environment(AppModel.self) private var app
    @State private var newRule = ""
    static let maxRules = 30
    static let maxLength = 300
    /// Room between the lines of a rule that wraps, wherever the rules are shown.
    static let lineSpacing: CGFloat = 9

    var body: some View {
        let h = app.store.settings.henry
        let list = h.rules ?? HenryPersona.builtInRules
        VStack(alignment: .leading, spacing: 16) {
            Text("Every letter follows these, and each draft is read against them before you see it; one that breaks a rule is written again. Write them in your own words, like \u{201C}Never mention ships\u{201D} or \u{201C}Always end with how much you miss me.\u{201D}")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).lineSpacing(Self.lineSpacing).fixedSize(horizontal: false, vertical: true)
            if list.isEmpty {
                Text("No rules: letters follow only the tone and style above.").font(Theme.rounded(13)).foregroundStyle(Theme.faint)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { i, rule in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(i + 1).").font(Theme.rounded(13, .medium)).foregroundStyle(Theme.dim).frame(width: 22, alignment: .trailing)
                    // Saved when they finish with the rule, not for each letter typed
                    RuleText(rule: rule, number: i + 1) { v in reword(i, from: rule, to: v) }
                    Button { edit { r in if r.indices.contains(i), r[i] == rule { r.remove(at: i) } } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.tap).foregroundStyle(Theme.soft).help("Remove this rule").accessibilityLabel("Remove rule \(i + 1)")
                }
                .padding(.horizontal, 14).padding(.vertical, 14).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if list.count < Self.maxRules {
                HStack(spacing: 12) {
                    TextField("", text: $newRule, prompt: Text("Add a rule").foregroundStyle(Theme.faint), axis: .vertical)
                        .textFieldStyle(.plain).font(Theme.rounded(14)).lineSpacing(Self.lineSpacing).lineLimit(1...6).onSubmit(add)
                        .accessibilityLabel("Add a rule")
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Button("Add", action: add).buttonStyle(.tap).foregroundStyle(Theme.teal)
                        .disabled(newRule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func add() {
        let rule = newRule.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !rule.isEmpty else { return }
        edit { r in
            if r.count < Self.maxRules, !r.contains(where: { $0.caseInsensitiveCompare(rule) == .orderedSame }) { r.append(String(rule.prefix(Self.maxLength))) }
        }
        newRule = ""
    }

    /// A rule reworded in place; emptied, it is removed. Only if that rule is still the one
    /// at this place in the list (it may have moved while the field was open).
    private func reword(_ i: Int, from old: String, to new: String) {
        let rule = new.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        edit { r in
            guard r.indices.contains(i), r[i] == old else { return }
            if rule.isEmpty { r.remove(at: i) } else { r[i] = String(rule.prefix(Self.maxLength)) }
        }
    }

    /// The first change turns the built-in rules into their own list.
    private func edit(_ change: (inout [String]) -> Void) {
        app.store.updateSettings { s in
            var r = s.henry.rules ?? HenryPersona.builtInRules
            change(&r)
            s.henry.rules = r
        }
    }
}

/// One rule: shown as text, with room between its lines; a click turns it into a field to
/// reword it, and it is saved when they finish. (A typing field ignores line spacing on the
/// Mac, so the rule is only a field while it is being changed.)
private struct RuleText: View {
    let rule: String
    let number: Int
    let commit: (String) -> Void
    @State private var editing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                TextField("", text: $text, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...6)
                    .focused($focused)
                    .onSubmit(finish)
                    .onChange(of: focused) { _, on in if !on { finish() } }
                    .onDisappear(perform: finish)
                    .accessibilityLabel("Rule \(number)")
            } else {
                Text(rule)
                    .lineSpacing(LetterRulesEditor.lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        text = rule
                        editing = true
                        Task { @MainActor in focused = true }
                    }
                    .help("Click to reword this rule")
                    .accessibilityLabel("Rule \(number): \(rule)")
                    .accessibilityAddTraits(.isButton).accessibilityHint("Edits this rule")
            }
        }
        .font(Theme.rounded(14))
    }

    private func finish() {
        guard editing else { return }
        editing = false
        if text != rule { commit(text) }
    }
}
