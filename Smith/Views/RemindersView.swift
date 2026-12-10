import SwiftUI
import SmithCore

/// The Reminders page: what's coming up, what has no day, and what's done.
/// Reminders live in Chronicles ("Smith reminders"); one with a day notifies on this device.
struct RemindersView: View {
    @Environment(AppModel.self) private var app
    @State private var hasDay = false
    @State private var when = RemindersView.anHourFromNow
    /// Shown under the date when the time picked has already gone by (the page was left open).
    @State private var pastNote: String?
    /// How many finished reminders are listed.
    private static let doneShown = 10
    private static var anHourFromNow: Date { Date().addingTimeInterval(3600) }

    var body: some View {
        // What's being typed is kept with the app, so it is still here after a look at another page
        @Bindable var drafts = app
        let all = app.store.reminders
        let open = Reminder.ordered(all.filter { !$0.done })
        let dated = open.filter { $0.day != nil }
        let anyTime = open.filter { $0.day == nil }
        let done = all.filter(\.done).sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.doneShown)
        let today = Day.key()

        GlassSheet(title: "Reminders") {
            // The box to add one: what to remember, a clock for a day and time, and Add
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "plus").foregroundStyle(Theme.dim).frame(width: 20)
                    TextField("", text: $drafts.pageDrafts.reminder, prompt: Text("Remind me to…").foregroundStyle(Theme.faint))
                        .textFieldStyle(.plain).font(Theme.rounded(15, .regular))
                        .onSubmit(add)
                        .accessibilityLabel("Remind me to")
                    // The clock: on a day and time (it starts an hour from now, not from when the page was opened)
                    Button {
                        if !hasDay && when < Date() { when = Self.anHourFromNow }
                        withAnimation(.easeInOut(duration: 0.2)) { hasDay.toggle() }
                    } label: {
                        Image(systemName: hasDay ? "clock.fill" : "clock").font(.system(size: 17))
                            .foregroundStyle(hasDay ? Theme.teal : Theme.dim)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.tap)
                    .help(hasDay ? "No day or time" : "On a day and time")
                    .accessibilityLabel("On a day and time").accessibilityValue(hasDay ? "On" : "Off")
                    if !app.pageDrafts.reminder.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button(action: add) {
                            Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 30, height: 30).background(Theme.teal, in: Circle())
                        }
                        .buttonStyle(.tap).help("Add reminder").accessibilityLabel("Add reminder")
                    }
                }
                if hasDay {
                    DatePicker("When", selection: $when, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        .font(Theme.rounded(13)).labelsHidden().padding(.leading, 32)
                    if let pastNote { Text(pastNote).font(Theme.rounded(12)).foregroundStyle(Theme.amber).padding(.leading, 32) }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .reminderBox()
            if ReminderNotifier.shared.turnedOff {
                Text("Notifications are off for \(app.store.settings.name), so reminders only show here. You can turn them on in your device's Settings, under Notifications.")
                    .font(Theme.rounded(12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }

            if open.isEmpty && done.isEmpty {
                Text("Nothing to remember yet. Add one here, or ask \(app.store.settings.name) to remind you of something.")
                    .font(Theme.rounded(14)).foregroundStyle(Theme.dim).padding(.top, 12)
            }
            if !dated.isEmpty {
                SectionLabel("Coming up")
                ForEach(dated) { reminder in row(reminder, late: (reminder.day ?? today) < today) }
            }
            if !anyTime.isEmpty {
                SectionLabel("Any time")
                ForEach(anyTime) { row($0) }
            }
            if !done.isEmpty {
                SectionLabel("Done")
                ForEach(Array(done)) { row($0) }
                let more = all.count(where: \.done) - done.count
                if more > 0 {
                    Button("Clear \(more) older finished \(more == 1 ? "reminder" : "reminders")") { clearOlderDone() }
                        .buttonStyle(.tap).font(Theme.rounded(12, .medium)).foregroundStyle(Theme.dim)
                }
            }
            Text("Kept in Chronicles, in the topic “\(SmithTopics.aiMemory)”, tagged “\(MemoryTags.reminder)”. One with a day notifies you on this device (at \(Reminder.defaultTime) when it has no time).")
                .font(Theme.rounded(11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 18)
        }
    }

    private func row(_ reminder: Reminder, late: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button {
                var changed = reminder
                changed.done.toggle(); changed.updatedAt = Date()
                app.store.saveReminder(changed)
            } label: {
                Image(systemName: reminder.done ? "checkmark.circle.fill" : "circle").foregroundStyle(reminder.done ? Theme.teal : Theme.dim)
            }
            .buttonStyle(.tap).help(reminder.done ? "Not done after all" : "Done")
            .accessibilityLabel(reminder.done ? "Done. Tap if not done after all" : "Mark done")
            VStack(alignment: .leading, spacing: 4) {
                Text(reminder.text).font(Theme.rounded(15, .regular)).foregroundStyle(reminder.done ? Theme.dim : Theme.text)
                    .strikethrough(reminder.done).fixedSize(horizontal: false, vertical: true)
                if !reminder.whenText.isEmpty {
                    Text(reminder.whenText + (late && !reminder.done ? " · past" : "")).font(Theme.rounded(12)).foregroundStyle(Theme.dim)
                }
            }
            Spacer(minLength: 8)
            Button { app.store.deleteReminder(reminder.id) } label: {
                Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(Theme.faint)
            }
            .buttonStyle(.tap).help("Delete this reminder").accessibilityLabel("Delete this reminder")
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .reminderBox()
    }

    private func add() {
        let text = String(app.pageDrafts.reminder.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Reminder.maxText))
        guard !text.isEmpty else { return }
        // A time that has passed never notifies: asked to pick again, not saved as if it would
        if hasDay && when <= Date() {
            when = Self.anHourFromNow
            pastNote = "That time has passed, so it’s set to an hour from now. Change it if you like, then add again."
            return
        }
        let day = hasDay ? Day.key(for: when) : nil
        let time = hasDay ? ChroniclesShapes.clockTime(when, calendar: .current) : nil
        app.store.saveReminder(Reminder(text: text, day: day, time: time))
        app.pageDrafts.reminder = ""; hasDay = false; pastNote = nil
        when = Self.anHourFromNow
    }

    /// Finished reminders past the ones listed: deleted, so they stop being kept and synced.
    private func clearOlderDone() {
        let older = app.store.reminders.filter(\.done).sorted { $0.updatedAt > $1.updatedAt }.dropFirst(Self.doneShown)
        for reminder in older { app.store.deleteReminder(reminder.id) }
    }
}

private extension View {
    /// The box around the add field and around each reminder: darker than the page,
    /// with an edge that can be seen, so each reads as its own thing.
    func reminderBox() -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return background(Color.black.opacity(0.38), in: shape).overlay(shape.stroke(.white.opacity(0.14)))
    }
}
