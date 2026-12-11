import Foundation

extension Int {
    /// The nearest whole number to `value`; nil when it is not finite ("nan", "inf", "1e400")
    /// or past what an Int holds. `Int(_:)` on such a Double stops the app; this never does.
    init?(safelyRounding value: Double) {
        guard value.isFinite else { return nil }
        guard let whole = Int(exactly: value.rounded()) else { return nil }
        self = whole
    }
}

/// Numbers typed into entry fields, made safe to count with.
enum SafeNumber {
    /// The largest size a number from an entry field is taken at. Far past any real calorie
    /// count, minute or severity, and small enough that sums of thousands of them stay finite
    /// and fit an Int.
    static let largestFieldMagnitude = 1_000_000_000.0

    /// `value` held within ±`largestFieldMagnitude`; nil when it is not a finite number.
    static func clamped(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        return Swift.min(largestFieldMagnitude, Swift.max(-largestFieldMagnitude, value))
    }

    /// A number as typed: "1,250" (a comma before exactly three digits groups thousands) is
    /// 1250, "1,5" (a decimal comma) is 1.5. Not finite ("nan", "inf", "1e400"): nil.
    static func parse(_ typed: String) -> Double? {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        let thousandsGrouped = trimmed.range(of: #"^[-+]?\d{1,3}(,\d{3})+(\.\d+)?$"#, options: .regularExpression) != nil
        let normalized = thousandsGrouped ? trimmed.replacingOccurrences(of: ",", with: "")
                                          : trimmed.replacingOccurrences(of: ",", with: ".")
        return Double(normalized).flatMap(clamped)
    }
}
