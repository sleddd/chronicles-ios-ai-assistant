import Foundation
import Testing
@testable import SmithCore

/// Reminders: kept in Chronicles like Smith's other records, and Smith's tool for them.
@Suite struct RemindersTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-25T14:00:00Z")!

    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var _items: [Reminder] = []
        var items: [Reminder] { lock.withLock { _items } }
        func save(_ reminder: Reminder) { lock.withLock { if let existingIndex = _items.firstIndex(where: { $0.id == reminder.id }) { _items[existingIndex] = reminder } else { _items.append(reminder) } } }
        func remove(_ id: UUID) { lock.withLock { _items.removeAll { $0.id == id } } }
    }

    func tool(_ box: Box) -> RemindersTool {
        RemindersTool(list: { box.items }, save: { box.save($0) }, remove: { box.remove($0) }, today: { "2026-11-25" }, now: { self.now })
    }

    @Test func aReminderGoesToChroniclesAndComesBackTheSame() throws {
        let reminder = Reminder(text: "Call the vet", day: "2026-11-27", time: "15:00", at: now)
        let entry = SmithRecord.reminder(reminder).entry(topicID: 19)
        #expect(entry.content == "<p>Call the vet</p>")
        #expect(entry.metadata["_customFields"]?["smithKind"]?.string == "reminder")
        #expect(SmithRecord.reminder(reminder).topic == "AI Memory")
        #expect(EntryTags.of(entry.metadata["_customFields"]) == ["reminder"])
        let back = try #require(SmithRecord.from(content: entry.content, metadata: entry.metadata, topic: SmithTopics.reminders, entryID: 5, updatedAt: now))
        guard case .reminder(let got) = back else { Issue.record("not a reminder"); return }
        #expect(got.id == reminder.id && got.text == reminder.text && got.day == reminder.day && got.time == reminder.time && got.done == false)
        #expect(back.fingerprint == SmithRecord.reminder(reminder).fingerprint)
        // One they typed into the topic in Chronicles themselves: its words, no day
        let own = try #require(SmithRecord.from(content: "<p>Water the fern</p>", metadata: ["_taxonomyId": 19], topic: SmithTopics.reminders, entryID: 6, updatedAt: now))
        guard case .reminder(let mine) = own else { Issue.record("not a reminder"); return }
        #expect(mine.text == "Water the fern" && mine.day == nil && !mine.done)
        // Smith's change records are for reading in Chronicles, never taken for a memory
        #expect(SmithRecord.from(content: "<p>Smith changed the plan</p>", metadata: ["_customFields": ["smithKind": "planChange"]],
                                 topic: SmithTopics.changes, entryID: 7, updatedAt: now) == nil)
    }

    @Test func whenAReminderIsAnnounced() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        let iso = ISO8601DateFormatter()
        #expect(Reminder(text: "a", day: "2026-11-27", time: "15:00").fireDate(calendar: calendar) == iso.date(from: "2026-11-27T15:00:00Z"))
        #expect(Reminder(text: "a", day: "2026-11-27").fireDate(calendar: calendar) == iso.date(from: "2026-11-27T09:00:00Z"))
        #expect(Reminder(text: "a").fireDate(calendar: calendar) == nil)
        // A time needs a day
        #expect(Reminder(text: "a", day: nil, time: "15:00").time == nil)
        let order = Reminder.ordered([Reminder(text: "any"), Reminder(text: "later", day: "2026-12-01"), Reminder(text: "soon", day: "2026-11-26", time: "08:00")])
        #expect(order.map(\.text) == ["soon", "later", "any"])
    }

    @Test func smithSetsListsChangesAndTicksOffReminders() async throws {
        let box = Box()
        let remindersTool = tool(box)
        // Inferred: asks first, saves nothing
        #expect(try await remindersTool.run(["action": "add", "text": "Call the vet", "date": "2026-11-27", "explicit": false]).hasPrefix("Not done."))
        #expect(box.items.isEmpty)
        #expect(try await remindersTool.run(["action": "add", "text": "Call the vet", "date": "2026-11-27", "time": "15:00", "explicit": true])
                == "Reminder set: Call the vet (Fri 27 Nov, 15:00).")
        #expect(try await remindersTool.run(["action": "add", "text": "Buy stamps", "explicit": true]).contains("no day"))
        #expect(try await remindersTool.run(["action": "add", "text": "Bins", "date": "tomorrow", "explicit": true]) == "date must be YYYY-MM-DD or \"none\".")
        #expect(box.items.count == 2)
        #expect(try await remindersTool.run(["action": "list", "explicit": false]) == "- Call the vet (Fri 27 Nov, 15:00)\n- Buy stamps")

        // (After 09:00 where the test runs, it also says there'll be no notification today)
        #expect(try await remindersTool.run(["action": "change", "reminder": "vet", "date": "2026-11-25", "time": "none", "explicit": true])
                .hasPrefix("Reminder changed: Call the vet (Wed 25 Nov)."))
        #expect(try await remindersTool.run(["action": "list", "explicit": false]).hasPrefix("- Call the vet (Wed 25 Nov) [today]"))
        #expect(try await remindersTool.run(["action": "done", "reminder": "stamps", "explicit": true]) == "Ticked off: Buy stamps.")
        #expect(box.items.first { $0.text == "Buy stamps" }?.done == true)
        #expect(try await remindersTool.run(["action": "remove", "reminder": "vet", "explicit": true]) == "Removed the reminder: Call the vet.")
        #expect(try await remindersTool.run(["action": "list", "explicit": false]) == "No reminders.")
        #expect(try await remindersTool.run(["action": "done", "reminder": "nothing like it", "explicit": true]).hasPrefix("No reminder matches"))
    }
}
