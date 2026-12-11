import SwiftUI
import SmithCore

/// Today's wellness check-in on Home, drawn like Today's Plan: mood, sleep, cycle and water,
/// each with its icon and a Log button, and a box that opens to the rest (how rested, stress,
/// the work day, company, putting things off, eating, the night). Saved to the Wellness card in Chronicles.
/// The chevron by the count folds it away.
struct WellnessPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.isCompactWidget) private var isCompact
    let wellness: WellnessDay?
    /// A mood just tapped, shown at once while it saves.
    @State private var tappedMood: Int?
    @State private var problem: String?
    @State private var isFolded = false
    @State private var showsMore = false

    private static let moodWords = ["Rough", "Low", "Okay", "Good", "Great"]
    private static let restedWords = ["Not at all", "A little", "Somewhat", "Well", "Fully"]
    private static let stressWords = ["Very low", "Low", "Moderate", "High", "Very high"]
    private static let dayWords = ["Poor", "Fair", "Okay", "Good", "Great"]
    private static let putOffWords = ["Not at all", "A little", "Some", "A lot", "All day"]
    private static let eatingChoices = [("too_little", "Too little"), ("just_right", "Just right"), ("too_much", "Too much")]
    /// Chronicles' cycle choices: its stored value and its word.
    private static let flowChoices = [("", "None"), ("light", "Light"), ("medium", "Medium"), ("heavy", "Heavy")]

    var body: some View {
        let mood = tappedMood ?? (wellness?.mood ?? 0)
        let sleepHours = wellness?.sleepHours ?? 0
        let water = wellness?.water ?? 0
        let flow = wellness?.flowIntensity
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: isCompact ? "Wellness" : "Wellness Check-in") {
                LotusOutlineIcon(color: Theme.planAccent)
            } trailing: {
                WidgetHeaderNote(text: "", chevron: isFolded ? "chevron.down" : "chevron.up") {
                    withAnimation(.easeInOut(duration: 0.25)) { isFolded.toggle() }
                }
            }
            if !isFolded {
                DividedRows(rowPadding: isCompact ? 10 : 16) {
                    logRow("Mood", detail: word(mood, Self.moodWords) ?? notLogged, icon: FaceOutlineIcon(color: Theme.planAccent)) {
                        ForEach(1...5, id: \.self) { score in Button(Self.moodWords[score - 1]) { setMood(score) } }
                    }
                    logRow("Sleep", detail: sleepHours > 0 ? "\(sleepHours.formatted()) hours" : (isCompact ? "Not logged" : "Not logged for last night"), icon: symbol("bed.double")) {
                        ForEach([5.0, 6, 7, 8, 9], id: \.self) { hours in Button("\(hours.formatted()) hours") { save(["sleep_hours": .number(hours)]) } }
                    }
                    logRow("Water", detail: water > 0 ? "\(water) of \(wellness?.waterGoal ?? 8) glasses" : notLogged, icon: GlassOutlineIcon(color: Theme.planAccent)) {
                        Button("Add a glass") { save(["add_water": 1]) }
                    }
                    logRow("Cycle", detail: flowWord(flow), icon: symbol("drop")) {
                        ForEach(Self.flowChoices, id: \.0) { choice in Button(choice.1) { save(["flow": .string(choice.0)]) } }
                    }
                }
                .padding(.top, Metrics.dividerToRows)
                Rectangle().fill(Theme.planDivider).frame(height: 1)
                DisclosureRow(title: "Additional check-in", detail: "Rest, stress, your day, eating and the night", isOpen: $showsMore) {
                    moreRows
                }
                .padding(.top, Metrics.rowsToMore)
                if let problem { SmithText(problem, .detail, color: Theme.rose).padding(.top, Theme.Space.medium) }
            }
        }
    }

    /// The rest of the check-in, inside the box.
    @ViewBuilder private var moreRows: some View {
        let rested = wellness?.sleepQuality ?? 0
        let stress = wellness?.stress ?? 0
        let workDay = wellness?.workDay ?? 0
        let social = wellness?.social ?? 0
        let putOff = wellness?.procrastination ?? 0
        let eating = Self.eatingChoices.first { $0.0 == wellness?.eating }?.1
        logRow("Rested", detail: word(rested, Self.restedWords) ?? notLogged) { scaleChoices(Self.restedWords, field: "rested") }
        logRow("Stress", detail: word(stress, Self.stressWords) ?? notLogged) { scaleChoices(Self.stressWords, field: "stress") }
        logRow("Work day", detail: word(workDay, Self.dayWords) ?? notLogged) { scaleChoices(Self.dayWords, field: "work_day") }
        logRow("Social", detail: word(social, Self.dayWords) ?? notLogged) { scaleChoices(Self.dayWords, field: "social") }
        logRow("Putting things off", detail: word(putOff, Self.putOffWords) ?? notLogged) { scaleChoices(Self.putOffWords, field: "procrastination") }
        logRow("Eating", detail: eating ?? notLogged) {
            ForEach(Self.eatingChoices, id: \.0) { choice in Button(choice.1) { save(["eating": .string(choice.0)]) } }
        }
        logRow("Woke in the night", detail: yesNo(wellness?.wokeAtNight)) { yesNoChoices(field: "woke_at_night") }
        logRow("Dreamed", detail: yesNo(wellness?.dreamed)) { yesNoChoices(field: "dreamed") }
    }

    private func logRow<Choices: View>(_ title: String, detail: String, @ViewBuilder choices: () -> Choices) -> some View {
        ValueRow(title: title, detail: detail) { logButton(choices) }
    }

    private func logRow<Icon: View, Choices: View>(_ title: String, detail: String, icon: Icon, @ViewBuilder choices: () -> Choices) -> some View {
        ValueRow(title: title, detail: detail) { icon } trailing: { logButton(choices) }
    }

    private func logButton<Choices: View>(_ choices: () -> Choices) -> some View {
        Menu { choices() } label: {
            Image(systemName: "plus").font(.system(size: isCompact ? 17 : 20, weight: .regular)).foregroundStyle(Theme.planAccent)
                .frame(width: isCompact ? 28 : 40, height: isCompact ? 32 : 40).contentShape(Rectangle())
        }
        .accessibilityLabel("Log")
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(!app.chronicles.isUnlocked)
    }

    /// A line icon in lavender, as beside each row.
    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 21, weight: .light)).foregroundStyle(Theme.planAccent).accessibilityHidden(true)
    }

    private func flowWord(_ flow: String?) -> String {
        guard let flow, !flow.isEmpty else { return "Not logged" }
        if flow == "spotting" { return "Spotting" }
        return Self.flowChoices.first { $0.0 == flow }?.1 ?? "Not logged"
    }

    private func scaleChoices(_ words: [String], field: String) -> some View {
        ForEach(1...5, id: \.self) { score in Button(words[score - 1]) { save([field: .number(Double(score))]) } }
    }

    @ViewBuilder private func yesNoChoices(field: String) -> some View {
        Button("Yes") { save([field: .bool(true)]) }
        Button("No") { save([field: .bool(false)]) }
    }

    /// What a row says when nothing is logged yet (shorter in a compact widget).
    private var notLogged: String { isCompact ? "Not logged" : "Not logged today" }

    private func word(_ score: Int, _ words: [String]) -> String? { (1...5).contains(score) ? words[score - 1] : nil }
    private func yesNo(_ answer: Bool?) -> String { answer.map { $0 ? "Yes" : "No" } ?? notLogged }

    private func setMood(_ score: Int) {
        tappedMood = score
        save(["mood": .number(Double(score))]) { tappedMood = nil }
    }

    private func save(_ fields: [String: JSONValue], whenFailed: (() -> Void)? = nil) {
        problem = nil
        Task {
            if let failure = await app.chronicles.updateWellness(fields) { problem = failure; whenFailed?() }
        }
    }

    /// The widget's spacing, in points, measured from its design.
    enum Metrics {
        static let dividerToRows: CGFloat = 4
        /// Room between the last row's line and "Additional check-in".
        static let rowsToMore: CGFloat = 20
    }
}
