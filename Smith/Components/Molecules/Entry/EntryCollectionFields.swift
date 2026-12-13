import SwiftUI
import SmithCore

/// The quick entry's list controls for Priorities, Wins, a Shopping list, a Recipe and a
/// Wellness check-in, as Chronicles' forms have them: every line edited in place with a × to
/// remove it, and a box under the list that adds one on Return.

/// A small note beside a list ("2 of 5 left", "3 wins", "None yet").
private struct EntryListCount: View {
    let words: String
    var body: some View {
        Text(verbatim: words).font(Theme.openSans(14)).foregroundStyle(EntryStyle.textMuted)
    }
}

/// One text key of the item at `index` in a list of objects, to edit in place.
private func itemText(_ items: Binding<[JSONValue]>, _ index: Int, _ key: String) -> Binding<String> {
    Binding(get: { items.wrappedValue.indices.contains(index) ? items.wrappedValue[index][key]?.string ?? "" : "" },
            set: { newText in
                guard items.wrappedValue.indices.contains(index), case .object(var fields) = items.wrappedValue[index] else { return }
                fields[key] = .string(newText); items.wrappedValue[index] = .object(fields)
            })
}

/// Priorities (with round ticks) or wins (without): {id, text, done} or {id, text}.
struct EntryChecklist: View {
    @Binding var items: [JSONValue]
    /// One item, lower case: "priority", "win".
    let noun: String
    let ticks: Bool
    @State private var adding = ""

    private var capitalizedNoun: String { noun.prefix(1).uppercased() + noun.dropFirst() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !items.isEmpty {
                let left = items.filter { item in item["done"]?.bool != true }.count
                EntryListCount(words: ticks ? "\(left) of \(items.count) left" : "\(items.count) \(noun)\(items.count == 1 ? "" : "s")")
            }
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 10) {
                    if ticks {
                        let isDone = item["done"]?.bool == true
                        Button { setDone(index, !isDone) } label: {
                            TickCircle(isDone: isDone, size: 20).frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isDone ? "Mark \(noun) \(index + 1) not done" : "Mark \(noun) \(index + 1) done")
                    }
                    EntryTextField(label: "\(capitalizedNoun) \(index + 1)", text: itemText($items, index, "text"), placeholder: "\(capitalizedNoun) \(index + 1)")
                    EntryRemoveButton(label: "Remove \(noun) \(index + 1)") { if items.indices.contains(index) { items.remove(at: index) } }
                }
            }
            EntryTextField(label: "Add a \(noun)", text: $adding, placeholder: "+ Add a \(noun)")
                .onSubmit(add)
        }
    }

    private func setDone(_ index: Int, _ done: Bool) {
        guard items.indices.contains(index), case .object(var fields) = items[index] else { return }
        fields["done"] = .bool(done); items[index] = .object(fields)
    }

    private func add() {
        let words = adding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        var item: [String: JSONValue] = ["id": .string(newItemID()), "text": .string(words)]
        if ticks { item["done"] = false }
        items.append(.object(item))
        adding = ""
    }
}

/// A shopping list's items: a tick, the name, its aisle and ×, shown by aisle; "Add an item" under them.
struct ShoppingItemsField: View {
    @Binding var items: [JSONValue]
    @State private var adding = ""

    /// The items in aisle order (as Chronicles sorts a list), each with its place in `items`.
    private var ordered: [(index: Int, item: JSONValue)] {
        let aisles = KindForms.shoppingCategories.map(\.value)
        func aisle(_ item: JSONValue) -> Int { aisles.firstIndex(of: item["category"]?.string ?? "other") ?? aisles.count }
        return items.enumerated().map { (index: $0.offset, item: $0.element) }
            .sorted { first, second in (aisle(first.item), first.index) < (aisle(second.item), second.index) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if items.isEmpty {
                EntryListCount(words: "No items yet. Add your first item below.")
            } else {
                EntryListCount(words: "\(items.filter { item in item["checked"]?.bool != true }.count) of \(items.count) left to get")
            }
            ForEach(ordered, id: \.index) { entry in
                let isChecked = entry.item["checked"]?.bool == true
                let name = entry.item["name"]?.string ?? ""
                HStack(spacing: 10) {
                    Button { set(entry.index, "checked", .bool(!isChecked)) } label: {
                        TickCircle(isDone: isChecked, size: 20).frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isChecked ? "Mark \(name.isEmpty ? "item" : name) as still needed" : "Tick off \(name.isEmpty ? "item" : name)")
                    EntryTextField(label: "Item name", text: itemText($items, entry.index, "name"), placeholder: "Item")
                    categoryMenu(entry.index, entry.item["category"]?.string ?? "other")
                    EntryRemoveButton(label: "Remove \(name.isEmpty ? "item" : name)") { if items.indices.contains(entry.index) { items.remove(at: entry.index) } }
                }
            }
            EntryTextField(label: "Add an item", text: $adding, placeholder: "+ Add an item")
                .onSubmit(add)
        }
    }

    private func categoryMenu(_ index: Int, _ category: String) -> some View {
        Menu {
            ForEach(KindForms.shoppingCategories, id: \.value) { option in
                Button(option.label) { set(index, "category", .string(option.value)) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: KindForms.shoppingCategories.first { option in option.value == category }?.label ?? "Other")
                    .font(Theme.openSans(14)).foregroundStyle(EntryStyle.textSoft).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(EntryStyle.textMuted)
            }
            .padding(.horizontal, 12).frame(height: 28)
            .overlay(Capsule().strokeBorder(EntryStyle.borderCard, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Category")
    }

    private func set(_ index: Int, _ key: String, _ value: JSONValue) {
        guard items.indices.contains(index), case .object(var fields) = items[index] else { return }
        fields[key] = value; items[index] = .object(fields)
    }

    private func add() {
        let name = adding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        items.append(["id": .string(newItemID()), "name": .string(name), "category": "other", "checked": false])
        adding = ""
    }
}

/// A recipe's ingredients: the amount, the ingredient and ×; "2 cups rice" added is split in two.
struct IngredientsField: View {
    @Binding var items: [JSONValue]
    @State private var adding = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EntryListCount(words: items.isEmpty ? "None yet" : "\(items.count) ingredient\(items.count == 1 ? "" : "s")")
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 10) {
                    EntryTextField(label: "Amount", text: itemText($items, index, "amount"), placeholder: "Amount")
                        .frame(maxWidth: 130)
                    EntryTextField(label: "Ingredient", text: itemText($items, index, "name"), placeholder: "Ingredient")
                    EntryRemoveButton(label: "Remove \(item["name"]?.string ?? "ingredient")") { if items.indices.contains(index) { items.remove(at: index) } }
                }
            }
            EntryTextField(label: "Add an ingredient", text: $adding, placeholder: "+ Add an ingredient, e.g. 2 cups rice")
                .onSubmit(add)
        }
    }

    private func add() {
        guard !adding.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let split = KindForms.splitIngredient(adding)
        items.append(["id": .string(newItemID()), "amount": .string(split.amount), "name": .string(split.name)])
        adding = ""
    }
}

/// A recipe's method: its steps, numbered, each edited in place; the box under them adds the next.
struct StepsField: View {
    @Binding var steps: [JSONValue]
    @State private var adding = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 10) {
                    number(index + 1)
                    VStack(alignment: .leading, spacing: 8) {
                        // A step's title shows only when it has one (as Chronicles shows it)
                        if !(step["title"]?.string ?? "").isEmpty {
                            EntryTextField(label: "Step \(index + 1) title", text: itemText($steps, index, "title"), placeholder: "Step title")
                        }
                        StepTextField(label: "Step \(index + 1)", text: itemText($steps, index, "text"), placeholder: "What to do…")
                    }
                    EntryRemoveButton(label: "Remove step \(index + 1)") { if steps.indices.contains(index) { steps.remove(at: index) } }
                        .padding(.top, 10)
                }
            }
            HStack(alignment: .center, spacing: 10) {
                number(steps.count + 1)
                EntryTextField(label: "Add a step", text: $adding, placeholder: "Describe the next step")
                    .onSubmit(add)
            }
        }
    }

    private func number(_ value: Int) -> some View {
        Text(verbatim: "\(value)").font(Theme.openSans(15, weightValue: 600)).foregroundStyle(EntryStyle.textMuted)
            .frame(width: 22, height: EntryStyle.boxHeight, alignment: .center).accessibilityHidden(true)
    }

    private func add() {
        let words = adding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        steps.append(["id": .string(newItemID()), "title": "", "text": .string(words)])
        adding = ""
    }
}

/// One step's words: a box that grows with them.
private struct StepTextField: View {
    let label: String
    @Binding var text: String
    let placeholder: String
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: entryPrompt(placeholder), axis: .vertical)
            .textFieldStyle(.plain).focusEffectDisabled().focused($isFocused)
            .lineLimit(1...).lineSpacing(6)
            .accessibilityLabel(label)
            .entryBox(isFocused: isFocused, verticalPadding: 12)
    }
}

/// Links to other entries (a list's recipes, a recipe's lists): each a chip with its name and ×,
/// then a menu of the rest to link. Kept as the entries' ids (numbers, as Chronicles keeps them).
struct EntryLinkChips: View {
    @Binding var ids: [Int]
    /// What can be linked: the entry's id (as text) and its name.
    let options: [KindOption]
    let addLabel: String
    let emptyText: String

    private var unlinked: [KindOption] { options.filter { option in Int(option.value).map { id in !ids.contains(id) } ?? false } }

    var body: some View {
        FlowLayout(spacing: 10) {
            ForEach(ids, id: \.self) { id in
                HStack(spacing: 8) {
                    Text(verbatim: options.first { option in option.value == String(id) }?.label ?? "#\(id)")
                        .font(Theme.openSans(15)).foregroundStyle(EntryStyle.accent).lineLimit(1)
                    Button { ids.removeAll { linked in linked == id } } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(EntryStyle.accent.opacity(0.7))
                            .frame(width: 20, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Unlink")
                }
                .padding(.leading, 14).padding(.trailing, 8).frame(height: 34)
                .background(Capsule().fill(EntryStyle.accent.opacity(0.11)))
            }
            if !unlinked.isEmpty {
                Menu {
                    ForEach(unlinked, id: \.value) { option in
                        Button(option.label) { if let id = Int(option.value), !ids.contains(id) { ids.append(id) } }
                    }
                } label: {
                    Text(verbatim: "+ \(addLabel)").font(Theme.openSans(15)).foregroundStyle(EntryStyle.textSoft)
                        .padding(.horizontal, 14).frame(height: 34)
                        .overlay(Capsule().strokeBorder(EntryStyle.borderCard, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).fixedSize()
                .accessibilityLabel(addLabel)
            }
            if ids.isEmpty, unlinked.isEmpty {
                Text(verbatim: emptyText).font(Theme.openSans(15)).foregroundStyle(EntryStyle.textMuted).frame(height: 34)
            }
        }
    }
}

/// A number stepped down and up from 0, with its unit ("6 glasses", "7.5 hours").
struct EntryStepper: View {
    let label: String
    @Binding var value: Double
    let maximum: Double
    let step: Double
    let unit: String

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 0) {
                button("minus", "Less") { value = max(0, value - step) }
                Text(verbatim: value.formatted()).font(EntryStyle.body).foregroundStyle(EntryStyle.textSecondary)
                    .frame(minWidth: 52).accessibilityLabel("\(label): \(value.formatted()) \(unit)")
                button("plus", "More") { value = min(maximum, value + step) }
            }
            .frame(height: 40)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(EntryStyle.borderCard, lineWidth: 1))
            Text(verbatim: unit).font(Theme.openSans(15)).foregroundStyle(EntryStyle.textSoft)
        }
    }

    private func button(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(EntryStyle.textSoft)
                .frame(width: 38, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(name)
    }
}
