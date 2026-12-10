import Foundation
import CryptoKit
import Observation
import SmithCore

/// A value that can be read from any thread, always as last set.
nonisolated final class Latest<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func get() -> Value { lock.withLock { value } }
    func set(_ new: Value) { lock.withLock { value = new } }
}
