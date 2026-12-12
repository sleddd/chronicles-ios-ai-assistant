import SwiftUI
import SmithCore

/// What the companion knows about them, to change in place: the subjects they're interested in and
/// the ones they'd rather not talk about (pick or let go, and their own words for each), and what
/// they like and dislike. Every change is kept at once, and the companion knows it from the next reply.
struct AboutYouEditor: View {
    @Environment(AppModel.self) private var app
    @State private var answers = QuestionnaireAnswers()
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            subjectSection("Your interests", question: .subjects, placeholder: "Other interests, in your own words")
            subjectSection("Rather not talk about", question: .avoidedSubjects, placeholder: "Other subjects to leave alone, in your own words")
            section("You like") { WrittenAnswerField(placeholder: "A few things you like", text: written(.likes)) }
            section("You dislike") { WrittenAnswerField(placeholder: "A few things you dislike", text: written(.dislikes)) }
        }
        .onAppear {
            guard !loaded else { return }
            answers = app.store.questionnaireAnswers ?? QuestionnaireAnswers()
            loaded = true
        }
        .onChange(of: answers) { _, changed in if loaded { app.store.updateQuestionnaireAnswers(changed) } }
        // Changed elsewhere (getting set up again): shown as saved
        .onChange(of: app.store.questionnaireAnswers) { _, saved in
            if let saved, saved != answers { answers = saved }
        }
    }

    @ViewBuilder private func subjectSection(_ title: String, question: Questionnaire.QuestionID, placeholder: String) -> some View {
        section(title) {
            ChoicePills(choices: Questionnaire.subjectOptions.map { option in ChoicePills.Choice(id: option.id, title: option.label) },
                        selectedIDs: answers.chosen(question), maximum: nil) { optionID in
                answers.toggle(optionID, in: question)
            }
            WrittenAnswerField(placeholder: placeholder, text: written(question))
        }
    }

    private func written(_ question: Questionnaire.QuestionID) -> Binding<String> {
        Binding(get: { answers.freeText[question] ?? "" }, set: { words in answers.freeText[question] = words })
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small + 2) {
            SmithText(title, .rowTitle, color: Theme.planSecondary).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
