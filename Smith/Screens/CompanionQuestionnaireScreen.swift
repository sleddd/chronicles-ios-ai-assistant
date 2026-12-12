import SwiftUI
import SmithCore

/// The companion questionnaire: fifteen questions in three parts (Personality, Expression,
/// Interests and values), one to a page, about what kind of companion would suit the person,
/// never a test of them. Any question can be skipped. After the last, "Meet your companion"
/// scores the answers and forms a companion from them; "Start over" forms a different one from
/// the same answers, and "Keep this companion" hands it over with the answers.
struct CompanionQuestionnaireScreen: View {
    let companionName: String
    /// Leaving without a companion: "Skip for now" the first time, "Cancel" from Settings.
    let leaveTitle: String
    let keep: (_ answers: QuestionnaireAnswers, _ identity: CompanionIdentity) -> Void
    let leave: () -> Void
    /// False only for the design preview: its picture renderer can't draw inside a scroll view.
    var scrolls = true

    private enum Stage: Hashable {
        case question(position: Int)
        case meeting
    }

    @State private var answers: QuestionnaireAnswers
    @State private var stage: Stage
    @State private var identity: CompanionIdentity?

    /// `initialAnswers` fills the questions in (retaking it from Settings); `initialIdentity`
    /// opens on the companion already formed (the design preview).
    init(companionName: String, initialAnswers: QuestionnaireAnswers = QuestionnaireAnswers(),
         initialIdentity: CompanionIdentity? = nil, leaveTitle: String, scrolls: Bool = true,
         keep: @escaping (_ answers: QuestionnaireAnswers, _ identity: CompanionIdentity) -> Void,
         leave: @escaping () -> Void) {
        self.companionName = companionName
        self.leaveTitle = leaveTitle
        self.scrolls = scrolls
        self.keep = keep
        self.leave = leave
        _answers = State(initialValue: initialAnswers)
        _identity = State(initialValue: initialIdentity)
        _stage = State(initialValue: initialIdentity == nil ? .question(position: 0) : .meeting)
    }

    private static let questions = Questionnaire.questions

    var body: some View {
        ZStack {
            ScreenBackground()
            if scrolls {
                ScrollView { content }
                    .id(stage)   // a new page starts at its top
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            } else {
                VStack(spacing: 0) { content; Spacer(minLength: 0); footer }
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Theme.text)
    }

    // MARK: pages

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            switch stage {
            case .question(let position):
                if let question = Self.questions[safe: position] { questionPage(question, at: position) }
            case .meeting:
                if let identity { meetingPage(identity) }
            }
        }
        .frame(maxWidth: Theme.contentColumn, alignment: .leading)
        .padding(.horizontal, Theme.Space.extraLarge)
        .padding(.top, Theme.Space.extraLarge).padding(.bottom, Theme.Space.extraLarge)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func questionPage(_ question: Questionnaire.Question, at position: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            HStack(alignment: .center) {
                SmithText("\(question.section.title) · Question \(question.number) of \(Self.questions.count)", .detail, color: Theme.planSecondary)
                Spacer(minLength: Theme.Space.medium)
                QuietButton(title: leaveTitle, action: leave)
            }
            ProgressRule(fraction: Double(position + 1) / Double(Self.questions.count))
        }
        if position == 0 {
            Caption("A few questions about the kind of companion you'd enjoy spending time with, so \(companionName) can become someone who suits you. There are no right answers, and any question can be skipped.",
                    size: 12, color: Theme.soft)
        }
        QuestionnaireQuestionView(question: question, answers: $answers)
    }

    @ViewBuilder private func meetingPage(_ identity: CompanionIdentity) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            SmithText("Meet your companion", .heroTitle).accessibilityAddTraits(.isHeader)
            Caption("Some of your interests, some it brings to you, and some all its own. Tap × on anything you'd rather not talk about, and it's formed again without it. If it still doesn't feel right, Start over forms a different companion from the same answers.",
                    size: 12, color: Theme.soft)
        }
        GlassCard {
            CompanionIdentitySummary(identity: identity, companionName: companionName) { subject in
                answers.avoid(subject)
                formAgain(keepingSeed: identity.seed)
            }
        }
    }

    // MARK: footer

    @ViewBuilder private var footer: some View {
        VStack(spacing: Theme.Space.small) {
            switch stage {
            case .question(let position):
                questionFooter(at: position)
            case .meeting:
                PrimaryButton(title: "Keep this companion") {
                    if let identity { keep(answers, identity) }
                }
                HStack {
                    QuietButton(title: "Change answers", systemImage: "chevron.left") { stage = .question(position: Self.questions.count - 1) }
                    Spacer(minLength: Theme.Space.medium)
                    QuietButton(title: "Start over", systemImage: "arrow.clockwise") { formCompanion() }
                }
            }
        }
        .frame(maxWidth: Theme.contentColumn)
        .padding(.horizontal, Theme.Space.extraLarge)
        .padding(.top, Theme.Space.medium).padding(.bottom, Theme.Space.medium)
        .frame(maxWidth: .infinity)
        .background { BarGlass().ignoresSafeArea(edges: .bottom) }
    }

    @ViewBuilder private func questionFooter(at position: Int) -> some View {
        let isLast = position == Self.questions.count - 1
        let isAnswered = Self.questions[safe: position].map { question in answers.isAnswered(question) } ?? false
        PrimaryButton(title: isLast ? "Meet your companion" : "Next") { advance(from: position) }
            .disabled(!isAnswered)
        HStack {
            QuietButton(title: "Back", systemImage: "chevron.left") { stage = .question(position: position - 1) }
                .opacity(position == 0 ? 0 : 1)
                .disabled(position == 0)
                .accessibilityHidden(position == 0)
            Spacer(minLength: Theme.Space.medium)
            QuietButton(title: "Skip this question") {
                if let question = Self.questions[safe: position] { answers.clear(question) }
                advance(from: position)
            }
        }
    }

    // MARK: moving on

    private func advance(from position: Int) {
        if position + 1 < Self.questions.count {
            stage = .question(position: position + 1)
        } else {
            formCompanion()
        }
    }

    /// After "not this": the same companion as far as possible (the same seed), formed again
    /// without the subject.
    private func formAgain(keepingSeed seed: UInt64) {
        identity = IdentityGenerator.generate(profile: CompatibilityScoring.profile(from: answers), seed: seed, now: Date())
    }

    /// Scores the answers and forms a companion from them. Each time with a new seed, so
    /// Start over gives a different companion that suits the same answers.
    private func formCompanion() {
        let profile = CompatibilityScoring.profile(from: answers)
        var seed = UInt64.random(in: UInt64.min ... UInt64.max)
        while seed == identity?.seed { seed = UInt64.random(in: UInt64.min ... UInt64.max) }
        identity = IdentityGenerator.generate(profile: profile, seed: seed, now: Date())
        stage = .meeting
    }
}

/// The questionnaire, then (once a companion is kept) the voice choice with its voice already
/// chosen, in one sheet. Only Keep with Continue or Skip on the voice, or leaving the
/// questionnaire, finishes it.
struct CompanionFormationSheet: View {
    enum Outcome {
        /// A companion kept; `confirmedVoiceID` is the voice chosen on the voice page, nil when
        /// that page was skipped (the voice already set stays).
        case kept(answers: QuestionnaireAnswers, identity: CompanionIdentity, confirmedVoiceID: String?)
        case left
    }

    let companionName: String
    var initialAnswers = QuestionnaireAnswers()
    let leaveTitle: String
    let finish: (Outcome) -> Void

    @State private var keptCompanion: (answers: QuestionnaireAnswers, identity: CompanionIdentity)?

    var body: some View {
        Group {
            if let keptCompanion, let library = LinguisticLibrary.bundled {
                VoiceStyleOnboardingScreen(library: library, companionName: companionName,
                                           initialProfileID: keptCompanion.identity.linguisticProfileID) { chosenProfileID in
                    finish(.kept(answers: keptCompanion.answers, identity: keptCompanion.identity, confirmedVoiceID: chosenProfileID))
                }
            } else {
                CompanionQuestionnaireScreen(companionName: companionName, initialAnswers: initialAnswers, leaveTitle: leaveTitle,
                                             keep: { answers, identity in
                                                 if LinguisticLibrary.bundled == nil {
                                                     // No voices to choose from: kept as it is
                                                     finish(.kept(answers: answers, identity: identity, confirmedVoiceID: nil))
                                                 } else {
                                                     keptCompanion = (answers, identity)
                                                 }
                                             },
                                             leave: { finish(.left) })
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
