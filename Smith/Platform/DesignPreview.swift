#if DEBUG && os(macOS)
import SwiftUI
import AppKit
import SmithCore

/// Debug builds only: `--design-preview <path>` draws the redesign's parts with made-up
/// text (never the person's data) into a picture, then quits. Used to check the design.
struct DesignPreview: View {
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            panel { home }
            panel { listScreen }
            panel { formScreen }
            panel { replyFormatting }
            panel { voiceStyleChoice }
            panel { questionnaireQuestion }
            panel { questionnaireMeeting }
        }
        .padding(24)
        .background(Color(red: 0.2, green: 0.2, blue: 0.24))
        .environment(\.colorScheme, .dark)
        .environment(AppModel.shared)
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack { ScreenBackground(); VStack(spacing: 0) { content() } }
            .frame(width: 390, height: 844)
            .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
            .foregroundStyle(Theme.text)
    }

    /// A reply bubble laid out from Markdown (made-up text), with the mute button beside the orb.
    private var replyFormatting: some View {
        VStack(alignment: .leading, spacing: 20) {
            ScreenTitleBar(title: "Sam")
            ReplyText(blocks: EmoteText.formatted(Self.sampleReply))
                .font(Theme.rounded(17)).foregroundStyle(Theme.soft)
                .padding(.horizontal, 22).padding(.vertical, 20)
                .glassBubble(dark: true)
            Spacer(minLength: 0)
        }
        .padding(24)
    }

    /// The first-run voice choice, with the bundled library's own sample replies.
    @ViewBuilder private var voiceStyleChoice: some View {
        if let library = LinguisticLibrary.bundled {
            VoiceStyleOnboardingScreen(library: library, companionName: "Sam", scrolls: false, finish: { _ in })
        }
    }

    /// Made-up answers (never the person's) for the questionnaire's panels.
    static let sampleAnswers = QuestionnaireAnswers(
        selections: [.subjects: ["history", "music", "nature"], .avoidedSubjects: ["sports"]],
        freeText: [.subjects: "Old maps", .likes: "A good question", .dislikes: "Being rushed"])

    /// The questionnaire's first page, with made-up choices.
    private var questionnaireQuestion: some View {
        CompanionQuestionnaireScreen(companionName: "Sam", initialAnswers: Self.sampleAnswers, leaveTitle: "Skip for now",
                                     scrolls: false, done: { _ in }, leave: {})
    }

    /// What Sam knows from the made-up answers, as Settings shows it.
    private var questionnaireMeeting: some View {
        CompanionIdentitySummary(identity: .formed(from: Self.sampleAnswers, voiceID: nil), companionName: "Sam")
            .padding(Theme.Space.extraLarge)
    }

    static let sampleReply = """
        ## Weekend ideas
        *smiles* A few that fit the **forecast**:
        - A walk by the river
          - bring a thermos
        - The new exhibit at the *museum*
        1. Saturday: market
        2. Sunday: rest
        > Small plans hold up best.
        ---
        See [the schedule](https://example.org) or try `open late`.
        """

    private var home: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                SunriseHero().frame(height: 340)
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Spacer(); IconButton(systemName: "magnifyingglass", label: "Search") {}; IconButton(systemName: "plus", label: "New", tint: Theme.accent) {} }
                    SmithText("Good morning.", .display)
                    Spacer()
                    SmithText("I’m Sam.", .screenTitle)
                    SmithText("Here’s a quick look at today.", .body)
                }
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 20).frame(height: 340, alignment: .topLeading)
            }
            VStack(spacing: 16) {
                RowGroup {
                    ListRow(icon: "calendar", title: "Today", detail: "3 focused items · 1 follow-up")
                    ListRow(icon: "cloud.sun", title: "48°  Partly cloudy", detail: "H 56°  L 42°", accessory: .none)
                    ListRow(icon: "leaf", title: "A thought to start with", detail: DailyThought.quotes[3].text, accessory: .none)
                }
                MessageBar(prompt: "Message Sam…", text: .constant(""), onVoice: {}, onSend: {})
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 0)
            BottomTabBar(selection: .home, onSelect: { _ in }, onAdd: {}, onMore: {})
        }
    }

    private var listScreen: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                ScreenTitleBar(title: "Sam & Memory")
                TabStrip(tabs: ["Sam", "AI Memory", "Preferences"], selection: .constant("Sam")) { $0 }
            }
            .padding(.horizontal, 24).padding(.top, 20)
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 24) {
                    ChroniclesRing(size: 84, glows: true)
                    VStack(alignment: .leading, spacing: 4) {
                        SmithText("Sam", .screenTitle)
                        SmithText("Your companion, coordinator, and thinking partner.", .body, color: Theme.soft)
                    }
                }
                RowGroup {
                    ListRow(icon: "bubble.left", title: "Style, Tone, and Interests", detail: "Name · What Sam knows about you · How Sam speaks")
                    ListRow(icon: "brain.head.profile", title: "AI Memory", detail: "Summary · Open threads · Key moments")
                    ListRow(icon: "slider.horizontal.3", title: "Capabilities", detail: "Tools · Integrations · Providers")
                    ListRow(icon: "checkmark.shield", title: "Privacy & Control", detail: "Your data · Your keys · Your choices")
                }
                RowGroup(title: "Quick Switch", icon: "arrow.left.arrow.right") {
                    ListRow(title: "OpenAI", detail: "Default model · conversation · creativity", accessory: .dotAndCheck(isOn: true, isChosen: true)) { ProviderMark(initial: "O") }
                    ListRow(title: "Claude", detail: "Claude Sonnet 5.5 · deep analysis · care", accessory: .dotAndCheck(isOn: false, isChosen: false)) { ProviderMark(initial: "A") }
                    ListRow(icon: "bubble.left", title: "Recent Conversations", accessory: .count(12))
                }
            }
            .padding(24)
            Spacer(minLength: 0)
            BottomTabBar(selection: .more, onSelect: { _ in }, onAdd: {}, onMore: {})
        }
    }

    private var formScreen: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                ScreenTitleBar(title: "Letters", showsBack: true)
                TabStrip(tabs: ["Inbox", "Create", "Characters"], selection: .constant("Create")) { $0 }
            }
            .padding(.horizontal, 24).padding(.top, 20)
            VStack(alignment: .leading, spacing: 14) {
                HeroCard(title: "Create a Letter", subtitle: "A personalized letter written just for you.", glows: true) {
                    LetterHeart().stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).frame(width: 50, height: 34)
                }
                LabeledField(label: "Signed by") { SmithText("Henry", .body).fieldSurface() }
                LabeledField(label: "Tone & Style") {
                    VStack(spacing: 10) {
                        RangeRow(lowLabel: "Playful", highLabel: "Romantic", value: .constant(0.7))
                        RangeRow(lowLabel: "Plain", highLabel: "Poetic", value: .constant(0.45))
                    }
                }
                LabeledField(label: "Length") { SegmentedChoice(choices: ["A note", "A letter", "A long letter"], selection: .constant("A letter")) { $0 } }
                HStack { FilterPill(title: "All 52", isSelected: true) {}; FilterPill(title: "Favorites 17", systemImage: "heart.fill", isSelected: false) {} }
                PrimaryButton(title: "Create Letter", systemImage: "envelope") {}
            }
            .padding(24)
            Spacer(minLength: 0)
            BottomTabBar(selection: .more, onSelect: { _ in }, onAdd: {}, onMore: {})
        }
    }

    @MainActor static func save(to path: String) {
        let renderer = ImageRenderer(content: DesignPreview())
        write(renderer, to: path)
        let dayRenderer = ImageRenderer(content: DayPreview())
        write(dayRenderer, to: path.replacingOccurrences(of: ".png", with: "-day.png"))
        let planRenderer = ImageRenderer(content: PlanPreview())
        planRenderer.scale = 2
        write(planRenderer, to: path.replacingOccurrences(of: ".png", with: "-plan.png"), scale: 2)
        write(ImageRenderer(content: WidgetsPreview()), to: path.replacingOccurrences(of: ".png", with: "-widgets.png"), scale: 2)
        write(ImageRenderer(content: HomeTopPreview()), to: path.replacingOccurrences(of: ".png", with: "-hometop.png"), scale: 2)
        write(ImageRenderer(content: AppIconArtwork()), to: path.replacingOccurrences(of: ".png", with: "-icon.png"), scale: 1)
        write(ImageRenderer(content: UnlockPreview()), to: path.replacingOccurrences(of: ".png", with: "-unlock.png"), scale: 2)
        write(ImageRenderer(content: MenuPreview()), to: path.replacingOccurrences(of: ".png", with: "-menu.png"), scale: 2)
        write(ImageRenderer(content: SettingsCardPreview()), to: path.replacingOccurrences(of: ".png", with: "-settings.png"), scale: 2)
        write(ImageRenderer(content: AvatarsPreview()), to: path.replacingOccurrences(of: ".png", with: "-avatars.png"), scale: 2)
        write(ImageRenderer(content: QuickEntryPreview()), to: path.replacingOccurrences(of: ".png", with: "-entry.png"), scale: 2)
        write(ImageRenderer(content: JournalPreview()), to: path.replacingOccurrences(of: ".png", with: "-journal.png"), scale: 2)
        write(ImageRenderer(content: LettersPreview()), to: path.replacingOccurrences(of: ".png", with: "-letters.png"), scale: 2)
        write(ImageRenderer(content: HealthPreview()), to: path.replacingOccurrences(of: ".png", with: "-health.png"), scale: 1)
        write(ImageRenderer(content: CharactersLayoutPreview()), to: path.replacingOccurrences(of: ".png", with: "-characters.png"), scale: 1)
        write(ImageRenderer(content: PlanningPreview(wide: false)), to: path.replacingOccurrences(of: ".png", with: "-planning.png"), scale: 2)
        write(ImageRenderer(content: PlanningPreview(wide: true)), to: path.replacingOccurrences(of: ".png", with: "-planning-wide.png"), scale: 1)
        write(ImageRenderer(content: FinancePreview(wide: false)), to: path.replacingOccurrences(of: ".png", with: "-finance.png"), scale: 2)
        write(ImageRenderer(content: FinancePreview(wide: true)), to: path.replacingOccurrences(of: ".png", with: "-finance-wide.png"), scale: 1)
        AccentPalette.shared.saved = "#a34f3d"
        write(ImageRenderer(content: ListWidgetsPreview()), to: path.replacingOccurrences(of: ".png", with: "-lists.png"), scale: 2)
        AccentPalette.shared.saved = nil
    }

    @MainActor private static func write(_ renderer: ImageRenderer<some View>, to path: String, scale: CGFloat = 1) {
        renderer.scale = scale
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            try? "The picture could not be drawn.".write(toFile: path + ".txt", atomically: true, encoding: .utf8)
            return
        }
        do { try png.write(to: URL(fileURLWithPath: path)) } catch { try? "\(error)".write(toFile: path + ".txt", atomically: true, encoding: .utf8) }
    }
}
/// Today's Plan drawn alone with made-up text, at the size of its design (to measure against it).
struct PlanPreview: View {
    var body: some View {
        TodaysPlanWidget(leadTitle: "Update the LinkedIn profile with the new role, the projects from this year and a fresh photo", leadLabel: "Now • 12:35 PM", leadTaskID: "preview-lead", focusEndsAt: nil,
                         upcoming: [PlanStop(id: "first", time: "1:00 PM – 2:10 PM", title: "Refresher on next react and redux, zustand, and all the new developments", taskID: "preview-1"),
                                    PlanStop(id: "second", time: "2:25 PM – 3:05 PM", title: "Research rental and utility assistance programs")],
                         everyOtherItem: [PlanStop(id: "first", time: "1:00 PM – 2:10 PM", title: "Refresher on next react and redux, zustand, and all the new developments"), PlanStop(id: "second", time: "2:25 PM – 3:05 PM", title: "Research rental and utility assistance programs"), PlanStop(id: "third", time: "Anytime", title: "Call the pharmacy")], totalCount: 11, onMarkDone: {})
            .frame(width: 763)
            .padding(.horizontal, 37).padding(.vertical, 20)
            .background(Color(red: 0x15 / 255, green: 0x15 / 255, blue: 0x1C / 255))
            .environment(AppModel.shared)
            .environment(\.colorScheme, .dark)
    }
}

/// Wellness and Today's Focus drawn with made-up values, at the width of Today's Plan's design.
struct WidgetsPreview: View {
    var body: some View {
        var wellness = WellnessDay(entryID: "sample", date: "2026-01-01")
        wellness.mood = 3; wellness.sleepHours = 7; wellness.sleepQuality = 3; wellness.water = 5; wellness.flowIntensity = ""
        let priorities = ["Finish the quarterly report and send it to the team before the Friday review", "Go for a walk", "Call the dentist", "Clean the kitchen"].map { PriorityList.Item(text: $0, done: false) }
        return VStack(alignment: .leading, spacing: 32) {
            WidgetPanel { WellnessPanel(wellness: wellness) }
            WidgetPanel { TodaysFocusWidget(priorities: priorities, isDone: { $0.text == "Go for a walk" }, onToggle: { _ in }) }
        }
        .frame(width: 763)
        .padding(.horizontal, 37).padding(.vertical, 20)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}

/// The app icon: the orb, held still and looking ahead, on a deep night-blue square with a soft
/// cyan light from the top left (the light he's lit by). Drawn at 1024 × 1024.
struct AppIconArtwork: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.10, blue: 0.22), Color(red: 0.07, green: 0.07, blue: 0.20), Color(red: 0.10, green: 0.07, blue: 0.24)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 0.06, green: 0.55, blue: 0.62).opacity(0.35), .clear], center: UnitPoint(x: 0.25, y: 0.22), startRadius: 0, endRadius: 560)
            OrbView(mode: .idle, size: 560, isStill: true).offset(y: -18)
        }
        .frame(width: 1024, height: 1024)
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}

/// The unlock screen's parts with made-up words, at a phone's size (text fields can't be drawn
/// here, so stand-in pills show where they go).
struct UnlockPreview: View {
    var body: some View {
        ZStack {
            NightBackground()
            VStack(spacing: 0) {
                Spacer()
                OrbView(mode: .idle, size: 74, isStill: true).frame(width: 74, height: 74)
                Text(verbatim: "Unlock Sam").font(Theme.workSans(38, .thin)).foregroundStyle(Theme.planText).padding(.top, 34)
                VStack(spacing: 14) {
                    OutlineField { Text(verbatim: "Email address").foregroundStyle(Theme.planSecondary).frame(maxWidth: .infinity, alignment: .leading) }
                    OutlineField { Text(verbatim: "Chronicles password").foregroundStyle(Theme.planSecondary).frame(maxWidth: .infinity, alignment: .leading) }
                    HStack(spacing: 14) {
                        Image(systemName: "touchid").font(.system(size: 24, weight: .light))
                        Text(verbatim: "Unlock with Touch ID").font(Theme.workSans(19, .thin))
                    }
                    .foregroundStyle(Theme.linkCyan).padding(.top, 22)
                    GlowButton(title: "Unlock", isEnabled: false) {}.padding(.top, 26)
                }
                .frame(maxWidth: 310).padding(.top, 40)
                Spacer()
            }
            .padding(.horizontal, 24)
        }
        .frame(width: 390, height: 844)
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}

/// Wins, Habits, the shopping list and Recent Entries with made-up items, at a phone's width.
struct ListWidgetsPreview: View {
    static var sampleWellness: WellnessDay {
        var wellness = WellnessDay(entryID: "sample", date: "2026-01-01")
        wellness.mood = 3; wellness.sleepHours = 7; wellness.water = 5
        return wellness
    }

    var body: some View {
        VStack(spacing: 16) {
            EqualHeightRow(shares: [1, 1], spacing: 12) {
                WidgetPanel { WellnessPanel(wellness: Self.sampleWellness) }
                WidgetPanel {
                    MedsWidget(upcoming: [
                        DoseRowModel(id: "1", medication: "Vitamin D", dosage: "1 tablet", time: "8:00 PM", isTaken: true),
                        DoseRowModel(id: "2", medication: "Magnesium", dosage: "200 mg", time: "8:00 PM", isTaken: false),
                    ], allToday: [
                        DoseRowModel(id: "1", medication: "Vitamin D", dosage: "1 tablet", time: "8:00 PM", isTaken: true),
                        DoseRowModel(id: "2", medication: "Magnesium", dosage: "200 mg", time: "8:00 PM", isTaken: false),
                    ], onToggle: { _ in })
                }
            }
            .environment(\.isCompactWidget, true)
            WidgetPanel {
                MedsWidget(upcoming: [
                    DoseRowModel(id: "m1", medication: "Vitamin D", dosage: "1 tablet", time: "8:00 PM", isTaken: true),
                    DoseRowModel(id: "m2", medication: "Magnesium", dosage: "200 mg", time: "8:00 PM", isTaken: false),
                    DoseRowModel(id: "m3", medication: "Iron", dosage: "1 tablet", time: "9:30 PM", isTaken: false),
                ], allToday: [
                    DoseRowModel(id: "m1", medication: "Vitamin D", dosage: "1 tablet", time: "8:00 PM", isTaken: true),
                    DoseRowModel(id: "m2", medication: "Magnesium", dosage: "200 mg", time: "8:00 PM", isTaken: false),
                    DoseRowModel(id: "m3", medication: "Iron", dosage: "1 tablet", time: "9:30 PM", isTaken: false),
                ], onToggle: { _ in })
            }
            WidgetPanel {
                ExerciseWidget(sessions: [
                    ExerciseRowModel(id: "e1", name: "Morning stretch", detail: "7:00 AM · 15 min", isDone: true),
                    ExerciseRowModel(id: "e2", name: "Evening walk", detail: "6:30 PM · 30 min", isDone: false),
                    ExerciseRowModel(id: "e3", name: "Push-ups", detail: "7:00 PM · 10 min", isDone: false),
                    ExerciseRowModel(id: "e4", name: "Yoga", detail: "8:00 PM · 20 min", isDone: false),
                    ExerciseRowModel(id: "e5", name: "Plank", detail: "8:30 PM · 5 min", isDone: false),
                    ExerciseRowModel(id: "e6", name: "Cool-down", detail: "9:00 PM · 10 min", isDone: false),
                ], onToggle: { _ in }, onOpen: {})
            }
            WidgetPanel {
                MenuWidget(dayTitle: "Today", meals: [PlannedMeal(slot: "breakfast", name: "Oatmeal with berries"),
                                                      PlannedMeal(slot: "lunch", name: "Lentil soup"), PlannedMeal(slot: "dinner", name: "Roast vegetables")])
            }
            WidgetPanel { QuoteWidget(quote: DailyThought.quote(offset: 4)) { _ in } }
            WidgetPanel { WinsWidget(wins: [(id: "w1", text: "Finished the first draft")], onAdd: { _ in nil }, onRemove: { _ in }) }
            WidgetPanel {
                HabitsWidget(habits: [
                    HabitRowModel(id: "a", name: "Drink water", isDoneToday: true, recentDays: [true, true, true, true]),
                    HabitRowModel(id: "b", name: "Stretch", isDoneToday: true, recentDays: [true, true, false, true]),
                    HabitRowModel(id: "c", name: "Walk", isDoneToday: false, recentDays: [true, true, false, false]),
                    HabitRowModel(id: "d", name: "Read", isDoneToday: true, recentDays: [true, true, true, true]),
                ], onToggle: { _ in })
            }
            WidgetPanel {
                ShoppingWidget(title: "Shopping List", items: [(id: "1", name: "Oat milk", isGot: false), (id: "2", name: "Bread", isGot: false),
                                                               (id: "3", name: "Apples", isGot: true), (id: "4", name: "Coffee beans", isGot: false)], onToggle: { _ in })
            }
            WidgetPanel {
                RecentEntriesWidget(entries: [
                    RecentEntryModel(id: "x", label: "AI MEMORY  •  4:34 PM", text: "Enjoys learning about odd corners of history.", topicIcon: "heart"),
                    RecentEntryModel(id: "y", label: "AI MEMORY  •  3:43 PM", text: "Has a busy week ahead and wants to keep evenings free.", topicIcon: "sparkles"),
                ], onOpen: {}, onOpenEntry: {})
            }
            BottomTabBar(selection: .home, onSelect: { _ in }, onAdd: {}, onMore: {}).background { BarGlass() }
        }
        .padding(24)
        .frame(width: 390)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}

/// A settings card in the widget style, with made-up fields.
struct SettingsCardPreview: View {
    var body: some View {
        VStack(spacing: 24) {
        RowGroup(title: "Behavior", icon: "slider.horizontal.3") {
            ToggleRow(title: "Use a made-up option", detail: "A line explaining it", isOn: .constant(true))
            ToggleRow(title: "Another option", isOn: .constant(false))
        }
        GlassCard(title: "AI") {
            Toggle("Use the AI chosen in Chronicles", isOn: .constant(true))
            Caption("Chronicles is set to a provider. Sam uses the same, with its keys, held in memory only while Sam is unlocked.")
            Toggle("Attuned replies (experimental)", isOn: .constant(false))
            Caption("A second model reads each moment beside the reply, and when a cue is missed, the reply is written again.")
            SettingRow("Model") { Picker("Model", selection: .constant(1)) { Text("Larger model").tag(1) }.labelsHidden() }
            VStack(alignment: .leading, spacing: 12) { Text("Speaking speed"); Slider(value: .constant(0.5)) }
            Text("Name").fieldBox()
            Button("Request log") {}.buttonStyle(.tap).foregroundStyle(Theme.planAccent)
            Caption("What was sent and what came back, checked for your watch words.", size: 10, color: Theme.faint)
        }
        }
        .padding(24)
        .frame(width: 640)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}

/// The More list and the bar along the bottom, at a phone's size.
struct MenuPreview: View {
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) { ScreenBackground(); MoreMenuList().padding(24) }.frame(height: 1500)
            BottomTabBar(selection: .home, onSelect: { _ in }, onAdd: {}, onMore: {}).background { BarGlass() }
        }
        .frame(width: 390)
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}

/// The top of Home at a phone's width, with a made-up name, on the drawn sunrise.
struct HomeTopPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .top) {
                WallpaperHero(wallpaperID: "own-4d55c7f5-19c5-4921-9dad-be2b7720b1ac", server: ChroniclesConnection.defaultServer).frame(height: DashboardScreen.heroHeight)
                HomeHeader(greeting: "Afternoon, Alexandra.", date: "Wed, Dec 10", weatherIcon: "cloud.sun", weather: "54°", city: "Springfield") {
                    VStack(spacing: CompanionOrbWithName.gapUnderOrb) {
                        OrbView(mode: .idle, size: HomeHeaderMetrics.orbSize).frame(width: HomeHeaderMetrics.orbSize, height: HomeHeaderMetrics.orbSize)
                        CompanionNamePill().frame(width: HomeHeaderMetrics.orbSize)
                    }
                }
                    .padding(.horizontal, Theme.Space.extraLarge).padding(.top, DashboardScreen.headerTop)
            }
            Color.clear.frame(height: 360)
        }
        .frame(width: 390)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}

/// Home and Today drawn with made-up text.
struct DayPreview: View {
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            ZStack { ScreenBackground(); homeTop }.frame(width: 390, height: 1100).clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
            ZStack { ScreenBackground(); todayAgenda }.frame(width: 390, height: 1100).clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
        }
        .padding(24).background(Color(red: 0.2, green: 0.2, blue: 0.24)).environment(\.colorScheme, .dark).foregroundStyle(Theme.text)
    }

    private var homeTop: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Spacer(); Image(systemName: "magnifyingglass"); Image(systemName: "plus").foregroundStyle(Theme.accent) }
            HStack(spacing: 16) {
                Circle().fill(LinearGradient(colors: [Theme.accent, Theme.auroraViolet], startPoint: .top, endPoint: .bottom)).frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) { SmithText("Afternoon, Atlas.", .greeting); SmithText("Here’s what’s active today.", .body) }
            }
            HStack(spacing: 8) { ActionChip(title: "Add task", systemImage: "plus") {}; ActionChip(title: "Journal", systemImage: "square.and.pencil") {} }
            HStack(spacing: 8) {
                StatTile(value: "0/9", label: "Plan", fraction: 0); StatTile(value: "0/4", label: "Focus", fraction: 0)
                StatTile(value: "0/1", label: "Habits", fraction: 0); StatTile(value: "0/1", label: "Meds", fraction: 0, tint: Theme.amber)
            }
            Panel(title: "Today’s Plan", icon: "calendar", note: "0/9 · 0 min", onOpen: {}) {
                VStack(alignment: .leading, spacing: 8) {
                    SmithText("NOW · 11:55 AM – 1:35 PM", .caption, color: Theme.accent)
                    SmithText("Binary trees, linked lists, hashmaps", .panelTitle)
                    Text("Start focus").font(Theme.openSans(15, .medium)).foregroundStyle(Theme.canvas).padding(.horizontal, 22).frame(height: 44).background(Theme.accent, in: Capsule())
                }
                HStack(spacing: 16) { SmithText("12:35 PM", .detail); SmithText("Update LinkedIn profile", .rowTitle) }
            }
            Panel(title: "Today’s Focus", icon: "target", note: "0/4", onOpen: {}) {
                CheckRow(title: "Prepare for bills / check status", detail: "Priority 1", isDone: false) {}
                CheckRow(title: "1 load of laundry", detail: "Priority 2", isDone: true) {}
            }
            Spacer(minLength: 0)
            MessageBar(prompt: "Message Sam…", text: .constant(""), onVoice: {}, onSend: {})
            BottomTabBar(selection: .home, onSelect: { _ in }, onAdd: {}, onMore: {}).padding(.horizontal, -24)
        }
        .padding(24)
    }

    private var todayAgenda: some View {
        VStack(alignment: .leading, spacing: 12) {
            SmithText("Today", .screenTitle)
            HStack { SmithText("Thu, Dec 10, 2026", .body); Spacer(); SmithText("0/9 done", .detail) }
            TabStrip(tabs: ["Agenda", "Focus", "Habits", "Meds", "Lists", "Wins"], selection: .constant("Agenda")) { $0 }
            ForEach(Array([("9:55 AM – 10:55 AM", "List target companies and roles", false), ("11:55 AM – 1:35 PM", "Binary trees, linked lists, hashmaps", true), ("12:35 PM – 2:25 PM", "Update LinkedIn profile", false)].enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 12) {
                    Circle().fill(row.2 ? Theme.accent : Theme.dim).frame(width: 10, height: 10).padding(.top, 22)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) { SmithText(row.2 ? "Now · \(row.0)" : row.0, .detail, color: row.2 ? Theme.accent : Theme.dim); SmithText(row.1, .rowTitle) }
                        Spacer(); CheckCircle(isDone: false) {}
                    }
                    .padding(16).surface(radius: Theme.Radius.tile, glows: row.2)
                }
            }
            RowGroup(title: "Today’s doses", icon: "pills") {
                HStack { VStack(alignment: .leading) { SmithText("Montelukast", .rowTitle); SmithText("8:00 PM · not logged yet", .detail) }; Spacer()
                    Text("Log dose").font(Theme.openSans(15, .medium)).foregroundStyle(Theme.accent).padding(.horizontal, 20).frame(height: 40).background(Theme.accentWash, in: Capsule()) }
                    .padding(.horizontal, 20).padding(.vertical, 14)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
    }
}

/// The quick entry with made-up topics: an event and a symptom wide, a task narrow.
struct QuickEntryPreview: View {
    static let topics = [EntryTopic(id: 1, name: "Event", icon: nil), EntryTopic(id: 2, name: "Task", icon: nil), EntryTopic(id: 3, name: "Symptom", icon: nil),
                         EntryTopic.of(.bill), EntryTopic.of(.spending), EntryTopic(id: 4, name: "Media", icon: nil),
                         EntryTopic(id: 5, name: "Training plan", icon: nil), EntryTopic(id: 6, name: "Routines", icon: nil), EntryTopic(id: 7, name: "Menu plan", icon: nil)]
    static let categories = [QuickFinance.Category(id: "a", name: "Housing", order: 0), QuickFinance.Category(id: "b", name: "Groceries", order: 1)]

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(spacing: 24) {
                card(topicID: 4, kindFields: ["mediaType": "movie", "shelf": "current", "progress": 40, "rating": 3.5, "tags": ["comfort watch"]])
                card(topicID: 5, kindFields: ["categories": [["id": "c1", "name": "Aerobic", "exerciseTypes": ["walking", "running"]]],
                                              "phases": [["id": "p1", "name": "Phase 1", "weeks": "6", "targets": ["c1": "12"]]]])
            }
            .frame(width: 900)
            VStack(spacing: 24) {
                card(topicID: 6, kindFields: ["days": [1, 3, 5], "items": [["id": "i1", "name": "Pigeon pose", "amount": "2 min"]]])
                card(topicID: 7, kindFields: [:])
            }
            .frame(width: 390)
        }
        .padding(24)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }

    private func card(topicID: Int, kindFields: [String: JSONValue]) -> some View {
        QuickEntryCard(topics: Self.topics, fields: [], categories: Self.categories,
                       draft: .constant(EntryDraft(topicID: topicID, kindFields: kindFields)),
                       canSave: true, isSaving: false, problem: nil, onSave: {}) {
            Image(systemName: "xmark").foregroundStyle(EntryStyle.textSecondary)
        }
    }
}
/// The Journal's parts at a phone's width, with made-up items: the tabs, media cards, a list, journal rows.
struct JournalPreview: View {
    static func card(_ id: Int, _ title: String, _ type: String, _ genre: String, rating: Double, progress: Int) -> JournalLibrary.MediaCard {
        .init(id: id, title: title, type: type, genre: genre, creator: "", rating: rating, progress: progress, shelf: "current", coverDataURL: nil, created: Date())
    }
    let cards = [card(1, "A Quiet Harbour", "movie", "Drama", rating: 4.5, progress: 30), card(2, "The Long Field", "book", "Fantasy", rating: 4, progress: 0),
                 card(3, "Lantern Street", "tv", "Mystery", rating: 5, progress: 55), card(4, "Morning Songs", "music", "Folk", rating: 3.5, progress: 0)]
    let items = [JournalLibrary.Item(id: 9, topicID: 1, topicName: "Journal", title: "A slow morning", excerpt: "Tea on the step, the light coming over the roofs.",
                                     created: Date(), tags: ["mornings"], isFavorite: true),
                 JournalLibrary.Item(id: 8, topicID: 2, topicName: "Task", title: "Return the library books", excerpt: "", created: Date(), tags: [], isFavorite: false)]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            TabStrip(tabs: JournalScreen.Tab.allCases, selection: .constant(.media), title: { $0.title }, markOnTop: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16, alignment: .top)], spacing: 16) {
                ForEach(cards) { MediaCardView(card: $0) }
            }
            DividedRows(rowPadding: 12) { ForEach(cards.prefix(2)) { MediaRowView(card: $0) } }
            SegmentTabs(tabs: JournalScreen.Tab.allCases, selection: .constant(.entries), title: { $0.title }, icon: { $0.icon })
            VStack(spacing: 12) {
                ForEach(items) { JournalEntryCard(item: $0, icon: "book.closed", excerptLines: 2, onOpen: {}, onFavorite: {}, onDelete: {}) }
            }
            JournalEntryTile(item: items[0], icon: "book.closed", onOpen: {}, onFavorite: {}).frame(width: 220)
            JournalTopicsCard(topics: [(id: 1, name: "Journal", count: 37, icon: "book.closed"), (id: 2, name: "Exercise", count: 12, icon: "figure.run"),
                                       (id: 3, name: "Goal", count: 4, icon: "target")], onTopic: { _ in }, onViewAll: {})
        }
        .padding(24)
        .frame(width: 430)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}
/// Letters' parts, wide, with made-up letters and characters.
struct LettersPreview: View {
    static let first = LetterWriter(id: LetterWriter.firstID, persona: { var p = HenryPersona(); p.name = "Rowan"; p.description = "Steady and warm, with a dry sense of humour."; return p }())
    static let second = LetterWriter(persona: { var p = HenryPersona(); p.name = "Iris"; p.romance = 0.2; p.poetry = 0.9; return p }())
    static let letters = [
        Letter(date: Date(), yourMessage: nil, text: "The morning was slow today, and I thought of you on the step with your tea.\nKeep going.\n\nRowan", favorite: true, title: "A Slow Morning"),
        Letter(date: Date().addingTimeInterval(-90000), yourMessage: nil, text: "Rest is part of the work, not a pause in it.", writerID: second.id, title: "On Rest"),
    ]

    var body: some View {
        let writers = [(writer: Self.first, name: "Rowan"), (writer: Self.second, name: "Iris")]
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 20) {
                WidgetPanel { InboxSidebar(letters: Self.letters, writers: writers, filter: .constant(.all)) }
                WidgetPanel { CharacterList(writers: writers, selected: .constant(Self.first.id), onAdd: {}, onRemove: { _ in }) }
            }
            .frame(width: 250)
            VStack(spacing: 20) {
                WidgetPanel {
                    DividedRows(rowPadding: 4) {
                        LetterRow(letter: Self.letters[0], writer: Self.first, writerName: "Rowan", isSelected: true, onFavorite: {})
                        LetterRow(letter: Self.letters[1], writer: Self.second, writerName: "Iris", isSelected: false, onFavorite: {})
                    }
                }
                CharacterProfile(writer: Self.first, name: "Rowan")
            }
            .frame(width: 420)
            LetterReader(letter: Self.letters[0], writer: Self.first, writerName: "Rowan", isHearing: false,
                         onFavorite: {}, onHear: {}, onCopy: {}, onDelete: {})
                .frame(width: 420)
        }
        .padding(24)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}
/// Characters' three columns as on a wide screen, the settings column tall (as with a long
/// description), to check the profile stays at the top.
struct CharactersLayoutPreview: View {
    var body: some View {
        let writers = [(writer: LettersPreview.first, name: "Rowan"), (writer: LettersPreview.second, name: "Iris")]
        HStack(alignment: .top, spacing: 20) {
            WidgetPanel { CharacterList(writers: writers, selected: .constant(LettersPreview.first.id), onAdd: {}, onRemove: { _ in }) }
                .fixedSize(horizontal: false, vertical: true).frame(width: 260)
            CharacterProfile(writer: LettersPreview.first, name: "Rowan").fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
            WidgetPanel { Color.white.opacity(0.04).frame(height: 1100) }.fixedSize(horizontal: false, vertical: true).frame(width: 360)
        }
        .padding(24)
        .frame(width: 1300)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}
/// Health's parts with made-up numbers: daily totals, the macro ring, a meals table, the segments.
struct HealthPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            UnderlineTabs(tabs: HealthScreen.Tab.allCases, selection: .constant(.meals), title: { $0.title })
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 0) {
                    NutrientTotalRow(label: "Calories", value: "1517", goal: "kcal", fill: 0, met: false)
                    Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
                    NutrientTotalRow(label: "Vitamin B12", value: "1.7", goal: "/ 2.4 mcg", fill: 0.7, met: false)
                    Rectangle().fill(EntryStyle.borderSubtle).frame(height: 1)
                    NutrientTotalRow(label: "Vitamin C", value: "80", goal: "/ 75 mg", fill: 1, met: true)
                }
                .chroniclesCard(padding: 22).frame(maxWidth: .infinity)
                MacroDonut(shares: HealthLibrary.macroShares(["protein": 32, "carbs": 129, "fat": 98])!).chroniclesCard(padding: 28).frame(maxWidth: .infinity)
            }
            HealthTable(columns: ["Item", "Calories", "Protein g", "Fat g"],
                        rows: [[.init(text: "Porridge with berries", detail: "Breakfast"), .init(text: "320", italic: true), .init(text: "9", italic: true), .init(text: "6")],
                               [.init(text: "Day total", bold: true), .init(text: "320", accent: true, bold: true), .init(text: "9", bold: true), .init(text: "6", bold: true)]])
                .chroniclesCard(padding: 20)
            HStack {
                JoinedSegments(choices: HealthScreen.ExerciseView.allCases, selection: .constant(.schedule)) { $0.title }
                Spacer()
                OutlinePillButton(title: "Add exercise") {}
            }
        }
        .padding(24)
        .frame(width: 1100)
        .background { ScreenBackground() }
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}
#endif

#if DEBUG && os(macOS)
/// Every avatar, round on top and shaped below, held still: to check the looks against the design.
private struct AvatarsPreview: View {
    var body: some View {
        VStack(spacing: 28) {
            ForEach(OrbAvatar.Form.allCases, id: \.self) { form in
                HStack(spacing: 28) {
                    ForEach(OrbAvatar.all.filter { avatar in avatar.form == form }) { avatar in
                        VStack(spacing: 10) {
                            OrbView(mode: .idle, size: 110, isStill: true, avatar: avatar).frame(width: 190, height: 190)
                            Text(verbatim: avatar.character.title).font(Theme.rounded(16)).foregroundStyle(Theme.text)
                        }
                    }
                }
            }
        }
        .padding(30)
        .background(Color.black)
        .environment(AppModel.shared)
        .environment(\.colorScheme, .dark)
    }
}
#endif
