import SwiftUI
import SmithCore

/// Settings → what the companion knows about them, to change in place (subjects to pick or let go,
/// their own words), and getting set up again (the questions, the voice and the look).

struct SettingsCompanionCard: View {
    @Environment(AppModel.self) private var app
    @State private var showsQuestionnaire = false

    var body: some View {
        let store = app.store
        let name = store.settings.name
        GlassCard(title: "What \(name) knows about you") {
            if store.companionIdentityUnreadable {
                Caption("What you told \(name) won't open on this device. Going through it again puts it back.",
                        size: 12, color: Theme.amber)
            } else {
                // Pick or let go of subjects, and write your own: kept as you go
                AboutYouEditor()
            }
            ActionChip(title: store.questionnaireAnswers == nil ? "Go through getting set up" : "Go through it again",
                       systemImage: "list.bullet.rectangle") { showsQuestionnaire = true }
            Caption("\(name)'s own interests, likes and dislikes are \(name)'s to form in your conversations.", size: 10, color: Theme.faint)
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
