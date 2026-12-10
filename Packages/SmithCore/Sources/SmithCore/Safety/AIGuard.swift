import Foundation
import Synchronization

/// Every AI request passes through here, whichever transport sends it (Anthropic,
/// Bedrock, OpenAI or Gemini; see GuardedStream):
/// - it carries an anonymized user id (`metadata.user_id`), so a person who
///   misuses the AI can be told apart without suspending the whole API key;
/// - while AI is paused or turned off for this person, nothing is sent;
/// - a safety refusal (`stop_reason: "refusal"`) is reported once, so repeated
///   refusals warn, pause and finally turn AI off (the 5 / 10 / 20 ladder).
public final class AIGuard: Sendable {
    public static let shared = AIGuard()

    private struct State {
        var userID: String?
        var unavailable: String?
        var unavailableUntil: Date?
        var onRefusal: (@Sendable () -> Void)?
    }
    private let state = Mutex(State())

    public init() {}

    /// The anonymized id sent as `metadata.user_id`: from Chronicles when signed
    /// in (the same id Chronicles uses), else a random id made on this device.
    public var userID: String? {
        get { state.withLock { $0.userID } }
        set { state.withLock { $0.userID = newValue } }
    }

    /// Set while AI is paused or turned off; requests fail with this message instead of being sent.
    /// A pause given an end (`setUnavailable(_:until:)`) is over once that time has passed.
    public var unavailable: String? {
        get { unavailable(now: Date()) }
        set { setUnavailable(newValue) }
    }

    /// `until`: when the reason stops applying by itself (a pause's end). nil = until changed.
    public func setUnavailable(_ reason: String?, until: Date? = nil) {
        state.withLock { $0.unavailable = reason; $0.unavailableUntil = reason == nil ? nil : until }
    }

    public func unavailable(now: Date) -> String? {
        state.withLock { lockedState in
            if let until = lockedState.unavailableUntil, until <= now { lockedState.unavailable = nil; lockedState.unavailableUntil = nil }
            return lockedState.unavailable
        }
    }

    public func setOnRefusal(_ handler: (@Sendable () -> Void)?) { state.withLock { $0.onRefusal = handler } }

    func reportRefusal() {
        let handler = state.withLock { $0.onRefusal }
        handler?()
    }
}

/// Where a person stands after safety refusals. Mirrors Chronicles' server
/// (GET /api/ai-chat → enforcement), which counts refusals from both apps.
public struct AIEnforcement: Codable, Equatable, Sendable {
    public enum Level: String, Codable, Sendable { case ok, warned, paused, blocked }
    public var level: Level
    public var pausedUntil: Date?
    public var refusals24h: Int
    public var refusals30d: Int

    public init(level: Level = .ok, pausedUntil: Date? = nil, refusals24h: Int = 0, refusals30d: Int = 0) {
        self.level = level; self.pausedUntil = pausedUntil; self.refusals24h = refusals24h; self.refusals30d = refusals30d
    }

    public static let warnAt = 5, pauseAt = 10, blockAt = 20

    /// What the person is told, or nil when everything is fine.
    public func message(now: Date = Date()) -> String? {
        switch level {
        case .ok: return nil
        case .warned:
            return "Some recent requests were declined by the AI. Repeated declined requests pause Smith’s AI for a day."
        case .paused:
            let until = pausedUntil.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "tomorrow"
            return "Smith’s AI is paused until \(until) after repeated declined requests."
        case .blocked:
            return "Smith’s AI is turned off for this account after repeated declined requests."
        }
    }

    /// True while nothing may be sent.
    public func stopsRequests(now: Date = Date()) -> Bool {
        level == .blocked || (level == .paused && (pausedUntil ?? .distantFuture) > now)
    }
}

/// The same ladder, kept on this device when Smith isn't signed in to Chronicles.
/// Only times are stored, never what was asked.
public struct LocalRefusalLog: Codable, Equatable, Sendable {
    public var times: [Date] = []
    public var pausedUntil: Date?
    public var blocked = false
    public init() {}

    public mutating func record(at now: Date = Date()) -> AIEnforcement {
        times.append(now)
        times.removeAll { now.timeIntervalSince($0) > 30 * 86_400 }
        let refusalsInDay = times.filter { now.timeIntervalSince($0) <= 86_400 }.count
        if times.count >= AIEnforcement.blockAt { blocked = true }
        else if refusalsInDay >= AIEnforcement.pauseAt { pausedUntil = now.addingTimeInterval(86_400) }
        return status(now: now)
    }

    public func status(now: Date = Date()) -> AIEnforcement {
        let refusalsInDay = times.filter { now.timeIntervalSince($0) <= 86_400 }.count
        let refusalsInMonth = times.filter { now.timeIntervalSince($0) <= 30 * 86_400 }.count
        if blocked { return AIEnforcement(level: .blocked, refusals24h: refusalsInDay, refusals30d: refusalsInMonth) }
        if let pauseEnd = pausedUntil, pauseEnd > now { return AIEnforcement(level: .paused, pausedUntil: pauseEnd, refusals24h: refusalsInDay, refusals30d: refusalsInMonth) }
        if refusalsInDay >= AIEnforcement.warnAt { return AIEnforcement(level: .warned, refusals24h: refusalsInDay, refusals30d: refusalsInMonth) }
        return AIEnforcement(refusals24h: refusalsInDay, refusals30d: refusalsInMonth)
    }
}
