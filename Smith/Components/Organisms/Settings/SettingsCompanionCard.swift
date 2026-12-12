import SwiftUI
import SmithCore

/// Settings → the companion formed from the questionnaire: a short picture of who it is, how it has
/// developed since, and the questionnaire again (filled in with the saved answers), to form a new one. The one there stays
/// until a new one is kept.
struct SettingsCompanionCard: View {
    @Environment(AppModel.self) private var app
    @State private var showsQuestionnaire = false

    var body: some View {
        let store = app.store
        let name = store.settings.name
        GlassCard(title: "Who \(name) is") {
            if store.companionIdentityUnreadable {
                Caption("The saved companion won't open on this device. Taking the questionnaire again forms a new one in its place.",
                        size: 12, color: Theme.amber)
            } else if let identity = store.companionIdentity {
                CompanionIdentitySummary(identity: identity, companionName: name)
                CompanionDevelopmentList(journal: store.identityJournal, companionName: name)
            } else {
                Caption("No companion has been formed yet. A few questions about the kind of companion you'd enjoy, and \(name) becomes someone who suits you.",
                        size: 12, color: Theme.dim)
            }
            ActionChip(title: store.questionnaireAnswers == nil ? "Take the questionnaire" : "Retake the questionnaire",
                       systemImage: "list.bullet.rectangle") { showsQuestionnaire = true }
            if store.questionnaireAnswers != nil {
                Caption("Your answers are filled in, ready to change. \(name) stays as it is unless you keep a new companion.", size: 10, color: Theme.faint)
            }
        }
        .sheet(isPresented: $showsQuestionnaire) {
            CompanionFormationSheet(companionName: name, initialAnswers: store.questionnaireAnswers ?? QuestionnaireAnswers(),
                                    leaveTitle: "Cancel") { outcome in
                app.finishCompanionFormation(outcome)
                showsQuestionnaire = false
            }
            .smithSheet()
            .environment(app)
        }
    }
}
