import Foundation

/// The account's AI standing from Chronicles (GET /api/ai-chat): the 18+
/// confirmation, whether AI is turned off, the anonymized user id shared by
/// both apps, and where the refusal ladder stands. Shared across Chronicles
/// and Smith, so a pause or block in one applies in both.
public struct AIChatStatus: Equatable, Sendable {
    public var consentAt: Date?
    public var consentVersion: Int?
    public var blocked: Bool
    public var aiUserID: String?
    public var enforcement: AIEnforcement

    /// The safety notice and 18+ confirmation version both apps ask for.
    public static let consentVersion = 1

    public init(consentAt: Date? = nil, consentVersion: Int? = nil, blocked: Bool = false, aiUserID: String? = nil,
                enforcement: AIEnforcement = AIEnforcement()) {
        self.consentAt = consentAt; self.consentVersion = consentVersion; self.blocked = blocked
        self.aiUserID = aiUserID; self.enforcement = enforcement
    }

    public var hasConsent: Bool { !blocked && consentAt != nil && (consentVersion ?? 0) >= Self.consentVersion }

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    public init(json: JSONValue) {
        let enforcementJSON = json["enforcement"]
        var level = AIEnforcement.Level(rawValue: enforcementJSON?["level"]?.string ?? "ok") ?? .ok
        let blocked = json["blocked"]?.bool ?? false
        if blocked { level = .blocked }
        self.init(consentAt: Self.date(json["consentAt"]?.string), consentVersion: json["consentVersion"]?.int, blocked: blocked,
                  aiUserID: json["aiUserId"]?.string,
                  enforcement: AIEnforcement(level: level, pausedUntil: Self.date(enforcementJSON?["pausedUntil"]?.string),
                                             refusals24h: enforcementJSON?["refusals24h"]?.int ?? 0, refusals30d: enforcementJSON?["refusals30d"]?.int ?? 0))
    }
}

extension ChroniclesClient {
    public func aiStatus(_ session: ChroniclesSession) async throws -> AIChatStatus {
        AIChatStatus(json: try await call("GET", "/api/ai-chat", nil, session).body)
    }

    /// Confirms 18+ and that the safety notice was read.
    public func confirmAIConsent(_ session: ChroniclesSession) async throws -> AIChatStatus {
        let body: JSONValue = ["version": .number(Double(AIChatStatus.consentVersion)), "ageConfirmed": true]
        return AIChatStatus(json: try await call("POST", "/api/ai-chat/consent", body, session).body)
    }

    /// One safety refusal (no content is sent), counted against the shared ladder.
    public func reportAIRefusal(_ session: ChroniclesSession) async throws -> AIChatStatus {
        AIChatStatus(json: try await call("POST", "/api/ai-chat/refusal", ["app": "smith"], session).body)
    }
}
