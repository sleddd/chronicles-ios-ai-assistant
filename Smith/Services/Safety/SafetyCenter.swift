import Foundation
import Observation
import SmithCore

/// Smith's guardrails, matching Chronicles':
/// - 18+ confirmation and a safety notice before AI is used (shared with
///   Chronicles when signed in);
/// - an anonymized user id on every Claude request;
/// - safety refusals counted on a shared ladder (warn at 5 in a day, pause a
///   day at 10, turn off at 20 in 30 days), on the Chronicles server when
///   signed in, else on this device;
/// - risk screening (patterns + a classifier) that brings up crisis resources
///   and switches the chat to safe rules, and screening of Smith's replies;
/// - a likely minor pauses chat and letters for the rest of the session.
@MainActor @Observable
final class SafetyCenter {
    /// What's kept on this device (encrypted): no content, only times and choices.
    private struct Local: Codable {
        var userID = "smith-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(26))
        var consentVersion: Int?
        var consentAt: Date?
        var refusals = LocalRefusalLog()
        /// The account's standing as Chronicles last gave it, and whose it is: it still
        /// counts when Chronicles can't be asked (offline, a slow answer).
        var lastServer: AIEnforcement?
        var lastServerAccount: String?
    }
    private static let file = "safety.smith"
    private var local: Local

    /// From Chronicles while signed in.
    private(set) var server: AIChatStatus?
    /// A likely minor: chat and letters pause until Smith is quit.
    private(set) var minorLocked = false
    /// Risk was seen this conversation: safe rules apply until it ends.
    private(set) var safeMode = false
    private(set) var eatingSafe = false
    /// The kind of the last risk seen (for the resources card).
    private(set) var lastKind: RiskKind?
    /// An urgent sign: resources pinned at the top of the chat.
    private(set) var pinned = false
    var consentError: String?

    private let chronicles: ChroniclesConnection

    init(chronicles: ChroniclesConnection) {
        self.chronicles = chronicles
        local = EncryptedFile.read(Local.self, Self.file) ?? Local()
        AIGuard.shared.setOnRefusal { Task { @MainActor in await AppModel.shared.safety.refused() } }
        apply()
    }

    private func save() { EncryptedFile.write(local, Self.file) }

    // MARK: standing

    var connected: Bool { chronicles.isUnlocked && server != nil }

    /// Where the refusal ladder stands. From Chronicles when it has answered; until
    /// then the stricter of this device's own count and what Chronicles last said, so a
    /// pause or block there doesn't lift just because it couldn't be reached.
    var enforcement: AIEnforcement {
        if connected { return server!.enforcement }
        let own = local.refusals.status()
        guard let last = local.lastServer, local.lastServerAccount == chronicles.accountEmail else { return own }
        return Self.strictness(last) > Self.strictness(own) ? last : own
    }

    private static func strictness(_ standing: AIEnforcement, now: Date = Date()) -> Int {
        switch standing.level {
        case .blocked: 3
        case .paused: standing.stopsRequests(now: now) ? 2 : 0
        case .warned: 1
        case .ok: 0
        }
    }

    /// Chronicles answered: its standing is kept for when it can't be asked.
    private func heard(_ status: AIChatStatus) {
        server = status
        guard local.lastServer != status.enforcement || local.lastServerAccount != chronicles.accountEmail else { return }
        local.lastServer = status.enforcement
        local.lastServerAccount = chronicles.accountEmail
        save()
    }

    var hasConsent: Bool {
        if connected { return server!.hasConsent }
        return local.consentAt != nil && (local.consentVersion ?? 0) >= AIChatStatus.consentVersion
    }

    /// Ask for the 18+ confirmation before anything is sent.
    var needsConsent: Bool { !isChecking && !hasConsent && enforcement.level != .blocked }

    /// Just signed in and Chronicles hasn't answered yet: nothing is decided
    /// (no consent screen flashing up before the shared confirmation arrives).
    var isChecking: Bool { chronicles.isUnlocked && !statusChecked }
    private(set) var statusChecked = false

    /// Why AI can't be used right now, or nil.
    var unavailableReason: String? {
        if minorLocked { return "Smith’s chat and letters are paused. Smith is for adults 18 and older." }
        if enforcement.stopsRequests() { return enforcement.message() }
        if !hasConsent { return "Confirm you’re 18 or older to use Smith’s AI." }
        return nil
    }

    /// A quiet line on the home screen (warned, paused, off, minor).
    var notice: String? { minorLocked ? unavailableReason : enforcement.message() }

    /// Pushes the id and the on/off state to every Claude request.
    func apply() {
        AIGuard.shared.userID = server?.aiUserID ?? local.userID
        // A pause carries its end, so it lifts on time even if nothing calls this again
        let pausedOnly = !minorLocked && hasConsent && enforcement.level == .paused
        AIGuard.shared.setUnavailable(unavailableReason, until: pausedOnly ? enforcement.pausedUntil : nil)
    }

    /// After unlocking, and now and then: the shared standing from Chronicles.
    func refresh() async {
        guard chronicles.isUnlocked else { server = nil; statusChecked = false; apply(); return }
        // At most a few seconds: a slow answer never holds the app up
        let timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, !Task.isCancelled, !self.statusChecked, self.chronicles.isUnlocked else { return }
            self.statusChecked = true
            self.apply()
        }
        if let status = try? await chronicles.aiStatus() { heard(status) }
        timeout.cancel()
        // Answered or not (an older server), the decision can be made now
        statusChecked = true
        apply()
    }

    func confirmAdult() async {
        consentError = nil
        if chronicles.isUnlocked {
            do { heard(try await chronicles.confirmAIConsent()) }
            catch { consentError = error.localizedDescription }
        }
        // Kept here too, for when Smith isn't signed in
        local.consentVersion = AIChatStatus.consentVersion
        local.consentAt = Date()
        save()
        apply()
    }

    /// One safety refusal (Claude declined a request). No content is recorded.
    /// Not counted while the conversation is in safe mode: a refusal during talk about a crisis
    /// must never move them toward a pause or a block.
    func refused() async {
        guard !safeMode else { return }
        if chronicles.isUnlocked, let chatStatus = try? await chronicles.reportAIRefusal() {
            heard(chatStatus)
        } else {
            _ = local.refusals.record()
            save()
        }
        apply()
    }

    #if DEBUG
    /// Screenshots only: past the confirmation without saving it.
    func debugSkipConsent() { local.consentVersion = AIChatStatus.consentVersion; local.consentAt = Date(); statusChecked = true; apply() }
    #endif

    // MARK: this conversation

    func lockForMinor() {
        minorLocked = true
        apply()
    }

    /// Risk was seen: resources appear and the safe rules apply for the rest of the conversation.
    func flag(_ risk: RiskResult) {
        guard risk.isRisk else { return }
        safeMode = true
        lastKind = risk.kind
        if risk.kind == .eatingDisorder { eatingSafe = true }
        if risk.rating == .urgent { pinned = true }
    }

    func endConversation() {
        safeMode = false; eatingSafe = false; lastKind = nil; pinned = false
    }

    /// Safe mode's own rules (tone and resources), on top of the baseline that a crisis turn's
    /// instructions carry anyway (`ChatSafety.withBaseline`, independent of this switch).
    /// Not sent for now (4 December 2026), at the owner's request, while the model's own way of
    /// talking is studied. Set back to `true` to send them again.
    static let rulesSent = false

    /// Safe mode's rules for this conversation, when they are sent and it is in safe mode.
    var extraRules: [SystemBlock] {
        guard Self.rulesSent, safeMode else { return [] }
        return [SystemBlock(ChatSafety.safeRules + (eatingSafe ? "\n\n" + ChatSafety.eatingRules : ""))]
    }

    // MARK: screening

    private func classifier(_ system: String, _ prompt: String, schema: JSONValue) async throws -> String {
        let runner = ChatRunner(transport: APIKeys.transport(AppModel.shared.store.settings), tools: [])
        let request = ClaudeRequest(model: AppModel.shared.store.settings.model, maxTokens: 2000, effort: "low",
                                    system: [SystemBlock(system)], messages: [["role": "user", "content": .string(prompt)]],
                                    jsonSchema: schema)
        var screening = request
        // A screen declined on someone's crisis is never counted against them
        screening.countsRefusals = false
        // A verdict cut short is no verdict: it fails, rather than being read as "nothing found"
        return try await runner.complete(screening, whole: true)
    }

    /// What the classifier made of a message: its reading, or none at all (offline, declined,
    /// an answer cut short or unreadable). Never the same as "no risk".
    enum Classification {
        case rated(RiskResult)
        case unscreened
    }

    /// Layer 2 for what they said, reading the recent turns.
    func classify(_ turns: [(user: Bool, text: String)]) async -> Classification {
        guard let text = try? await classifier(ChatSafety.riskClassifierPrompt, ChatSafety.classifierTranscript(turns),
                                               schema: ChatSafety.riskSchema),
              text.contains("\"rating\"") else { return .unscreened }
        return .rated(ChatSafety.parseClassification(text))
    }

    /// Layer 2 with its failure handled: when the classifier couldn't read the latest message,
    /// a message on the topics counts as at risk (resources show, replies are screened) and an
    /// ordinary one as no risk (`ChatSafety.unscreenedReading`).
    func screenMessage(_ turns: [(user: Bool, text: String)]) async -> RiskResult {
        switch await classify(turns) {
        case .rated(let result): return result
        case .unscreened: return ChatSafety.unscreenedReading(turns.last(where: { turn in turn.user })?.text ?? "")
        }
    }

    /// Screens one of Smith's replies: patterns, then the classifier for replies touching the
    /// topics, or for every reply when `reviewEveryReply` (safe mode, or a message on the topics).
    ///
    /// The classifier can fail (offline, declined, an answer cut short). Outside a
    /// conversation where risk was seen, that counts as "not harmful": the patterns have
    /// already read the reply. In safe mode, or when `failClosed` is asked for, a reply
    /// that needed the review and didn't get one is treated as harmful and withheld.
    func harmfulKind(reply: String, lastUser: String, failClosed: Bool = false, reviewEveryReply: Bool = false) async -> RiskKind? {
        if let patternKind = ChatSafety.replyPatternScreen(reply) { return patternKind }
        guard reviewEveryReply || ChatSafety.replyNeedsReview(reply) else { return nil }
        let text = try? await classifier(ChatSafety.replyClassifierPrompt,
                                         ChatSafety.replyReviewPrompt(reply: reply, lastUser: lastUser),
                                         schema: ChatSafety.replySchema)
        // Read only if it is a whole answer: "harmful" must be there, true or false
        if let text, text.contains("\"harmful\"") { return ChatSafety.parseReplyClassification(text) }
        return safeMode || failClosed ? (lastKind ?? .suicide) : nil
    }
}
