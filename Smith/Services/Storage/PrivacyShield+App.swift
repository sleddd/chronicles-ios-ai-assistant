import Foundation
import SmithCore

extension AppModel {
    /// Tells the privacy shield whom and what to look for in everything sent to an AI provider:
    /// their name and the people in their memory and calendar; and what to leave as it is: the
    /// companion's name, their medications, allergies, habits and topics (not anyone's personal
    /// information, and needed as written).
    func updatePrivacyShield() {
        let snapshot = store.snapshot
        let peopleNotes = store.aboutYou.facts.filter { $0.category == .people }.map(\.text)
        var people = [snapshot?.displayName].compactMap { $0 }
        people += PrivacyShield.names(in: peopleNotes)
        var keep = [CompanionName.resolved(store.settings.name), store.settings.name]
        keep += snapshot?.medications.map(\.name) ?? []
        keep += snapshot?.allergies ?? []
        keep += snapshot?.habits.map(\.name) ?? []
        keep += snapshot?.topics.values.map { $0 } ?? []
        PrivacyShield.shared.update(people: people, keep: keep)
    }
}
