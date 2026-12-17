import Foundation

/// Apple Health's figures written into Chronicles (the rules are `AppleHealthSync`'s).
extension ChroniclesWriter {
    private struct NothingToChange: Error {}

    /// A day's sleep, water and steps put into its wellness check-in (made the way Chronicles makes
    /// one when there isn't one). Read fresh first, so a value they changed a moment ago stands.
    /// True when anything was written.
    public func bringInAppleHealth(_ figures: AppleHealthSync.DayFigures, checkInID: Int?, topicID: Int?) async throws -> Bool {
        if let checkInID {
            do {
                _ = try await updateEntry(id: checkInID) { _, metadataFields in
                    let customFields = metadataFields["_customFields"]?.object ?? [:]
                    guard let change = AppleHealthSync.checkInChange(current: customFields, lastBroughtIn: metadataFields["_appleHealth"]?.object ?? [:],
                                                                     figures: figures) else { throw NothingToChange() }
                    metadataFields["_customFields"] = .object(customFields.merging(change.set) { _, new in new })
                    metadataFields["_appleHealth"] = .object(change.broughtIn)
                }
                return true
            } catch is NothingToChange {
                return false
            }
        }
        guard let change = AppleHealthSync.checkInChange(current: [:], lastBroughtIn: [:], figures: figures), !change.set.isEmpty else { return false }
        var customFields: [String: JSONValue] = ["date": .string(figures.day), "waterGlasses": 0, "waterGoal": 8, "moodScore": 0,
                                                 "sleepHours": 0, "sleepQuality": 0, "periodToday": false, "flowIntensity": ""]
        customFields.merge(change.set) { _, new in new }
        var metadataFields: [String: JSONValue] = ["_widgetType": "wellness-checkin", "_customFields": .object(customFields),
                                                   "_appleHealth": .object(change.broughtIn)]
        if let topicID { metadataFields["_taxonomyId"] = .number(Double(topicID)) }
        _ = try await createEntry(content: "", metadata: .object(metadataFields))
        return true
    }

    /// One check-in a day again: the fields brought over to the one kept, then Smith's extra ones removed.
    public func mergeCheckIns(_ merge: AppleHealthSync.CheckInMerge) async throws {
        if !merge.set.isEmpty || !merge.broughtIn.isEmpty {
            _ = try await updateEntry(id: merge.keep) { _, metadataFields in
                let customFields = metadataFields["_customFields"]?.object ?? [:]
                metadataFields["_customFields"] = .object(customFields.merging(merge.set) { current, new in AppleHealthSync.isEmpty(current) ? new : current })
                if !merge.broughtIn.isEmpty { metadataFields["_appleHealth"] = .object(merge.broughtIn) }
            }
        }
        for id in merge.remove { _ = try await deleteEntry(id: id) }
    }
}
