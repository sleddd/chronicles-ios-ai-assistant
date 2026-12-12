import SwiftUI
import SmithCore

/// One question of the companion questionnaire: where it sits (its part and number), the
/// question in the owner's words, any note under it, and the way to answer it (one choice,
/// several, several plus their own words, or their own words; the last question as two boxes,
/// what they love and what they dislike).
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
        case .single:
            VStack(spacing: Theme.Space.small) {
                ForEach(question.options) { option in
                    ChoiceRow(title: option.label, isSelected: answers.single(question.id) == option.id) {
                        answers.selections[question.id] = [option.id]
                    }
                }
            }
        case .multiple(let maximum):
            ChoicePills(choices: question.options.map { option in ChoicePills.Choice(id: option.id, title: option.label) },
                        selectedIDs: answers.chosen(question.id), maximum: maximum) { optionID in
                answers.toggle(optionID, in: question.id, maximum: maximum)
            }
        case .multipleWithOwnWords(let maximum, let placeholder):
            VStack(alignment: .leading, spacing: Theme.Space.large) {
                ChoicePills(choices: question.options.map { option in ChoicePills.Choice(id: option.id, title: option.label) },
                            selectedIDs: answers.chosen(question.id), maximum: maximum) { optionID in
                    answers.toggle(optionID, in: question.id, maximum: maximum)
                }
                WrittenAnswerField(placeholder: placeholder, text: writtenAnswer)
            }
        case .freeText(let placeholder):
            if question.id == .lovesAndDislikes {
                VStack(alignment: .leading, spacing: Theme.Space.large) {
                    WrittenAnswerField(label: "Something you love in someone's company", placeholder: placeholder, text: $answers.loves)
                    WrittenAnswerField(label: "Something you dislike", placeholder: placeholder, text: $answers.dislikes)
                }
            } else {
                WrittenAnswerField(placeholder: placeholder, text: writtenAnswer)
            }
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
        switch question.kind {
        case .single, .multiple: return !chosen(question.id).isEmpty
        case .multipleWithOwnWords: return !chosen(question.id).isEmpty || !text(question.id).isEmpty
        case .freeText:
            if question.id == .lovesAndDislikes {
                return !loves.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !dislikes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return !text(question.id).isEmpty
        }
    }

    /// The question left unanswered (Skip question).
    mutating func clear(_ question: Questionnaire.Question) {
        selections[question.id] = nil
        freeText[question.id] = nil
        if question.id == .lovesAndDislikes { loves = ""; dislikes = "" }
    }

    /// Chooses an option, or lets it go; a new one past the maximum is not added.
    mutating func toggle(_ optionID: String, in questionID: Questionnaire.QuestionID, maximum: Int?) {
        var chosenIDs = chosen(questionID)
        if let position = chosenIDs.firstIndex(of: optionID) {
            chosenIDs.remove(at: position)
        } else {
            if let maximum, chosenIDs.count >= maximum { return }
            chosenIDs.append(optionID)
        }
        selections[questionID] = chosenIDs.isEmpty ? nil : chosenIDs
    }
}

extension QuestionnaireAnswers {
    /// "Not this" on a summary: the subject joins the ones they'd rather not talk about (in their
    /// own words for that question), so no companion formed from these answers brings it again.
    mutating func avoid(_ subject: String) {
        let existing = text(.avoidedSubjects)
        guard !existing.localizedCaseInsensitiveContains(subject) else { return }
        freeText[.avoidedSubjects] = existing.isEmpty ? subject : existing + ", " + subject
    }
}
