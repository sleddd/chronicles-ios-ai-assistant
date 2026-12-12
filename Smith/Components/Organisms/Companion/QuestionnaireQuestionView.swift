import SwiftUI
import SmithCore

/// One question of getting to know them: the question, any note under it, and the way to answer
/// it (subjects to pick plus their own words, or their own words).
struct QuestionnaireQuestionView: View {
    let question: Questionnaire.Question
    @Binding var answers: QuestionnaireAnswers

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                SmithText(question.prompt, .heroTitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let note = question.note { Caption(note, size: 12, color: Theme.dim) }
            }
            answerArea
        }
    }

    @ViewBuilder private var answerArea: some View {
        switch question.kind {
        case .multipleWithOwnWords(let placeholder):
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                ChoicePills(choices: question.options.map { option in ChoicePills.Choice(id: option.id, title: option.label) },
                            selectedIDs: answers.chosen(question.id), maximum: nil) { optionID in
                    answers.toggle(optionID, in: question.id)
                }
                WrittenAnswerField(placeholder: placeholder, text: writtenAnswer)
            }
        case .freeText(let placeholder):
            WrittenAnswerField(placeholder: placeholder, text: writtenAnswer)
        }
    }

    private var writtenAnswer: Binding<String> {
        Binding(get: { answers.freeText[question.id] ?? "" },
                set: { written in answers.freeText[question.id] = written })
    }
}

extension QuestionnaireAnswers {
    /// Something is given for the question: a choice, or words that aren't only spaces.
    func isAnswered(_ question: Questionnaire.Question) -> Bool {
        !chosen(question.id).isEmpty || !text(question.id).isEmpty
    }

    /// The question left unanswered (Skip).
    mutating func clear(_ question: Questionnaire.Question) {
        selections[question.id] = nil
        freeText[question.id] = nil
    }

    /// Chooses an option, or lets it go.
    mutating func toggle(_ optionID: String, in questionID: Questionnaire.QuestionID) {
        var chosenIDs = chosen(questionID)
        if let position = chosenIDs.firstIndex(of: optionID) { chosenIDs.remove(at: position) } else { chosenIDs.append(optionID) }
        selections[questionID] = chosenIDs.isEmpty ? nil : chosenIDs
    }
}
