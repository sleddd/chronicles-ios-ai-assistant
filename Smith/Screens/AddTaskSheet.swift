import SwiftUI
import SmithCore

/// A small sheet to add a task for today: its words and, if it has one, a time.
struct AddTaskSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var hasTime = false
    @State private var time = Date()
    @State private var isSaving = false
    @State private var problem: String?

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                HStack {
                    Button("Cancel") { dismiss() }.buttonStyle(.tap).font(Theme.openSans(16)).foregroundStyle(Theme.soft)
                    Spacer()
                    SmithText("Add task", .sectionTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { save() } label: {
                        if isSaving { ProgressView().controlSize(.small) } else { Text("Add").font(Theme.openSans(16, .medium)) }
                    }
                    .buttonStyle(.tap).foregroundStyle(canSave ? Theme.accent : Theme.faint).disabled(!canSave)
                }
                TextField("", text: $title, prompt: Text("What needs doing?").foregroundStyle(Theme.dim))
                    .textFieldStyle(.plain).font(Theme.openSans(17)).focusEffectDisabled().onSubmit(save)
                    .fieldSurface()
                Toggle(isOn: $hasTime) { SmithText("At a time", .rowTitle) }.toggleStyle(.trailingSwitch)
                if hasTime { DatePicker("", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.compact) }
                if !app.chronicles.isUnlocked { SmithText("Unlock Smith to add tasks to Chronicles.", .detail, color: Theme.amber) }
                if let problem { SmithText(problem, .detail, color: Theme.rose) }
                Spacer(minLength: 0)
            }
            .padding(Theme.Space.extraLarge)
            .frame(maxWidth: Theme.contentColumn).frame(maxWidth: .infinity)
        }
        .foregroundStyle(Theme.text).preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #else
        .presentationDetents([.medium])
        #endif
    }

    private var canSave: Bool { app.chronicles.isUnlocked && !isSaving && !title.trimmingCharacters(in: .whitespaces).isEmpty }

    private func save() {
        guard canSave else { return }
        isSaving = true; problem = nil
        Task {
            let failure = await app.chronicles.addTask(title: title.trimmingCharacters(in: .whitespaces), time: hasTime ? DayPlan.nowText(time) : nil)
            isSaving = false
            if let failure { problem = failure } else { dismiss() }
        }
    }
}
