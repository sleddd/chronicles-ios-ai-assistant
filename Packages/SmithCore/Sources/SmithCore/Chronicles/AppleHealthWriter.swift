import Foundation

/// Apple Health's figures written into Chronicles (the rules are `AppleHealthSync`'s).
extension ChroniclesWriter {
    private struct NothingToChange: Error {}

    /// A day's Apple Health record: made, or brought up to date when its figures changed (read fresh
    /// first). Never the wellness card. Returns its id.
    public func saveAppleHealthDay(_ fields: [String: JSONValue], recordID: Int?, topicID: Int?) async throws -> Int {
        let text = ChroniclesShapes.html(AppleHealthSync.dayRecordText(fields))
        if let recordID {
            do {
                _ = try await updateEntry(id: recordID) { content, metadataFields in
                    guard metadataFields["_customFields"]?.object != fields || content != text else { throw NothingToChange() }
                    metadataFields["_customFields"] = .object(fields)
                    content = text
                }
            } catch is NothingToChange {}
            return recordID
        }
        var metadataFields: [String: JSONValue] = ["_widgetType": .string(WellnessDay.appleHealthWidget), "_customFields": .object(fields)]
        if let topicID { metadataFields["_taxonomyId"] = .number(Double(topicID)) }
        return try await createEntry(content: text, metadata: .object(metadataFields))
    }

    /// A wellness card an earlier sync wrote on, put back as theirs (`AppleHealthSync.cardRepairs`).
    public func repairCheckIn(_ repair: AppleHealthSync.CardRepair) async throws {
        _ = try await updateEntry(id: repair.id) { _, metadataFields in
            var customFields = metadataFields["_customFields"]?.object ?? [:]
            for field in repair.clear { customFields[field] = nil }
            for (field, value) in repair.set { customFields[field] = value }
            metadataFields["_customFields"] = .object(customFields)
            metadataFields["_appleHealth"] = nil
        }
    }
}
