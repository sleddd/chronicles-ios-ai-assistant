import SwiftUI
import SmithCore

/// A new id for an item in a list, as Chronicles makes them (crypto.randomUUID).
func newItemID() -> String { UUID().uuidString.lowercased() }

/// A small × that removes the thing beside it.
struct EntryRemoveButton: View {
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).foregroundStyle(EntryStyle.textMuted)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// A list of things with an amount each (a routine's exercises: "Sun salutation" · "5 min"), each
/// line two boxes and a ×, and a box under them to add another (Return adds it).
struct EntryItemList: View {
    @Binding var items: [JSONValue]
    let namePlaceholder: String
    let amountPlaceholder: String
    let addPlaceholder: String
    @State private var adding = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 10) {
                    EntryTextField(label: "\(namePlaceholder) \(index + 1)", text: field(index, "name"), placeholder: namePlaceholder)
                    EntryTextField(label: "\(namePlaceholder) \(index + 1) amount", text: field(index, "amount"), placeholder: amountPlaceholder)
                        .frame(maxWidth: 180)
                    EntryRemoveButton(label: "Remove \(item["name"]?.string ?? namePlaceholder.lowercased())") { remove(index) }
                }
            }
            EntryTextField(label: addPlaceholder, text: $adding, placeholder: addPlaceholder)
                .onSubmit(add)
        }
    }

    private func field(_ index: Int, _ key: String) -> Binding<String> {
        Binding(get: { items.indices.contains(index) ? items[index][key]?.string ?? "" : "" },
                set: { newText in
                    guard items.indices.contains(index), case .object(var fields) = items[index] else { return }
                    fields[key] = .string(newText); items[index] = .object(fields)
                })
    }

    private func add() {
        let name = adding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        items.append(["id": .string(newItemID()), "name": .string(name), "amount": ""])
        adding = ""
    }

    private func remove(_ index: Int) { if items.indices.contains(index) { items.remove(at: index) } }
}

/// Stars, 0 to 5 in halves: a star sets that many; the same star again takes off half.
struct EntryRating: View {
    @Binding var rating: Double

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { star in
                let value = Double(star)
                Button { rating = rating == value ? value - 0.5 : rating == value - 0.5 ? 0 : value } label: {
                    Image(systemName: rating >= value ? "star.fill" : rating >= value - 0.5 ? "star.leadinghalf.filled" : "star")
                        .font(.system(size: 24, weight: .light)).foregroundStyle(rating >= value - 0.5 ? EntryStyle.accent : EntryStyle.textMuted)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("\(star) star\(star == 1 ? "" : "s")")
            }
            if rating > 0 {
                Text(verbatim: rating.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(rating))" : String(rating))
                    .font(Theme.openSans(14, weightValue: 600)).foregroundStyle(EntryStyle.accent).padding(.leading, 8)
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Rating")
    }
}

/// How far through, 0–100%, a slider in the accent with its word ("45% read").
struct EntryPercent: View {
    @Binding var percent: Int
    let word: String

    var body: some View {
        HStack(spacing: 16) {
            Slider(value: Binding(get: { Double(percent) }, set: { percent = Int($0.rounded()) }), in: 0...100, step: 1)
                .tint(EntryStyle.accent).accessibilityLabel("Progress").accessibilityValue(word)
            Text(verbatim: word).font(Theme.openSans(14, weightValue: 600)).foregroundStyle(EntryStyle.accent)
                .frame(minWidth: 110, alignment: .trailing)
        }
    }
}

/// A training plan's categories: each its name and a ×, then the activities that count toward it
/// as small chips; a box under them adds one.
struct TrainingCategoriesField: View {
    @Binding var categories: [JSONValue]
    @State private var adding = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(categories.enumerated()), id: \.offset) { index, category in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        EntryTextField(label: "Category \(index + 1)", text: name(index), placeholder: "Category \(index + 1)")
                        EntryRemoveButton(label: "Remove \(category["name"]?.string ?? "category \(index + 1)")") {
                            if categories.indices.contains(index) { categories.remove(at: index) }
                        }
                    }
                    Text(verbatim: "Counts automatically").font(Theme.openSans(13)).foregroundStyle(EntryStyle.textMuted)
                    FlowLayout(spacing: 8) {
                        ForEach(KindForms.exerciseTypes, id: \.value) { activity in
                            let types = (category["exerciseTypes"]?.array ?? []).compactMap(\.string)
                            let isOn = types.contains(activity.value)
                            Button { toggle(activity.value, at: index) } label: {
                                Text(verbatim: KindForms.shortActivity(activity)).font(Theme.openSans(13))
                                    .foregroundStyle(isOn ? EntryStyle.accent : EntryStyle.textSoft)
                                    .padding(.horizontal, 11).frame(height: 28)
                                    .overlay(Capsule().strokeBorder(isOn ? EntryStyle.accent : EntryStyle.borderCard.opacity(0.75), lineWidth: 1))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
            }
            EntryTextField(label: "Add a category", text: $adding, placeholder: "+ Add a category").onSubmit(add)
            Text(verbatim: "A session counts toward the category it names, else the one its activity is ticked under.")
                .font(Theme.openSans(14)).foregroundStyle(EntryStyle.textMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func name(_ index: Int) -> Binding<String> {
        Binding(get: { categories.indices.contains(index) ? categories[index]["name"]?.string ?? "" : "" },
                set: { newName in
                    guard categories.indices.contains(index), case .object(var fields) = categories[index] else { return }
                    fields["name"] = .string(newName); categories[index] = .object(fields)
                })
    }

    private func toggle(_ activity: String, at index: Int) {
        guard categories.indices.contains(index), case .object(var fields) = categories[index] else { return }
        var types = (fields["exerciseTypes"]?.array ?? []).compactMap(\.string)
        if types.contains(activity) { types.removeAll { $0 == activity } } else { types.append(activity) }
        fields["exerciseTypes"] = .array(types.map { .string($0) }); categories[index] = .object(fields)
    }

    private func add() {
        let name = adding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        categories.append(["id": .string(newItemID()), "name": .string(name), "exerciseTypes": []])
        adding = ""
    }
}

/// A training plan's phases: each its name, its weeks and the hours for each category, with its
/// total; "+ Add phase" adds the next ("Phase 2", 6 weeks).
struct TrainingPhasesField: View {
    @Binding var phases: [JSONValue]
    let categories: [JSONValue]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(phases.enumerated()), id: \.offset) { index, phase in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        EntryTextField(label: "Phase \(index + 1) name", text: text(index, "name"), placeholder: "Phase \(index + 1)")
                        EntryTextField(label: "Phase \(index + 1) weeks", text: text(index, "weeks", digits: true), placeholder: "6").frame(width: 72)
                        Text(verbatim: "weeks").font(Theme.openSans(14)).foregroundStyle(EntryStyle.textSoft)
                        EntryRemoveButton(label: "Remove \(phase["name"]?.string ?? "phase")") { if phases.indices.contains(index) { phases.remove(at: index) } }
                    }
                    if !categories.isEmpty {
                        FlowLayout(spacing: 10) {
                            ForEach(Array(categories.enumerated()), id: \.offset) { _, category in
                                let categoryID = category["id"]?.string ?? ""
                                HStack(spacing: 8) {
                                    Text(verbatim: category["name"]?.string ?? "—").font(Theme.openSans(14)).foregroundStyle(EntryStyle.textSoft)
                                    EntryTextField(label: "\(phase["name"]?.string ?? "Phase") \(category["name"]?.string ?? "") hours",
                                                   text: hours(index, categoryID), placeholder: "—").frame(width: 72)
                                    Text(verbatim: "h").font(Theme.openSans(14)).foregroundStyle(EntryStyle.textSoft)
                                }
                            }
                        }
                        Text(verbatim: "Total \(total(phase)) h").font(Theme.openSans(14, weightValue: 600)).foregroundStyle(EntryStyle.textSecondary)
                    }
                }
            }
            Button {
                phases.append(["id": .string(newItemID()), "name": .string("Phase \(phases.count + 1)"), "weeks": "6", "targets": [:]])
            } label: {
                Text(verbatim: "+ Add phase").font(Theme.openSans(15, weightValue: 500)).foregroundStyle(EntryStyle.accent)
            }
            .buttonStyle(.plain)
        }
    }

    private func total(_ phase: JSONValue) -> String {
        let sum = categories.reduce(0.0) { running, category in
            running + (Double(phase["targets"]?[category["id"]?.string ?? ""]?.string ?? "") ?? 0)
        }
        return sum.rounded() == sum ? String(Int(sum)) : String(sum)
    }

    private func text(_ index: Int, _ key: String, digits: Bool = false) -> Binding<String> {
        Binding(get: { phases.indices.contains(index) ? phases[index][key]?.string ?? "" : "" },
                set: { newText in
                    guard phases.indices.contains(index), case .object(var fields) = phases[index] else { return }
                    fields[key] = .string(digits ? newText.filter { $0.isASCII && $0.isNumber } : newText); phases[index] = .object(fields)
                })
    }

    private func hours(_ index: Int, _ categoryID: String) -> Binding<String> {
        Binding(get: { phases.indices.contains(index) ? phases[index]["targets"]?[categoryID]?.string ?? "" : "" },
                set: { newText in
                    guard phases.indices.contains(index), case .object(var fields) = phases[index] else { return }
                    var targets = fields["targets"]?.object ?? [:]
                    targets[categoryID] = .string(newText.filter { ($0.isASCII && $0.isNumber) || $0 == "." })
                    fields["targets"] = .object(targets); phases[index] = .object(fields)
                })
    }
}

/// A menu plan's week: the day it starts, then each of its seven days with a box for breakfast,
/// lunch, dinner and a snack ("Add a meal").
struct MenuWeekField: View {
    @Binding var weekStart: String
    /// The recipes to pick for a meal (none: the meal is typed only).
    var recipes: [RecipeRef] = []
    @Binding var days: [String: JSONValue]

    private var firstDay: Date { EntryDateTimeField.dayFormat.date(from: weekStart) ?? Date() }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            EntryDateTimeField(label: "Week starting", day: $weekStart)
            ForEach(0..<7, id: \.self) { offset in
                let day = Calendar.current.date(byAdding: .day, value: offset, to: firstDay) ?? firstDay
                let dayKey = EntryDateTimeField.dayFormat.string(from: day)
                VStack(alignment: .leading, spacing: 8) {
                    EntryLabel(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    ForEach(KindForms.mealSlots, id: \.value) { slot in
                        HStack(spacing: 14) {
                            Text(verbatim: slot.label).font(Theme.openSans(14)).foregroundStyle(EntryStyle.textSoft).frame(width: 80, alignment: .leading)
                            EntryTextField(label: "\(day.formatted(.dateTime.weekday(.wide))) \(slot.label)", text: meal(dayKey, slot.value), placeholder: "Add a meal")
                            if !recipes.isEmpty { recipeMenu(dayKey, slot.value) }
                        }
                    }
                }
            }
        }
    }

    /// A meal's recipe: picking one names the meal after it when it has no name yet.
    private func recipeMenu(_ dayKey: String, _ slot: String) -> some View {
        let chosenID = days[dayKey]?[slot]?["recipeId"]?.int
        return Menu {
            Button("No recipe") { setRecipe(dayKey, slot, nil) }
            ForEach(recipes) { recipe in Button(recipe.name) { setRecipe(dayKey, slot, recipe) } }
        } label: {
            Image(systemName: "fork.knife").font(.system(size: 15, weight: .light))
                .foregroundStyle(chosenID != nil ? EntryStyle.accent : EntryStyle.textMuted)
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(chosenID.flatMap { id in recipes.first { $0.id == String(id) }?.name }.map { "Recipe: \($0)" } ?? "Pick a recipe")
    }

    private func setRecipe(_ dayKey: String, _ slot: String, _ recipe: RecipeRef?) {
        var dayFields = filledDay(dayKey)
        var slotFields = dayFields[slot]?.object ?? [:]
        slotFields["recipeId"] = recipe.flatMap { Int($0.id) }.map { .number(Double($0)) } ?? .null
        slotFields["recipeName"] = .string(recipe?.name ?? "")
        if (slotFields["mealName"]?.string ?? "").isEmpty, let recipe { slotFields["mealName"] = .string(recipe.name) }
        dayFields[slot] = .object(slotFields)
        days[dayKey] = .object(dayFields)
    }

    /// The day as Chronicles keeps one: every meal there, each with its recipe link.
    private func filledDay(_ dayKey: String) -> [String: JSONValue] {
        var dayFields = days[dayKey]?.object ?? [:]
        for each in KindForms.mealSlots where dayFields[each.value] == nil {
            dayFields[each.value] = ["mealName": "", "recipeId": .null, "recipeName": ""]
        }
        return dayFields
    }

    private func meal(_ dayKey: String, _ slot: String) -> Binding<String> {
        Binding(get: { days[dayKey]?[slot]?["mealName"]?.string ?? "" },
                set: { newMeal in
                    var dayFields = filledDay(dayKey)
                    var slotFields = dayFields[slot]?.object ?? [:]
                    slotFields["mealName"] = .string(newMeal)
                    dayFields[slot] = .object(slotFields)
                    days[dayKey] = .object(dayFields)
                })
    }
}
