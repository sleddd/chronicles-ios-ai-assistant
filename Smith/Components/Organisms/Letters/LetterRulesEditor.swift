import SwiftUI
import SmithCore


/// Their rules for every letter, in their own words: added, reworded or removed here,
/// kept with the settings (and so on every device). Every draft is checked against them.
struct LetterRulesEditor: View {
    @Environment(AppModel.self) private var app
    /// Whose rules (the first writer's unless another is given).
    var writerID: UUID = LetterWriter.firstID
    @State private var newRule = ""
    static let maxRules = 30
    static let maxLength = 300
    /// Room between the lines of a rule that wraps, wherever the rules are shown.
    static let lineSpacing: CGFloat = 9

    var body: some View {
        let henry = app.store.settings.writer(writerID).persona
        let rules = henry.rules ?? henry.kind.builtInRules
        VStack(alignment: .leading, spacing: 16) {
            Text("Every letter follows these, and each draft is read against them before you see it; one that breaks a rule is written again. Write them in your own words, like \u{201C}Never mention ships\u{201D} or \u{201C}Always end with how much you miss me.\u{201D}")
                .font(Theme.rounded(13)).foregroundStyle(Theme.dim).lineSpacing(Self.lineSpacing).fixedSize(horizontal: false, vertical: true)
            if rules.isEmpty {
                Text("No rules: letters follow only the tone and style above.").font(Theme.rounded(13)).foregroundStyle(Theme.faint)
            }
            ForEach(Array(rules.enumerated()), id: \.offset) { ruleIndex, rule in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(ruleIndex + 1).").font(Theme.rounded(13, .medium)).foregroundStyle(Theme.dim).frame(width: 22, alignment: .trailing)
                    // Saved when they finish with the rule, not for each letter typed
                    RuleText(rule: rule, number: ruleIndex + 1) { reworded in reword(ruleIndex, from: rule, to: reworded) }
                    Button { edit { savedRules in if savedRules.indices.contains(ruleIndex), savedRules[ruleIndex] == rule { savedRules.remove(at: ruleIndex) } } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.tap).foregroundStyle(Theme.soft).help("Remove this rule").accessibilityLabel("Remove rule \(ruleIndex + 1)")
                }
                .padding(.horizontal, 14).padding(.vertical, 14).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if rules.count < Self.maxRules {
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
        edit { rules in
            if rules.count < Self.maxRules, !rules.contains(where: { $0.caseInsensitiveCompare(rule) == .orderedSame }) { rules.append(String(rule.prefix(Self.maxLength))) }
        }
        newRule = ""
    }

    /// A rule reworded in place; emptied, it is removed. Only if that rule is still the one
    /// at this place in the list (it may have moved while the field was open).
    private func reword(_ ruleIndex: Int, from original: String, to newText: String) {
        let rule = newText.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        edit { rules in
            guard rules.indices.contains(ruleIndex), rules[ruleIndex] == original else { return }
            if rule.isEmpty { rules.remove(at: ruleIndex) } else { rules[ruleIndex] = String(rule.prefix(Self.maxLength)) }
        }
    }

    /// The first change turns the built-in rules into their own list.
    private func edit(_ change: (inout [String]) -> Void) {
        app.store.updateSettings { settings in
            var writers = settings.writers
            guard let index = writers.firstIndex(where: { $0.id == writerID }) else { return }
            var rules = writers[index].persona.rules ?? writers[index].persona.kind.builtInRules
            change(&rules)
            writers[index].persona.rules = rules
            settings.writers = writers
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
                    .onChange(of: focused) { _, isFocused in if !isFocused { finish() } }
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
