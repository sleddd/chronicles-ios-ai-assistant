import SwiftUI
import SmithCore

/// A box that is ticked on the screen at once and saved in Chronicles after. Each tap is
/// its own attempt: if the save fails, the tick goes back only when no newer tap has
/// changed it since.
struct PendingTicks<Value: Equatable> {
    private var shown: [String: (value: Value, attempt: Int)] = [:]
    private var attempts = 0

    subscript(key: String) -> Value? { shown[key]?.value }

    /// Shows the new value; returns this attempt's number for `failed`.
    mutating func set(_ key: String, to value: Value) -> Int {
        attempts += 1
        shown[key] = (value, attempts)
        return attempts
    }

    /// The save didn't go through: back to what Chronicles has, unless tapped again since.
    mutating func failed(_ key: String, attempt: Int) {
        if shown[key]?.attempt == attempt { shown[key] = nil }
    }

    /// Fresh from Chronicles: what it says now wins.
    mutating func clear() { shown = [:] }
}
