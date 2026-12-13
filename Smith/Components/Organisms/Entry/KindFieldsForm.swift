import SwiftUI
import SmithCore

/// A form drawn from its description (a built-in kind's in KindForms, a bill's or spending's in
/// QuickFinance): each row in the entry card's row style, its controls one under another. What
/// isn't filled in yet shows the value a new one starts with.
struct KindFieldsForm: View {
    let rows: [KindRow]
    /// What a new one starts with.
    let defaults: [String: JSONValue]
    @Binding var values: [String: JSONValue]
    /// The first row has the line above it (not when it comes straight under the topic).
    var firstShowsLine = true
    /// The recipes, for a menu plan's meals.
    var recipes: [RecipeRef] = []
    /// The entry's name (its first line), for a media cover's lookup.
    var entryTitle = ""

    /// What is filled in, over the starting values: what the form shows and its conditions read.
    private var shown: [String: JSONValue] { defaults.merging(values) { _, given in given } }

    var body: some View {
        let current = shown
        let visible = rows.filter { $0.when.holds(current) }
        ForEach(Array(visible.enumerated()), id: \.element.label) { index, row in
            EntryFieldRow(label: row.label, labelTop: Self.labelTop(row.controls.first?.control), showsLine: index > 0 || firstShowsLine) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(row.controls.enumerated()), id: \.offset) { _, entry in
                        if entry.when.holds(current) { control(entry.control, label: row.label, current: current) }
                    }
                }
            }
        }
    }

    /// The label sits on its first control's line of text.
    private static func labelTop(_ control: KindControl?) -> CGFloat {
        switch control {
        case .chips, .taskStatus, .milestoneStatus, .weekdays, .clearableChips, .mood, .scale, .yesNo, .links: 9
        case .checklist, .shoppingItems, .ingredients: 2
        case .steps: 15
        case .stepper: 12
        case .toggle: 4
        case .dateTime: 17
        case .money, .itemList, .trainingCategories, .trainingPhases: 15
        case .menuWeek: 17
        case .rating: 8
        case .percent: 6
        case .tags, .trainingTemplate, .mediaCover: 8
        case .severity: 6
        case .counter: 12
        default: 15
        }
    }

    @ViewBuilder
    private func control(_ control: KindControl, label: String, current: [String: JSONValue]) -> some View {
        switch control {
        case .chips(let key, let options):
            EntryChips(label: label, options: options, selected: current[key]?.string) { values[key] = .string($0) }
        case .taskStatus:
            EntryChips(label: label, options: KindForms.taskStatuses, selected: KindForms.taskStatus(current)) { status in
                values.merge(KindForms.taskFields(for: status)) { _, new in new }
            }
        case .milestoneStatus:
            EntryChips(label: label, options: KindForms.milestoneStatuses, selected: current["milestoneStatus"]?.string) { status in
                values["milestoneStatus"] = .string(status); values["isCompleted"] = .bool(status == "completed")
            }
        case .dateTime(let caption, let dateKey, let timeKey):
            captioned(caption) {
                EntryDateTimeField(label: caption ?? label, day: text(dateKey), time: timeKey.map(text))
            }
        case .text(let key, let placeholder):
            EntryTextField(label: placeholder, text: text(key), placeholder: placeholder)
        case .longText(let key, let placeholder):
            EntryTextArea(label: label, text: text(key), placeholder: placeholder)
        case .number(let key, let placeholder, let caption, let unit, let asText):
            HStack(spacing: 12) {
                if let caption { Text(verbatim: caption).font(Theme.openSans(15)).foregroundStyle(EntryStyle.textSoft) }
                EntryNumberField(label: unit.map { "\(label) (\($0))" } ?? label,
                                 value: Binding(get: { current[key] },
                                                set: { newValue in
                                                    guard let newValue else { values[key] = nil; return }
                                                    values[key] = asText ? .string(TopicFieldText.display(newValue)) : newValue
                                                }),
                                 placeholder: placeholder)
                    .frame(maxWidth: 160)
                if let unit { Text(verbatim: unit).font(Theme.openSans(15)).foregroundStyle(EntryStyle.textSoft) }
            }
        case .money(let key):
            EntryMoneyField(label: label, text: text(key))
        case .itemList(let key, let namePlaceholder, let amountPlaceholder, let addPlaceholder):
            EntryItemList(items: array(key), namePlaceholder: namePlaceholder, amountPlaceholder: amountPlaceholder, addPlaceholder: addPlaceholder)
        case .trainingCategories(let key):
            TrainingCategoriesField(categories: array(key))
        case .trainingPhases(let key, let categoriesKey):
            TrainingPhasesField(phases: array(key), categories: current[categoriesKey]?.array ?? [])
        case .menuWeek(let weekKey, let daysKey):
            MenuWeekField(weekStart: text(weekKey), recipes: recipes,
                          days: Binding(get: { current[daysKey]?.object ?? [:] }, set: { values[daysKey] = .object($0) }))
        case .rating(let key):
            EntryRating(rating: Binding(get: { current[key]?.double ?? 0 }, set: { values[key] = .number($0) }))
        case .percent(let key, let verbKey):
            EntryPercent(percent: Binding(get: { current[key]?.int ?? 0 }, set: { values[key] = .number(Double($0)) }),
                         word: KindForms.progressWord(current[key]?.int ?? 0, type: current[verbKey]?.string ?? ""))
        case .trainingTemplate:
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "Start from the mountaineering template, with five categories and four phases.")
                    .font(Theme.openSans(15)).foregroundStyle(EntryStyle.textSoft).fixedSize(horizontal: false, vertical: true)
                Button { values.merge(KindForms.mountaineeringTemplate()) { _, template in template } } label: {
                    Text(verbatim: "Use template").font(Theme.openSans(15, weightValue: 500)).foregroundStyle(EntryStyle.accent)
                }
                .buttonStyle(.plain)
            }
        case .mediaCover:
            MediaCoverField(title: entryTitle, values: $values, shown: current)
        case .tags(let key):
            EntryTagsField(tags: Binding(get: { (current[key]?.array ?? []).compactMap(\.string) },
                                         set: { values[key] = .array($0.map { .string($0) }) }))
        case .severity(let key):
            EntrySeverity(severity: Binding(get: { current[key]?.int ?? 5 }, set: { values[key] = .number(Double($0)) }))
        case .toggle(let key, let caption):
            HStack(spacing: 14) {
                EntrySwitch(label: caption, isOn: Binding(get: { current[key]?.bool ?? false }, set: { values[key] = .bool($0) }))
                Text(verbatim: caption).font(Theme.openSans(15)).foregroundStyle(EntryStyle.textSoft)
            }
        case .times(let key):
            EntryTimesField(times: Binding(get: { (current[key]?.array ?? []).compactMap(\.string) },
                                           set: { values[key] = .array($0.map { .string($0) }) }))
        case .weekdays(let key):
            EntryWeekdays(days: Binding(get: { (current[key]?.array ?? []).compactMap(\.int) },
                                        set: { values[key] = .array($0.map { .number(Double($0)) }) }))
        case .counter(let key):
            EntryCounter(label: label, count: Binding(get: { current[key]?.int ?? 1 }, set: { values[key] = .number(Double($0)) }))
        case .clearableChips(let key, let options):
            let chosen = current[key]?.string ?? ""
            EntryChips(label: label, options: options, selected: chosen.isEmpty ? nil : chosen) { picked in
                values[key] = .string(picked == chosen ? "" : picked)
            }
        case .mood:
            let chosen = KindForms.mood(of: current)
            EntryChips(label: label, options: KindForms.moods.map { mood in KindOption(String(mood.value), mood.label) },
                       selected: chosen == 0 ? nil : String(chosen)) { picked in
                let value = Int(picked) ?? 0
                values.merge(KindForms.moodFields(value == chosen ? 0 : value)) { _, new in new }
            }
        case .scale(let key, let words):
            let chosen = current[key]?.int ?? 0
            EntryChips(label: label, options: words.enumerated().map { index, word in KindOption(String(index + 1), word) },
                       selected: chosen == 0 ? nil : String(chosen)) { picked in
                let value = Int(picked) ?? 0
                values[key] = .number(Double(value == chosen ? 0 : value))
            }
        case .yesNo(let key):
            let chosen = current[key]?.bool
            EntryChips(label: label, options: [KindOption("yes", "Yes"), KindOption("no", "No")],
                       selected: chosen.map { answer in answer ? "yes" : "no" }) { picked in
                let answer = picked == "yes"
                values[key] = chosen == answer ? .null : .bool(answer)
            }
        case .stepper(let key, let maximum, let step, let unit):
            EntryStepper(label: label, value: Binding(get: { current[key]?.double ?? 0 }, set: { values[key] = .number($0) }),
                         maximum: maximum, step: step, unit: unit)
        case .checklist(let key, let noun, let ticks):
            EntryChecklist(items: array(key), noun: noun, ticks: ticks)
        case .shoppingItems(let key):
            ShoppingItemsField(items: array(key))
        case .ingredients(let key):
            IngredientsField(items: array(key))
        case .steps(let key):
            StepsField(steps: array(key))
        case .links(let key, let options, let addLabel, let emptyText):
            EntryLinkChips(ids: Binding(get: { (current[key]?.array ?? []).compactMap(\.int) },
                                        set: { values[key] = .array($0.map { .number(Double($0)) }) }),
                           options: options, addLabel: addLabel, emptyText: emptyText)
        }
    }

    /// A control with its small name at the left ("Starts", "Deadline"), or alone.
    @ViewBuilder
    private func captioned<Content: View>(_ caption: String?, @ViewBuilder content: () -> Content) -> some View {
        if let caption {
            HStack(spacing: 14) {
                Text(verbatim: caption).font(Theme.openSans(14)).foregroundStyle(EntryStyle.textSoft).frame(width: 72, alignment: .leading)
                content()
            }
        } else {
            content()
        }
    }

    private func array(_ key: String) -> Binding<[JSONValue]> {
        Binding(get: { shown[key]?.array ?? [] }, set: { values[key] = .array($0) })
    }

    private func text(_ key: String) -> Binding<String> {
        Binding(get: { shown[key]?.string ?? "" }, set: { values[key] = .string($0) })
    }
}
