import SwiftUI
import SmithCore

/// The day's boxes (tasks, priorities, habits, doses, shopping) ticked from Home and Today.
/// A tick shows at once and is saved in Chronicles after; a save that fails takes back only
/// its own tick. One place, so the same tick shows the same on every screen.
@MainActor @Observable
final class DayTicker {
    private let chronicles: ChroniclesConnection
    private var tasks = PendingTicks<Bool>()
    private var priorities = PendingTicks<Bool>()
    private var shopping = PendingTicks<Bool>()
    private var doses = PendingTicks<Bool>()
    private var habits = PendingTicks<Int>()
    private var exercise = PendingTicks<Bool>()

    init(chronicles: ChroniclesConnection) { self.chronicles = chronicles }

    /// Fresh from Chronicles: what it says now wins over what was ticked here.
    func clear() { tasks.clear(); priorities.clear(); shopping.clear(); doses.clear(); habits.clear(); exercise.clear() }

    /// Whether ticking saves anywhere (only while connected).
    var canTick: Bool { chronicles.isUnlocked }

    // MARK: read

    func isDone(_ task: PlanTask) -> Bool { tasks[task.id] ?? (task.status == .done) }
    func isDone(_ priority: PriorityList.Item) -> Bool { priorities[priority.key] ?? priority.done }
    func isGot(_ item: ShoppingList.Item) -> Bool { shopping[item.id] ?? item.checked }
    func isTaken(_ dose: DayOverview.Dose) -> Bool { doses[Self.doseKey(dose)] ?? (dose.status == "taken") }
    func count(_ habit: DayOverview.HabitToday) -> Int { habits[habit.id] ?? habit.count }
    func isDone(_ slot: DayOverview.ExerciseSlot) -> Bool { exercise[slot.key] ?? slot.done }

    static func doseKey(_ dose: DayOverview.Dose) -> String { "\(dose.medicationID)|\(dose.time)" }

    // MARK: change

    func setTask(_ task: PlanTask, done: Bool) {
        save(\.tasks, kind: "task", task.id, to: done) { [chronicles] in await chronicles.setTask(task.id, done: done) }
    }

    func setPriority(_ priority: PriorityList.Item, done: Bool) {
        save(\.priorities, kind: "priority", priority.key, to: done) { [chronicles] in await chronicles.setPriority(priority, done: done) }
    }

    func setGot(_ item: ShoppingList.Item, onList listID: String, got: Bool) {
        save(\.shopping, kind: "shopping", item.id, to: got) { [chronicles] in await chronicles.setShoppingItem(item.id, onList: listID, got: got) }
    }

    func setTaken(_ dose: DayOverview.Dose, taken: Bool) {
        save(\.doses, kind: "dose", Self.doseKey(dose), to: taken) { [chronicles] in
            await chronicles.setDose(medicationID: dose.medicationID, time: dose.time, taken: taken)
        }
    }

    /// A routine session logged done in Chronicles, or taken back.
    func setExercise(_ slot: DayOverview.ExerciseSlot, done: Bool) {
        save(\.exercise, kind: "exercise", slot.key, to: done) { [chronicles] in await chronicles.setExercise(slot, done: done) }
    }

    /// Not done yet: one more check-in. Done: one fewer (so a tick can be taken back).
    func toggleHabit(_ habit: DayOverview.HabitToday) {
        let current = count(habit)
        let addsCheckIn = current < habit.target
        save(\.habits, kind: "habit", habit.id, to: max(0, current + (addsCheckIn ? 1 : -1))) { [chronicles] in
            await chronicles.setHabit(habit.id, add: addsCheckIn)
        }
    }

    /// Shows the tick at once and saves it after. Ticks on the same box are saved one after
    /// another, in the order they were made (`WriteQueue`): a quick tick and untick can't
    /// reach Chronicles the other way round, or both start from the same copy.
    private func save<Value: Equatable>(_ ticks: ReferenceWritableKeyPath<DayTicker, PendingTicks<Value>>, kind: String, _ key: String, to value: Value,
                                        write: @escaping @MainActor () async -> Bool) {
        let attempt = self[keyPath: ticks].set(key, to: value)
        let queueKey = "tick:\(kind):\(key)"
        Task { [weak self] in
            let saved = await WriteQueue.shared.run(queueKey) { await write() }
            if !saved { self?[keyPath: ticks].failed(key, attempt: attempt) }
        }
    }
}
