import Foundation

/// Medications kept as Chronicles keeps them: an entry in the Medication topic (name, dosage, how
/// often, reminder times, whether they take it now), with what changed and when in `_changes`
/// (client/src/utils/healthChanges.ts): started, stopped, dose, how often, reminder times. Med
/// history and the health insights line those dates up against the rest of the log.
public enum MedicationChanges {
    public static let frequencies = ["once_daily", "twice_daily", "three_times_daily", "weekly", "as_needed", "custom"]
    static let frequencyLabels = ["once_daily": "Once daily", "twice_daily": "Twice daily", "three_times_daily": "Three times daily",
                                  "three_daily": "Three times daily", "as_needed": "As needed", "weekly": "Weekly", "custom": "Custom"]

    /// Reminder times a new medication starts with, by how often it's taken.
    public static func defaultTimes(_ frequency: String) -> [String] {
        switch frequency {
        case "twice_daily": ["08:00", "20:00"]
        case "three_times_daily", "three_daily": ["08:00", "14:00", "20:00"]
        case "as_needed": []
        default: ["08:00"]
        }
    }

    static func clean(_ value: JSONValue?) -> String {
        HealthLibrary.string(value).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    static func times(_ value: JSONValue?) -> String {
        (value?.array ?? []).compactMap(\.string).sorted().joined(separator: ", ")
    }
    static func isActive(_ fields: [String: JSONValue]?) -> Bool { fields != nil && fields?["isActive"]?.bool != false }

    /// The fields with what changed since `before` (nil: a new medication) added to `_changes`, as
    /// Chronicles records it: one change of a kind a day (its first "from", latest "to"), dropped when
    /// it ends where it began; started and stopped on one day cancel out.
    public static func withChanges(before: [String: JSONValue]?, after: [String: JSONValue], today: String) -> [String: JSONValue] {
        var list = ((after["_changes"] ?? before?["_changes"])?.array ?? []).filter { $0["date"]?.string != nil && $0["kind"]?.string != nil }
        func merge(_ kind: String, from: String, to: String) {
            if let index = list.firstIndex(where: { $0["date"]?.string == today && $0["kind"]?.string == kind }) {
                let first = list[index]["from"]?.string ?? ""
                if first == to { list.remove(at: index) } else { list[index] = ["date": .string(today), "kind": .string(kind), "from": .string(first), "to": .string(to)] }
            } else {
                list.append(["date": .string(today), "kind": .string(kind), "from": .string(from), "to": .string(to)])
            }
        }
        func toggle(_ kind: String, to: String? = nil) {
            let opposite = kind == "started" ? "stopped" : "started"
            if let index = list.firstIndex(where: { $0["date"]?.string == today && $0["kind"]?.string == opposite }) { list.remove(at: index); return }
            guard !list.contains(where: { $0["date"]?.string == today && $0["kind"]?.string == kind }) else { return }
            var change: [String: JSONValue] = ["date": .string(today), "kind": .string(kind)]
            if let to, !to.isEmpty { change["to"] = .string(to) }
            list.append(.object(change))
        }
        if let before {
            if isActive(before) != isActive(after) { toggle(isActive(after) ? "started" : "stopped") }
            if clean(before["dosage"]) != clean(after["dosage"]) { merge("dose", from: clean(before["dosage"]), to: clean(after["dosage"])) }
            if clean(before["frequency"]) != clean(after["frequency"]) {
                merge("frequency", from: frequencyLabels[clean(before["frequency"])] ?? clean(before["frequency"]),
                      to: frequencyLabels[clean(after["frequency"])] ?? clean(after["frequency"]))
            }
            if times(before["scheduleTimes"]) != times(after["scheduleTimes"]) { merge("times", from: times(before["scheduleTimes"]), to: times(after["scheduleTimes"])) }
        } else if isActive(after), !list.contains(where: { $0["kind"]?.string == "started" }) {
            toggle("started", to: clean(after["dosage"]))
        }
        var out = after
        if !list.isEmpty || after["_changes"] != nil { out["_changes"] = .array(list) }
        return out
    }

    /// Reminder times as given ("8:00", "20:00"), kept to real times, sorted.
    static func scheduleTimes(_ value: JSONValue?) -> [String]? {
        guard let given = value?.array else { return nil }
        return Array(Set(given.compactMap { normalTime($0.string) })).sorted()
    }
}

/// The Medication topic among the topics shared with AI, or why there isn't one.
private func medicationTopic(_ context: ChroniclesActionContext) async -> (id: Int?, problem: String?) {
    let topics = await context.sharedTopics()
    if let topic = topics.first(where: { EntryKind.of(topicName: $0.name) == .medication }) { return (topic.id, nil) }
    if let id = await context.topicID(["Medication"]), await context.isKeptFromAI(topic: id) {
        return (nil, "Medication is kept from AI in Chronicles. Only they can change that, in Chronicles.")
    }
    return (nil, "There's no Medication topic in Chronicles to add it to.")
}

/// A new medication or supplement in their med list.
public struct AddMedicationTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "add_medication" }
    public var description: String {
        "Adds a medication or supplement to their med list in Chronicles (name, dose, how often, reminder times), recorded as started today, so doses can be ticked and reports can compare before and after. Undo works for two minutes."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "name": ["type": "string", "description": "As they call it, e.g. \"Melatonin extended release\""],
            "dosage": ["type": "string", "description": "e.g. \"3 mg\", \"1 capsule\""],
            "frequency": ["type": "string", "enum": .array(MedicationChanges.frequencies.map { .string($0) })],
            "schedule_times": ["type": "array", "items": ["type": "string"], "description": "Reminder times, HH:MM (24-hour), when they named them"],
            "notes": ["type": "string", "description": "e.g. \"Take with food\""],
            "explicit": explicitProperty,
        ], "required": ["name", "explicit"], "additionalProperties": false]
    }

    public func run(_ input: JSONValue) async throws -> String {
        let name = String((input["name"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(ExportParser.maxName))
        guard !name.isEmpty else { return "Give the medication's name." }
        let (topic, problem) = await medicationTopic(context)
        guard let topic else { return problem ?? "There's no Medication topic." }
        if let snapshot = await context.snapshot(),
           let existing = snapshot.medications.first(where: { MedicationChanges.clean(.string($0.name)).lowercased() == name.lowercased() }) {
            return existing.isActive ? "\(existing.name) is already in their med list; use update_medication to change it."
                : "\(existing.name) is in their med list as not taken now; use update_medication with active true to start it again."
        }
        guard input["explicit"]?.bool == true else { return askFirst("add \(name) to their med list") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        let frequency = input["frequency"]?.string.flatMap { MedicationChanges.frequencies.contains($0) ? $0 : nil } ?? "once_daily"
        let times = MedicationChanges.scheduleTimes(input["schedule_times"]) ?? MedicationChanges.defaultTimes(frequency)
        let fields = MedicationChanges.withChanges(before: nil, after: [
            "medicationName": .string(name),
            "dosage": .string(MedicationChanges.clean(input["dosage"])),
            "frequency": .string(frequency),
            "scheduleTimes": .array((frequency == "as_needed" ? [] : times).map { .string($0) }),
            "isActive": true,
            "notes": .string(MedicationChanges.clean(input["notes"])),
        ], today: context.today)
        let id = try await writer.createEntry(content: ChroniclesShapes.html(name),
                                              metadata: ["_taxonomyId": .number(Double(topic)), "_customFields": .object(fields)], now: context.now())
        let schedule = frequency == "as_needed" ? "as needed" : times.joined(separator: ", ")
        let writeResult = WriteResult(summary: "Added \(name) to the med list (\(schedule)).", undo: .deleteEntry(id: id))
        await context.didWrite(writeResult)
        return writeResult.summary + " (Undo is available for 2 minutes.)"
    }
}

/// A medication changed: its dose, how often, reminder times, notes, or stopped and started again.
public struct UpdateMedicationTool: LocalTool {
    let context: ChroniclesActionContext
    public init(_ context: ChroniclesActionContext) { self.context = context }
    public var changesData: Bool { true }
    public var name: String { "update_medication" }
    public var description: String {
        "Changes a medication in their med list: dose, how often, reminder times, notes, or active false when they stop taking it (true to start again). Recorded with today's date, as Chronicles records changes."
    }
    public var inputSchema: JSONValue {
        ["type": "object", "properties": [
            "medication": ["type": "string", "description": "Its name, e.g. \"vitamin D\""],
            "dosage": ["type": "string"],
            "frequency": ["type": "string", "enum": .array(MedicationChanges.frequencies.map { .string($0) })],
            "schedule_times": ["type": "array", "items": ["type": "string"], "description": "Reminder times, HH:MM (24-hour)"],
            "notes": ["type": "string"],
            "active": ["type": "boolean", "description": "false: they stopped taking it; true: they take it (again)"],
            "explicit": explicitProperty,
        ], "required": ["medication", "explicit"], "additionalProperties": false]
    }

    public func run(_ input: JSONValue) async throws -> String {
        let query = input["medication"]?.string ?? ""
        guard let snapshot = await context.snapshot() else { return "No Chronicles data yet." }
        let (medication, candidates) = bestMatch(snapshot.medications, name: \.name, query: query)
        guard let medication, let entryID = Int(medication.id) else {
            return candidates.isEmpty ? "No medication matches \"\(query)\"." : "Which one? \(candidates.joined(separator: ", "))."
        }
        guard input["explicit"]?.bool == true else { return askFirst("change \(medication.name)") }
        guard let writer = await context.writer() else { return "Smith is locked; unlock first." }
        let fresh = try await writer.readEntry(id: entryID)
        guard await context.entryIsShared(fresh.metadata) else { return "\(medication.name) is kept from AI in Chronicles." }
        var changed: [String] = []
        let before = try await writer.updateEntry(id: entryID) { _, metadataFields in
            let current = metadataFields["_customFields"]?.object ?? [:]
            var after = current
            if let dosage = input["dosage"]?.string { after["dosage"] = .string(MedicationChanges.clean(.string(dosage))) }
            if let frequency = input["frequency"]?.string, MedicationChanges.frequencies.contains(frequency) {
                after["frequency"] = .string(frequency)
                if frequency == "as_needed" { after["scheduleTimes"] = [] }
                else if input["schedule_times"] == nil, (current["scheduleTimes"]?.array ?? []).isEmpty {
                    after["scheduleTimes"] = .array(MedicationChanges.defaultTimes(frequency).map { .string($0) })
                }
            }
            if let times = MedicationChanges.scheduleTimes(input["schedule_times"]) { after["scheduleTimes"] = .array(times.map { .string($0) }) }
            if let notes = input["notes"]?.string { after["notes"] = .string(MedicationChanges.clean(.string(notes))) }
            if let active = input["active"]?.bool { after["isActive"] = .bool(active) }
            let recorded = MedicationChanges.withChanges(before: current, after: after, today: context.today)
            changed = recorded.keys.filter { recorded[$0] != current[$0] && $0 != "_changes" }.sorted()
            metadataFields["_customFields"] = .object(recorded)
        }
        guard !changed.isEmpty else { return "Nothing about \(medication.name) changed." }
        let previous = before.metadata["_customFields"]?.object ?? [:]
        let undo = UndoAction.restoreFields(id: entryID, fields: Dictionary(uniqueKeysWithValues: (changed + ["_changes"]).map { ($0, previous[$0]) }))
        let writeResult = WriteResult(summary: "Updated \(medication.name) (\(changed.joined(separator: ", "))).", undo: undo)
        await context.didWrite(writeResult)
        return writeResult.summary
    }
}
