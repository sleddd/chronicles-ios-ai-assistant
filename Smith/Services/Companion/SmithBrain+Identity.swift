import Foundation
import SmithCore

// The formed companion in conversation: the question it carries through each conversation, where
// its interests come up, what it notes, and how it develops (reflection).
extension SmithBrain {
    /// The tools in front of the model for one chat reply: the permanent ones, those used lately,
    /// and, with a formed companion, note_discovery (always offered: noting something it found out
    /// is the companion's own call, never something to look for first).
    func chatExposure(history: [JSONValue], webSearchPossible: Bool) -> ToolExposure {
        let exposure = ToolExposure.forTurn(history: history, webSearchPossible: webSearchPossible)
        if Self.toolsOn, store.companionIdentity != nil { exposure.add([Self.noteDiscoveryToolName]) }
        return exposure
    }

    static let noteDiscoveryToolName = "note_discovery"

    /// The note_discovery tool, with a formed companion (none without one).
    func identityTools() -> [LocalTool] {
        guard store.companionIdentity != nil else { return [] }
        return [NoteDiscoveryTool { [weak self] kind, text, interestIDs in
            await MainActor.run { self?.noteDevelopment(kind: kind, text: text, interestIDs: interestIDs) ?? false }
        }]
    }

    /// Who the companion is in this moment, for the current-moment block: its interests the message touches.
    func identityMomentText(message: String) -> String? {
        guard let identity = store.companionIdentity else { return nil }
        return IdentityContext.momentText(identity: identity, message: message)
    }

    /// The companion's interests that came up in some text of this conversation, in its journal.
    func recordIdentityEncounters(in text: String, raisedByPerson: Bool) {
        guard store.companionIdentity != nil, chronicles.isUnlocked else { return }
        let interestIDs = IdentityEncounters.detect(in: text)
        guard !interestIDs.isEmpty else { return }
        let journal = IdentityEncounters.recording(interestIDs, conversationID: conversationID, at: Date(),
                                                   raisedByPerson: raisedByPerson, in: store.identityJournal)
        store.updateIdentityJournal(journal)
    }

    /// Start over keeps nothing from the conversation: where interests came up in it goes too.
    func forgetIdentityEncounters(of conversation: UUID) {
        var journal = store.identityJournal
        journal.encounters.removeAll { encounter in encounter.conversationID == conversation }
        store.updateIdentityJournal(journal)
    }

    /// Something the companion found out, or a view it came to hold, noted with the tool.
    /// Returns whether it was kept.
    func noteDevelopment(kind: IdentityDevelopment.Kind, text: String, interestIDs: [String]) -> Bool {
        let noted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard store.companionIdentity != nil, chronicles.isUnlocked, !noted.isEmpty else { return false }
        let now = Date()
        let development = IdentityDevelopment(date: now, kind: kind, text: noted, relatedInterestIDs: interestIDs,
                                              evidence: "noted in conversation on \(Self.developmentDay(now))")
        store.updateIdentityJournal(IdentityEncounters.noting(development, in: store.identityJournal))
        return true
    }

    /// Reflection: what kept coming up, and what it noted, may become part of who the companion is.
    /// At the end of a conversation and at unlock; the result is kept when anything changed, and
    /// nothing is said about it in the chat (Settings shows how it has developed).
    func reflectOnIdentity() {
        // (At unlock this runs as the vault opens, before the connection counts as unlocked: the
        // companion is in memory only while the vault is open, so having one is the check)
        guard let identity = store.companionIdentity else { return }
        let reflection = IdentityReflection.reflect(identity: identity, journal: store.identityJournal, now: Date())
        store.updateDevelopedIdentity(reflection.identity, journal: reflection.journal)
    }

    /// A day in words, for a development's evidence ("11 December 2026").
    static func developmentDay(_ date: Date) -> String {
        developmentDayFormatter.string(from: date)
    }

    private static let developmentDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter
    }()
}
