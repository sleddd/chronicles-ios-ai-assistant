import Foundation

/// Where an event came from: a message from the person, or the companion's own reply.
public enum EventSource: String, Codable, Sendable {
    case personMessage
    case ownReply
}

/// One remembered event: the companion's memory of what happened and how it landed.
public struct LedgerEntry: Codable, Sendable, Equatable {
    public var eventNumber: Int
    public var date: Date
    public var from: EventSource
    public var appraisal: Appraisal

    public init(eventNumber: Int, date: Date, from: EventSource, appraisal: Appraisal) {
        self.eventNumber = eventNumber
        self.date = date
        self.from = from
        self.appraisal = appraisal
    }
}

/// Sam's inner state, ported from Oread story/engineState.js plus the mood Oread kept on the
/// personality. One state for Sam across every conversation (it is meant to be sealed in the
/// vault later), so there is no per-chat split.
public struct CompanionEngineState: Codable, Sendable, Equatable {
    /// A companion is fond of the person they talk with.
    public static let defaultRegard = 1.0

    public var mood: Mood
    /// 0…2, carried from event to event.
    public var stress: Double
    public var lastAppraisal: Appraisal?
    public var hurt: LingeringHurt?
    /// The most recent events, oldest first, capped at the tuning's ledger limit.
    public var ledger: [LedgerEntry]
    /// How many events have been played: each message from the person and each of Sam's own
    /// replies counts once (Oread's scene counter).
    public var eventCount: Int
    /// How Sam feels about the person, from despising (−2) to in love (+2). Stored, so it can
    /// evolve later; nothing moves it yet.
    public var regard: Double
    /// Total drift per trait so far. Stays empty while trait drift is switched off.
    public var traitDrift: [PersonalityAxis: Double]
    /// How the person seems, from their messages so far (nil before their first is read).
    public var personMood: PersonMood?

    public init(
        mood: Mood,
        stress: Double = 0,
        lastAppraisal: Appraisal? = nil,
        hurt: LingeringHurt? = nil,
        ledger: [LedgerEntry] = [],
        eventCount: Int = 0,
        regard: Double = CompanionEngineState.defaultRegard,
        traitDrift: [PersonalityAxis: Double] = [:],
        personMood: PersonMood? = nil
    ) {
        self.mood = mood
        self.stress = stress
        self.lastAppraisal = lastAppraisal
        self.hurt = hurt
        self.ledger = ledger
        self.eventCount = eventCount
        self.regard = regard
        self.traitDrift = traitDrift
        self.personMood = personMood
    }

    /// Fills gaps in state saved by older versions, as Oread's normalizeEngineState does.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            mood: try container.decodeIfPresent(Mood.self, forKey: .mood) ?? .neutral,
            stress: try container.decodeIfPresent(Double.self, forKey: .stress) ?? 0,
            lastAppraisal: try container.decodeIfPresent(Appraisal.self, forKey: .lastAppraisal),
            hurt: try container.decodeIfPresent(LingeringHurt.self, forKey: .hurt),
            ledger: try container.decodeIfPresent([LedgerEntry].self, forKey: .ledger) ?? [],
            eventCount: try container.decodeIfPresent(Int.self, forKey: .eventCount) ?? 0,
            regard: try container.decodeIfPresent(Double.self, forKey: .regard) ?? Self.defaultRegard,
            traitDrift: try container.decodeIfPresent([PersonalityAxis: Double].self, forKey: .traitDrift) ?? [:],
            personMood: try container.decodeIfPresent(PersonMood.self, forKey: .personMood)
        )
    }

    /// Adds an entry and keeps only the most recent `limit`.
    public static func appending(_ entry: LedgerEntry, to ledger: [LedgerEntry], limit: Int) -> [LedgerEntry] {
        Array((ledger + [entry]).suffix(max(0, limit)))
    }

    /// Adds one event's drift to the running totals.
    public static func addingDrift(_ changes: [PersonalityAxis: Double], to totals: [PersonalityAxis: Double]) -> [PersonalityAxis: Double] {
        var nextTotals = totals
        for (axis, change) in changes {
            nextTotals[axis] = roundedTo(3, (nextTotals[axis] ?? 0) + change)
        }
        return nextTotals
    }
}
