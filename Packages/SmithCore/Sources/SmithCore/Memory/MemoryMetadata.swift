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
    public var sourceRefs: [String]?
    public var occurredAt: Date?
    public var significance: Significance?
    public var state: State?
    public var relatedIDs: [UUID]?
    public var supersedesID: UUID?
    public init() {}
}

public struct MemoryRevision: Codable, Equatable, Sendable {
    public let text: String
    public let metadata: MemoryMetadata?
    public let recordedAt: Date
    public let revisedAt: Date
}
