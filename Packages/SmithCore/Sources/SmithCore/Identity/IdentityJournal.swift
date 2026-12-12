import Foundation

/// The companion's identity memory (phase 7): where its interests came up, what it discovered or
/// came to think, and how its identity has developed. Evidence for reflection (phase 8) and an
/// autobiography: not only what happened, but how its perspectives developed. Sealed in the vault
/// with the identity.
public struct IdentityJournal: Codable, Sendable, Equatable {
    /// Most encounters kept; older ones fold away (reflection reads recent evidence).
    public static let encounterLimit = 400
    /// Most developments kept.
    public static let developmentLimit = 300

    /// How many recently offered pursuits are remembered, so the next conversation offers a
    /// different one.
    public static let recentPursuitLimit = 3

    public var encounters: [IdentityEncounter]
    public var developments: [IdentityDevelopment]
    /// When reflection last ran, and when it last changed something (changes are rate-limited).
    public var lastReflection: Date?
    public var lastChange: Date?
    /// The pursuits offered to recent conversations, oldest first (phase 6 rotation).
    public var recentPursuits: [String]

    public init(encounters: [IdentityEncounter] = [], developments: [IdentityDevelopment] = [],
                lastReflection: Date? = nil, lastChange: Date? = nil, recentPursuits: [String] = []) {
        self.encounters = encounters
        self.developments = developments
        self.lastReflection = lastReflection
        self.lastChange = lastChange
        self.recentPursuits = recentPursuits
    }

    enum CodingKeys: String, CodingKey {
        case encounters, developments, lastReflection, lastChange, recentPursuits
    }

    /// Every field may be missing, so a journal saved by an older version still opens.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            encounters: try container.decodeIfPresent([IdentityEncounter].self, forKey: .encounters) ?? [],
            developments: try container.decodeIfPresent([IdentityDevelopment].self, forKey: .developments) ?? [],
            lastReflection: try container.decodeIfPresent(Date.self, forKey: .lastReflection),
            lastChange: try container.decodeIfPresent(Date.self, forKey: .lastChange),
            recentPursuits: try container.decodeIfPresent([String].self, forKey: .recentPursuits) ?? []
        )
    }
}

/// One interest coming up in one conversation (an interest id from the identity taxonomy).
public struct IdentityEncounter: Codable, Sendable, Equatable {
    public var interestID: String
    public var conversationID: UUID
    public var date: Date
    /// True when the person raised it; false when the companion did.
    public var raisedByPerson: Bool

    public init(interestID: String, conversationID: UUID, date: Date, raisedByPerson: Bool) {
        self.interestID = interestID
        self.conversationID = conversationID
        self.date = date
        self.raisedByPerson = raisedByPerson
    }
}

/// Something in the companion's development: a discovery or a view it noted (phase 7), or a change
/// reflection made to its identity (phase 8), with the evidence for it.
public struct IdentityDevelopment: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// Something it found out or found striking.
        case discovery
        /// A view it came to hold, or changed.
        case view
        /// Reflection: an interest became its own.
        case newInterest
        /// Reflection: a question it now keeps coming back to.
        case newPursuit
        /// Reflection: a taste it came to hold.
        case newTaste
    }

    public var id: UUID
    public var date: Date
    public var kind: Kind
    /// In plain words, e.g. "Took up bird migration after it kept coming up".
    public var text: String
    /// Interest ids it concerns.
    public var relatedInterestIDs: [String]
    /// Why: the evidence behind it ("came up in 4 conversations over 12 days; 2 discoveries").
    public var evidence: String

    public init(id: UUID = UUID(), date: Date, kind: Kind, text: String, relatedInterestIDs: [String], evidence: String) {
        self.id = id
        self.date = date
        self.kind = kind
        self.text = text
        self.relatedInterestIDs = relatedInterestIDs
        self.evidence = evidence
    }
}
