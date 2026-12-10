import Foundation

/// Optional provenance. Missing fields in existing encrypted records remain unknown.
public struct MemoryMetadata: Codable, Equatable, Sendable {
    public enum Subject: String, Codable, Sendable { case user, companion, shared, topic }
    public enum Evidence: String, Codable, Sendable { case explicit, observed, inferred, reflection }
    public enum State: String, Codable, Sendable { case active, historical, superseded, unresolved }
    public enum Significance: String, Codable, Sendable { case ordinary, meaningful }
    public var subject: Subject?
    public var kinds: [String]?
    public var evidence: Evidence?
    public var sourceReferences: [String]?
    public var occurredAt: Date?
    public var significance: Significance?
    public var state: State?
    public var relatedIDs: [UUID]?
    public var supersedesID: UUID?
    /// Memories merged into this one as duplicates (by memory upkeep). Their deletion isn't a
    /// correction: what they said lives on here.
    public var mergedIDs: [UUID]?
    public init() {}
    // "sourceRefs" is the key already saved in encrypted records; keep it
    enum CodingKeys: String, CodingKey {
        case subject, kinds, evidence, sourceReferences = "sourceRefs", occurredAt, significance, state, relatedIDs, supersedesID, mergedIDs
    }
}

public struct MemoryRevision: Codable, Equatable, Sendable {
    public let text: String
    public let metadata: MemoryMetadata?
    public let recordedAt: Date
    public let revisedAt: Date
}
