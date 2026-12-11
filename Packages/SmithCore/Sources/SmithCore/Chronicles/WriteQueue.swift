import Foundation

/// One write at a time per target. Chronicles keeps whichever save comes last, and most
/// writes read the record fresh, change it and save it whole: two of those on the same
/// record at once (a tick on Today while a tool edits the same list) would each start from
/// the same copy, and the second save would quietly drop the first one's change.
///
/// Every read-change-save on one target (an entry by id, the habit log, a day's doses, a
/// bill) runs inside `run(_:_:)` with that target's key, so they take turns in the order
/// they asked. Different keys never wait for each other. A key must not be asked for again
/// from inside its own turn (that turn would wait for itself).
public final class WriteQueue: Sendable {
    /// The queue every Chronicles write goes through (one account is unlocked at a time).
    public static let shared = WriteQueue()

    /// Whose turn it is, per key.
    private let turns = Turns()

    public init() {}

    /// The key for one entry's read-change-save.
    public static func entryKey(_ entryID: Int) -> String { "entry:\(entryID)" }
    /// The habit log: one setting holding every habit's history, saved whole.
    public static let habitLogKey = "habitLog"
    /// A day's dose records (read to find the one to change, then saved).
    public static func dosesKey(day: String) -> String { "doses:\(day)" }
    /// One bill's record (its payments are read, added to and saved whole).
    public static func billKey(_ billID: String) -> String { "bill:\(billID)" }
    /// Making the day's Priorities list when there isn't one yet.
    public static func prioritiesKey(day: String) -> String { "priorities:\(day)" }
    /// Making the day's Wins list when there isn't one yet.
    public static func winsKey(day: String) -> String { "wins:\(day)" }

    /// Runs `operation` in the key's turn: after every earlier write on the same key has
    /// finished, and before any later one starts. It runs where the caller runs (`isolation`),
    /// so what it touches stays there.
    public func run<Value>(_ key: String, isolation: isolated (any Actor)? = #isolation,
                                       _ operation: () async throws -> Value) async rethrows -> Value {
        await turns.begin(key)
        do {
            let value = try await operation()
            await turns.finish(key)
            return value
        } catch {
            await turns.finish(key)
            throw error
        }
    }

    /// Whether some write holds this key now (for tests).
    public func isBusy(_ key: String) async -> Bool { await turns.isBusy(key) }
}

/// The turns themselves: which keys are taken, and who waits for each.
actor Turns {
    /// Keys whose turn is taken now.
    private var busyKeys: Set<String> = []
    /// Who is waiting for each busy key, first come first served.
    private var waitingTurns: [String: [CheckedContinuation<Void, Never>]] = [:]

    /// Waits for the key's turn, then holds it until `finish(_:)`.
    func begin(_ key: String) async {
        guard busyKeys.contains(key) else {
            busyKeys.insert(key)
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waitingTurns[key, default: []].append(continuation)
        }
        // The turn was handed over by `finish`: the key stays busy, now for this caller
    }

    /// Hands the key to the next one waiting, or frees it.
    func finish(_ key: String) {
        guard var waiting = waitingTurns[key], !waiting.isEmpty else {
            busyKeys.remove(key)
            waitingTurns[key] = nil
            return
        }
        let nextTurn = waiting.removeFirst()
        waitingTurns[key] = waiting.isEmpty ? nil : waiting
        nextTurn.resume()
    }

    func isBusy(_ key: String) -> Bool { busyKeys.contains(key) }

}
