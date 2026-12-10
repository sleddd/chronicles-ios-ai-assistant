import Foundation

/// Taking a dose of something with vitamins or minerals adds a row to that
/// day's Meals log (meal type "medication"), so Chronicles' nutrient totals
/// include it — a port of Chronicles' utils/medNutrients.ts and
/// hooks/useDoseToMeals.ts. Nutrients come from values typed on the medication,
/// or from its name and dosage ("Vitamin D3" + "1,000 IU" → 25 mcg vitamin D).
/// Smith doesn't ask the AI here (Chronicles caches that answer on the
/// medication, and Smith never edits a medication).
public enum MedNutrients {
    public static let keys = ["iron", "vitaminD", "vitaminB12", "vitaminC"]

    static let patterns: [(String, String)] = [
        ("vitaminD", #"\bvit(?:amin)?\.?\s*d\s*[23]?\b|\bd3\b|\bd2\b|cholecalciferol|ergocalciferol"#),
        ("vitaminB12", #"\bb[-\s]?12\b|cobalamin"#),
        ("vitaminC", #"\bvit(?:amin)?\.?\s*c\b|ascorbic"#),
        ("iron", #"\biron\b|ferrous|ferric"#),
    ]
    static let amount = #"(\d+(?:\.\d+)?)\s*(iu|mcg|µg|ug|mg|g)\b"#

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    static func convertedAmount(_ key: String, _ quantity: Double, _ unit: String) -> Double? {
        let normalizedUnit = unit == "µg" || unit == "ug" ? "mcg" : unit
        switch key {
        case "vitaminD": return normalizedUnit == "iu" ? quantity / 40 : normalizedUnit == "mcg" ? quantity : normalizedUnit == "mg" ? quantity * 1000 : nil
        case "vitaminB12": return normalizedUnit == "mcg" ? quantity : normalizedUnit == "mg" ? quantity * 1000 : nil
        case "vitaminC", "iron": return normalizedUnit == "mg" ? quantity : normalizedUnit == "g" ? quantity * 1000 : normalizedUnit == "mcg" ? quantity / 1000 : nil
        default: return nil
        }
    }

    static func noThousands(_ text: String) -> String {
        text.replacingOccurrences(of: #"(\d),(\d{3})\b"#, with: "$1$2", options: .regularExpression)
    }

    /// A single-nutrient supplement read from its name and dosage; multivitamins and anything ambiguous → [:].
    public static func parse(name: String, dosage: String) -> [String: Double] {
        let text = noThousands("\(name) \(dosage)".lowercased())
        if matches(text, "multi|complex|prenatal") { return [:] }
        let found = patterns.filter { matches(text, $0.1) }.map(\.0)
        guard found.count == 1 else { return [:] }
        func firstAmount(_ dosageText: String) -> (Double, String)? {
            guard let amountRange = dosageText.range(of: amount, options: .regularExpression) else { return nil }
            let amountText = String(dosageText[amountRange])
            guard let numberRange = amountText.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression), let quantity = Double(amountText[numberRange]) else { return nil }
            let unit = amountText[numberRange.upperBound...].trimmingCharacters(in: .whitespaces)
            return (quantity, unit)
        }
        guard let (quantity, unit) = firstAmount(noThousands(dosage.lowercased())) ?? firstAmount(text),
              let amountInUnit = convertedAmount(found[0], quantity, unit), amountInUnit.isFinite, amountInUnit > 0 else { return [:] }
        return [found[0]: (amountInUnit * 100).rounded() / 100]
    }

    /// Values typed on the medication entry (blank fields ignored).
    public static func stored(_ customFields: JSONValue) -> [String: Double] {
        var typedValues: [String: Double] = [:]
        for key in keys {
            if let typedAmount = customFields[key]?.double ?? customFields[key]?.string.flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) }), typedAmount >= 0 { typedValues[key] = typedAmount }
        }
        return typedValues
    }

    /// What one dose adds: typed values (unless an AI answer is stale), else the name and dosage.
    public static func forDose(medicationFields: JSONValue, name: String) -> [String: Double] {
        let dosage = medicationFields["dosage"]?.string ?? ""
        let basis = "\(name)|\(dosage)".lowercased()
        let stored = stored(medicationFields)
        let aiStale = medicationFields["doseNutrientSource"]?.string == "ai" && medicationFields["doseNutrientBasis"]?.string != basis
        if !stored.isEmpty && !aiStale { return stored }
        return parse(name: name, dosage: dosage)
    }

    public static func hasAny(_ nutrients: [String: Double]) -> Bool { nutrients.values.contains { $0 > 0 } }

    /// Ties a Meals row to one taken dose (Chronicles' doseLinkKey).
    public static func linkKey(medicationID: Int, date: String, time: String) -> String {
        "\(medicationID)|\(date)|\(time.prefix(5))"
    }

    /// The Meals row for a taken dose, as Chronicles' dashboard saves it.
    public static func mealRow(name: String, dosage: String, values: [String: Double], date: String, time: String,
                               topicID: Int, link: String, createdAt: String?) -> (content: String, metadata: JSONValue) {
        var customFields: [String: JSONValue] = [
            "mealDescription": .string(name), "mealType": "medication", "consumedDate": .string(date), "consumedTime": .string(time),
            "notes": .string(dosage.isEmpty ? "From your medication schedule" : "\(dosage) · from your medication schedule"),
        ]
        var source: [String: JSONValue] = [:]
        for key in keys {
            if let nutrientAmount = values[key] {
                customFields[key] = .string(Int(exactly: nutrientAmount).map { String($0) } ?? String(nutrientAmount))
                source[key] = "manual"
            } else {
                customFields[key] = ""
            }
        }
        customFields["nutrientSource"] = .object(source)
        var metadata: [String: JSONValue] = ["_taxonomyId": .number(Double(topicID)), "_doseLink": .string(link), "_customFields": .object(customFields)]
        if let createdAt { metadata["_createdAt"] = .string(createdAt) }
        return ("<p>\(ChroniclesShapes.escape(name))</p>", .object(metadata))
    }
}
