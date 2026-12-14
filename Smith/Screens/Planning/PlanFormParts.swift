import SwiftUI
import SmithCore

// The pieces Planning's forms share: the sheet with Cancel, its title and Save (and Delete at the
// foot), a day that can be set or left off, a choice from a menu, notes, and days as dates.

/// What Planning opens to change: a goal, a milestone, a new task, or part of the vision.
enum PlanEditorItem: Identifiable, Equatable {
    case goal(id: String?, area: String?)
    case milestone(id: String?, goalID: String?)
    case newTask(TaskPreset)
    case vision
    case areaVision(String)
    case areaPhoto(String)
    case newArea

    var id: String {
        switch self {
        case .goal(let goalID, let area): "goal:\(goalID ?? "new"):\(area ?? "")"
        case .milestone(let milestoneID, let goalID): "milestone:\(milestoneID ?? "new"):\(goalID ?? "")"
        case .newTask(let preset): "task:new:\(preset.day ?? ""):\(preset.time ?? ""):\(preset.goalID ?? ""):\(preset.milestoneID ?? "")"
        case .vision: "vision"
        case .areaVision(let name): "areaVision:\(name)"
        case .areaPhoto(let name): "areaPhoto:\(name)"
        case .newArea: "newArea"
        }
    }
}

/// Where a new task starts: the day and time it was made on, and what it's part of.
struct TaskPreset: Equatable, Hashable {
    var day: String? = nil
    var time: String? = nil
    var goalID: String? = nil
    var milestoneID: String? = nil
}

/// The sheet Planning's forms sit in.
struct PlanEditorSheet: View {
    let item: PlanEditorItem

    var body: some View {
        switch item {
        case .goal(let goalID, let area): GoalEditor(goalID: goalID, area: area)
        case .milestone(let milestoneID, let goalID): MilestoneEditor(milestoneID: milestoneID, goalID: goalID)
        case .newTask(let preset): TaskDetailSheet(taskID: nil, preset: preset)
        case .vision: VisionTextEditor(area: nil)
        case .areaVision(let name): VisionTextEditor(area: name)
        case .areaPhoto(let name): AreaPhotoPicker(area: name)
        case .newArea: NewAreaEditor()
        }
    }
}

/// A form's sheet: Cancel, its title and Save across the top, the fields, why it can't save (or
/// what went wrong), and Delete at the foot once it exists.
struct PlanSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    /// nil: no Save (a choice saves as it's made).
    var saveLabel: String? = "Save"
    let canSave: Bool
    let isSaving: Bool
    var note: String? = nil
    var problem: String? = nil
    var deleteLabel: String? = nil
    var onDelete: (() -> Void)? = nil
    let onSave: () -> Void
    @ViewBuilder let content: Content
    @State private var confirmsDelete = false

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
                    HStack {
                        Button("Cancel") { dismiss() }.buttonStyle(.tap).font(Theme.openSans(16)).foregroundStyle(Theme.soft)
                        Spacer()
                        SmithText(title, .sectionTitle).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if let saveLabel {
                            Button(action: onSave) {
                                if isSaving { ProgressView().controlSize(.small) } else { Text(verbatim: saveLabel).font(Theme.openSans(16, .medium)) }
                            }
                            .buttonStyle(.tap).foregroundStyle(canSave ? Theme.planAccent : Theme.faint).disabled(!canSave)
                            .keyboardShortcut(.defaultAction)
                        } else {
                            // Keeps the title in the middle
                            Text("Cancel").font(Theme.openSans(16)).hidden().accessibilityHidden(true)
                        }
                    }
                    content
                    if let note { SmithText(note, .detail, color: Theme.amber) }
                    if let problem { SmithText(problem, .detail, color: Theme.rose) }
                    if let deleteLabel, let onDelete {
                        Button(role: .destructive) { confirmsDelete = true } label: {
                            Text(verbatim: deleteLabel).font(Theme.openSans(15, .medium)).foregroundStyle(Theme.rose)
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background(Theme.rose.opacity(0.1), in: Capsule())
                        }
                        .buttonStyle(.tap)
                        .disabled(isSaving)
                        .padding(.top, Theme.Space.medium)
                        .confirmationDialog(deleteLabel + "?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button(deleteLabel, role: .destructive, action: onDelete)
                        } message: {
                            Text("Chronicles keeps a copy you can put back from its list of the AI app's changes.")
                        }
                    }
                }
                .padding(Theme.Space.extraLarge)
                .frame(maxWidth: Theme.contentColumn).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(Theme.text).preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #else
        .presentationDetents([.large])
        #endif
    }
}

/// A name, big and light, as the first field of a form.
struct PlanTitleField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        TextField("", text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Theme.dim), axis: .vertical)
            .textFieldStyle(.plain).font(Theme.workSans(22, .light)).focusEffectDisabled()
            .fieldSurface()
    }
}

/// A day that can be set or left off: a switch, and the date once it's on.
struct PlanDateField: View {
    let label: String
    @Binding var isSet: Bool
    @Binding var date: Date

    var body: some View {
        LabeledField(label: label) {
            HStack {
                Toggle(isOn: $isSet.animation()) { SmithText(isSet ? "On" : "Not set", .body, color: isSet ? Theme.text : Theme.soft) }
                    .toggleStyle(.trailingSwitch)
                if isSet {
                    DatePicker(label, selection: $date, displayedComponents: .date).labelsHidden().datePickerStyle(.compact)
                }
            }
        }
    }
}

/// One choice from a menu, in a field's box: "In progress ⌃⌄".
struct PlanChoiceField<Choice: Hashable>: View {
    let label: String
    let choices: [Choice]
    @Binding var selection: Choice
    let title: (Choice) -> String

    var body: some View {
        LabeledField(label: label) {
            Menu {
                Picker(label, selection: $selection) {
                    ForEach(choices, id: \.self) { choice in Text(verbatim: title(choice)).tag(choice) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack {
                    Text(verbatim: title(selection)).font(Theme.openSans(16)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.soft)
                }
                .fieldSurface()
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("\(label): \(title(selection))")
        }
    }
}

/// Notes, as many lines as they need.
struct PlanNotesField: View {
    @Binding var text: String
    var isLoaded = true

    var body: some View {
        LabeledField(label: "Notes") {
            TextField("", text: $text, prompt: Text(verbatim: isLoaded ? "Anything to remember" : "Reading the notes…").foregroundStyle(Theme.dim),
                      axis: .vertical)
                .lineLimit(3...12)
                .textFieldStyle(.plain).font(Theme.openSans(16)).focusEffectDisabled()
                .disabled(!isLoaded)
                .fieldSurface()
        }
    }
}

/// Days ("2027-01-05") as dates for the pickers, and back.
enum PlanDates {
    static func date(_ day: String?) -> Date? {
        guard let day, let (year, month, dayOfMonth) = Day.parse(String(day.prefix(10))) else { return nil }
        return Calendar.current.date(from: DateComponents(year: year, month: month, day: dayOfMonth, hour: 12))
    }

    static func day(_ date: Date) -> String { Day.key(for: date) }

    /// "09:30" as a time today, for the time picker.
    static func clock(_ time: String?) -> Date? {
        guard let parts = time?.split(separator: ":").compactMap({ Int($0) }), parts.count >= 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }

    static func time(_ date: Date) -> String { DayPlan.nowText(date) }
}
