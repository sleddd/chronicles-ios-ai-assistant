import Foundation

/// Everything Apple Health has for a day, beyond the check-in's own sleep, water and steps: every
/// type they share, each as a label and its value with its unit ("Resting heart rate": "58 bpm",
/// "Headache": "logged 2 times"). Kept on the day's check-in (`_customFields.appleHealth`), with their
/// details (age, sex, blood type…) and Apple Health's medication list, so Sam, the health insights
/// and every device read the same, all of it.
public enum AppleHealthMetrics {
    /// The check-in fields that hold them.
    public static let field = "appleHealth"
    public static let profileField = "appleHealthProfile"
    public static let medicationsField = "appleHealthMedications"

    /// A day's figures from a check-in's fields.
    public static func values(_ customFields: JSONValue?) -> [String: String] {
        (customFields?[field]?.object ?? [:]).compactMapValues(\.string)
    }

    /// Details kept from Sam: never read, and never passed on if an older sync saved them.
    public static let withheld: Set<String> = ["Age", "Biological sex", "Blood type", "Skin type (Fitzpatrick)"]

    public static func profile(_ customFields: JSONValue?) -> [String: String] {
        (customFields?[profileField]?.object ?? [:]).compactMapValues(\.string).filter { !withheld.contains($0.key) }
    }

    public static func medications(_ customFields: JSONValue?) -> [String] {
        (customFields?[medicationsField]?.array ?? []).compactMap(\.string)
    }

    /// "Resting heart rate 58 bpm", by label.
    public static func phrases(_ values: [String: String]) -> [String] {
        values.keys.sorted().compactMap { label in values[label].map { "\(label) \($0)" } }
    }

    /// A number as it reads: whole when large, one or two decimals when small.
    public static func number(_ value: Double) -> String {
        let magnitude = abs(value)
        let decimals = magnitude >= 100 ? 0 : magnitude >= 10 ? 1 : 2
        var text = String(format: "%.\(decimals)f", value)
        if text.contains(".") { while text.hasSuffix("0") { text.removeLast() }; if text.hasSuffix(".") { text.removeLast() } }
        return text
    }

    /// HealthKit's unit as it reads.
    public static func unitName(_ unit: String) -> String {
        switch unit {
        case "count/min": "bpm"
        case "count": ""
        case "degC": "°C"
        case "degF": "°F"
        case "%": "%"
        default: unit
        }
    }
}
