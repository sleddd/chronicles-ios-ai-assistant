import SwiftUI
import SmithCore

/// Getting to know them: four questions, one to a page (what interests them, what they'd rather
/// not talk about, what they like, what they dislike). Any question can be skipped. Nothing here
/// shapes who the companion is; it only tells the companion about them.
struct CompanionQuestionnaireScreen: View {
    let companionName: String
    /// Leaving without finishing: "Skip for now" the first time, "Cancel" from Settings.
    let leaveTitle: String
    let done: (_ answers: QuestionnaireAnswers) -> Void
    let leave: () -> Void
    /// False only for the design preview: its picture renderer can't draw inside a scroll view.
    var scrolls = true

    @State private var answers: QuestionnaireAnswers
    @State private var position = 0

    /// `initialAnswers` fills the questions in (going through it again from Settings).
    init(companionName: String, initialAnswers: QuestionnaireAnswers = QuestionnaireAnswers(), leaveTitle: String,
         scrolls: Bool = true, done: @escaping (_ answers: QuestionnaireAnswers) -> Void, leave: @escaping () -> Void) {
        self.companionName = companionName
        self.leaveTitle = leaveTitle
        self.scrolls = scrolls
        self.done = done
        self.leave = leave
        _answers = State(initialValue: initialAnswers)
    }

    private static let questions = Questionnaire.questions

    var body: some View {
        OnboardingPage(scrolls: scrolls, pageID: position) {
            if let question = Self.questions[safe: position] { questionPage(question) }
        } footer: {
            footer
        }
    }

    @ViewBuilder private func questionPage(_ question: Questionnaire.Question) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(alignment: .center) {
                SmithText("Getting to know you · \(question.number) of \(Self.questions.count)", .detail, color: Theme.planSecondary)
                Spacer(minLength: Theme.Space.medium)
                QuietButton(title: leaveTitle, action: leave)
            }
            ProgressRule(fraction: Double(position + 1) / Double(Self.questions.count))
        }
        if position == 0 {
            Caption("A few questions so \(companionName) knows what you enjoy and what to leave alone. Then you'll choose how \(companionName) speaks and looks. Any question can be skipped.",
                    size: 12, color: Theme.soft)
        }
        QuestionnaireQuestionView(question: question, answers: $answers)
    }

    @ViewBuilder private var footer: some View {
        let isLast = position == Self.questions.count - 1
        let isAnswered = Self.questions[safe: position].map { question in answers.isAnswered(question) } ?? false
        PrimaryButton(title: "Next") { advance() }
            .disabled(!isAnswered)
        HStack {
            QuietButton(title: "Back", systemImage: "chevron.left") { position -= 1 }
                .opacity(position == 0 ? 0 : 1)
                .disabled(position == 0)
                .accessibilityHidden(position == 0)
            Spacer(minLength: Theme.Space.medium)
            QuietButton(title: isLast ? "Skip" : "Skip this question") {
                if let question = Self.questions[safe: position] { answers.clear(question) }
                advance()
            }
        }
    }

    private func advance() {
        if position + 1 < Self.questions.count { position += 1 } else { done(answers) }
    }
}

/// How the companion looks, chosen while getting set up: the avatars, and Done.
struct AvatarOnboardingScreen: View {
    let companionName: String
    let done: () -> Void
    var scrolls = true

    var body: some View {
        OnboardingPage(scrolls: scrolls, pageID: 0) {
            VStack(alignment: .leading, spacing: Theme.Space.medium) {
                SmithText("How should \(companionName) look?", .heroTitle).accessibilityAddTraits(.isHeader)
                Caption("Pick a look. You can change it any time in Settings.", size: 12, color: Theme.soft)
            }
            SettingsAvatarCard()
        } footer: {
            PrimaryButton(title: "Done", action: done)
        }
    }
}

/// One page of getting set up: its content in a column, and its buttons in a bar along the bottom.
struct OnboardingPage<Content: View, Footer: View>: View {
    var scrolls = true
    /// A new page starts at its top.
    let pageID: Int
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        ZStack {
            ScreenBackground()
            if scrolls {
                ScrollView { column }
                    .id(pageID)
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) { footerBar }
            } else {
                VStack(spacing: 0) { column; Spacer(minLength: 0); footerBar }
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Theme.text)
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) { content }
            .frame(maxWidth: Theme.contentColumn, alignment: .leading)
            .padding(.horizontal, Theme.Space.extraLarge)
            .padding(.vertical, Theme.Space.extraLarge)
            .frame(maxWidth: .infinity)
    }

    private var footerBar: some View {
        VStack(spacing: Theme.Space.small) { footer }
            .frame(maxWidth: Theme.contentColumn)
            .padding(.horizontal, Theme.Space.extraLarge)
            .padding(.vertical, Theme.Space.medium)
            .frame(maxWidth: .infinity)
            .background { BarGlass().ignoresSafeArea(edges: .bottom) }
    }
}

/// Getting set up, in one sheet: the four questions, then how the companion speaks (the voice),
/// then how it looks (the avatar). Only finishing or leaving the questions closes it: it can't be
/// swiped away.
struct CompanionFormationSheet: View {
    enum Outcome {
        /// Finished: kept with their answers; `confirmedVoiceID` is the voice chosen, nil when that
        /// page was skipped (the voice already set stays).
        case kept(answers: QuestionnaireAnswers, identity: CompanionIdentity, confirmedVoiceID: String?)
        case left
    }

    private enum Step {
        case questions
        case voice(answers: QuestionnaireAnswers)
        case looks(answers: QuestionnaireAnswers, voiceID: String?)
    }

    @Environment(AppModel.self) private var app
    let companionName: String
    var initialAnswers = QuestionnaireAnswers()
    let leaveTitle: String
    let finish: (Outcome) -> Void

    @State private var step = Step.questions

    var body: some View {
        Group {
            switch step {
            case .questions:
                CompanionQuestionnaireScreen(companionName: companionName, initialAnswers: initialAnswers, leaveTitle: leaveTitle,
                                             done: { answers in
                                                 step = LinguisticLibrary.bundled == nil ? .looks(answers: answers, voiceID: nil) : .voice(answers: answers)
                                             },
                                             leave: { finish(.left) })
            case .voice(let answers):
                if let library = LinguisticLibrary.bundled {
                    VoiceStyleOnboardingScreen(library: library, companionName: companionName,
                                               initialProfileID: app.store.settings.linguisticProfileID) { chosenProfileID in
                        step = .looks(answers: answers, voiceID: chosenProfileID)
                    }
                }
            case .looks(let answers, let voiceID):
                AvatarOnboardingScreen(companionName: companionName) {
                    let voice = voiceID ?? app.store.settings.linguisticProfileID
                    finish(.kept(answers: answers, identity: .formed(from: answers, voiceID: voice), confirmedVoiceID: voiceID))
                }
            }
        }
        .interactiveDismissDisabled()
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 680, minHeight: 640, idealHeight: 780)
        #endif
    }
}

private extension Array {
    subscript(safe position: Int) -> Element? { indices.contains(position) ? self[position] : nil }
}
