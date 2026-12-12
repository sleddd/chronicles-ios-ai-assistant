import SwiftUI
import SmithCore

/// Asked once, after unlocking: which way of putting things into words feels most natural.
/// Each voice answers the same few moments, shown as "Voice A", "Voice B"… in the library's
/// order, never by the library's own names, so the choice rests on how the words read and on
/// nothing about the person. One voice, or none: Skip leaves the voice as it was. Shown after the
/// companion questionnaire, with the formed companion's voice already chosen.
struct VoiceStyleOnboardingScreen: View {
    let library: LinguisticLibrary
    let companionName: String
    /// Called with the chosen voice's id from Continue, or nil from Skip.
    let finish: (_ chosenProfileID: String?) -> Void
    /// False only for the design preview: its picture renderer can't draw inside a scroll view.
    var scrolls = true

    /// The voice chosen before the page opened (the one formed with the companion), if any.
    let initialProfileID: String?

    @State private var situation: VoiceSampleSituation = .frustration
    /// Kept while moving between moments, so one voice can be followed through all of them.
    @State private var chosenProfileID: String?

    init(library: LinguisticLibrary, companionName: String, initialProfileID: String? = nil, scrolls: Bool = true,
         finish: @escaping (_ chosenProfileID: String?) -> Void) {
        self.library = library
        self.companionName = companionName
        self.initialProfileID = initialProfileID
        self.scrolls = scrolls
        self.finish = finish
        // Only a voice the library has can start chosen
        _chosenProfileID = State(initialValue: library.profile(id: initialProfileID)?.id)
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            if scrolls {
                ScrollView { content }
                    .scrollIndicators(.hidden)
                    .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            } else {
                VStack(spacing: 0) { content; Spacer(minLength: 0); footer }
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Theme.text)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Space.extraLarge) {
            heading
            SegmentedChoice(choices: VoiceSampleSituation.allCases, selection: $situation) { shownSituation in shownSituation.tabTitle }
            if let scenario = library.scenario(id: situation.rawValue) {
                SituationPrompt(introduction: situation.introduction(companionName: companionName), spokenLine: scenario.user)
            }
            GlassCard { voiceOptions }
        }
        .frame(maxWidth: Theme.contentColumn)
        .padding(.horizontal, Theme.Space.extraLarge)
        .padding(.top, Theme.Space.huge).padding(.bottom, Theme.Space.extraLarge)
        .frame(maxWidth: .infinity)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: Theme.Space.medium) {
            SmithText("Which of these voices feels most natural to you?", .heroTitle)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Caption("Each voice answers the same moment in its own words. \(companionName) thinks and cares the same way in all of them. Choose the one you'd most like to talk with, and try it in the other moments too.",
                    size: 12, color: Theme.dim)
            if initialProfileID != nil, chosenProfileID != nil {
                Caption("The voice that suits your answers is already chosen. Keep it, or choose another.", size: 12, color: Theme.soft)
            }
        }
    }

    /// Every voice's reply to the moment shown, lettered in the library's order. A voice with no
    /// reply written for this moment is left out here and keeps its letter everywhere else.
    @ViewBuilder private var voiceOptions: some View {
        ForEach(Array(library.orderedProfiles.enumerated()), id: \.element.id) { position, profile in
            if let example = profile.example(for: situation.rawValue) {
                VoiceStyleOption(title: "Voice \(Self.letter(at: position))", samples: [example.response],
                                 isSelected: chosenProfileID == profile.id) { chosenProfileID = profile.id }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: Theme.Space.medium) {
            Caption("You can change this later in Settings → Style, Tone, and Interests → How \(companionName) speaks.", size: 11, color: Theme.dim)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
            PrimaryButton(title: "Continue") {
                if let chosenProfileID { finish(chosenProfileID) }
            }
            .disabled(chosenProfileID == nil)
            Button { finish(nil) } label: {
                Text(verbatim: "Skip for now").font(Theme.openSans(15, .medium)).foregroundStyle(Theme.soft)
                    .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.tap)
        }
        .frame(maxWidth: Theme.contentColumn)
        .padding(.horizontal, Theme.Space.extraLarge)
        .padding(.top, Theme.Space.medium).padding(.bottom, Theme.Space.large)
        .frame(maxWidth: .infinity)
        .background { BarGlass().ignoresSafeArea(edges: .bottom) }
    }

    /// "A" for the first voice, "B" for the second…; past the alphabet, its number.
    static func letter(at position: Int) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return alphabet.indices.contains(position) ? String(alphabet[position]) : String(position + 1)
    }
}

/// The moments the voices are compared in, each a scenario in the linguistic library, told in
/// plain words.
enum VoiceSampleSituation: String, CaseIterable, Hashable {
    case frustration, disappointment, amusement, disagreement

    var tabTitle: String {
        switch self {
        case .frustration: "Work"
        case .disappointment: "Letdown"
        case .amusement: "A laugh"
        case .disagreement: "Solved?"
        }
    }

    func introduction(companionName: String) -> String {
        switch self {
        case .frustration: "Imagine you've just told \(companionName) something went wrong at work."
        case .disappointment: "Imagine you've just told \(companionName) that you didn't get a job you'd hoped for."
        case .amusement: "Imagine you've just told \(companionName) that you bought another book with nowhere to put it."
        case .disagreement: "Imagine you've just told \(companionName) a problem is solved because it worked once."
        }
    }
}
