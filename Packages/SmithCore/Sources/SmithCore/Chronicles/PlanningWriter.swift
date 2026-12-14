import Foundation

// Saving the vision and areas: Chronicles' sealed `goalCategories` setting, read fresh, changed
// and sealed again in its own turn, so two changes never start from the same copy. Chronicles
// keeps the version each save replaces, for them to put back from its list of the AI app's changes.

extension WriteQueue {
    /// The vision and areas: one setting, saved whole.
    public static let goalCategoriesKey = "goalCategories"
}

extension ChroniclesWriter {
    static let goalCategoriesSetting = "goalCategories"

    /// The vision and areas changed by `change`, from a fresh read. Refused when the vision is
    /// kept from AI (or the choices can't be opened), when the setting is there and won't open,
    /// and when it was seen before (`expected`) but Chronicles didn't send it now: saving then
    /// would replace their areas with nothing. `change` returning nil saves nothing.
    public func updateGoalCategories(expected: Bool, _ change: @Sendable (JSONValue) -> JSONValue?) async throws {
        try await WriteQueue.shared.run(WriteQueue.goalCategoriesKey) {
            let opened = try await client.openedSettings(session)
            let privacyUnreadable = opened.unreadableKeys.contains(ChroniclesClient.sealedPrivacyKey)
            if privacyUnreadable || ChroniclesLiveSync.keptFromAI(opened.values).features.contains("vision") {
                throw ChroniclesError.refused("Your vision is kept from AI in Chronicles, so it can only be changed there.")
            }
            if opened.unreadableKeys.contains(Self.goalCategoriesSetting) {
                throw ChroniclesError.refused("Your areas couldn’t be opened, so nothing was changed.")
            }
            let current = opened.values[Self.goalCategoriesSetting]
            if current == nil, expected {
                throw ChroniclesError.refused("Chronicles didn’t send your areas, so nothing was changed.")
            }
            guard let changed = change(current ?? .object(["added": [], "hidden": []])), changed != current else { return }
            let sealed = try ChroniclesCrypto.sealSetting(key: Self.goalCategoriesSetting, value: changed, masterKey: session.key)
            try await client.call("PUT", "/api/settings", ["key": .string(Self.goalCategoriesSetting), "value": sealed], session)
        }
    }

    /// A goal, milestone or task changed: only the fields given (Chronicles' names), on a fresh
    /// read. A task's go through Chronicles' task editor rules (its deadline moves with its day, a
    /// time needs a day); a goal's or milestone's name is kept in `titleKey`.
    public func editPlanEntry(id: Int, fields: [String: JSONValue], isTask: Bool, titleKey: String, today: String) async throws {
        _ = try await updateEntry(id: id) { content, metadata in
            if isTask {
                ChroniclesShapes.editTask(&content, &metadata, fields, today: today)
            } else {
                PlanningEdits.edit(&content, &metadata, fields, titleKey: titleKey)
            }
        }
    }
}
