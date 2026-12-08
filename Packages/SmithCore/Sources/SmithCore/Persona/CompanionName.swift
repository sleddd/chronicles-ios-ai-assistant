import Foundation

/// The companion's name when they haven't chosen one. The app itself is still called Smith.
public enum CompanionName {
    public static let fallback = "Sam"

    /// `name` as they set it, or the fallback when it is blank.
    public static func resolved(_ name: String) -> String {
        let called = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return called.isEmpty ? fallback : called
    }
}
