import AppIntents
import SwiftUI
import SmithCore

/// "Good morning, Smith" — the morning briefing, spoken by Siri.
struct GoodMorningIntent: AppIntent {
    static let title: LocalizedStringResource = "Morning briefing"
    // Never from a locked device: what Smith says back is personal
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let description = IntentDescription("Smith greets you and tells you about your day.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppModel.shared
        // Off for now, with the other assistant features
        guard AppModel.briefingAvailable else {
            return .result(dialog: IntentDialog(stringLiteral: "The morning briefing is off for now."))
        }
        app.chronicles.checkAutoLock()
        let unlocked = app.chronicles.isUnlocked
        if unlocked { await app.weather.refresh(fahrenheit: app.store.settings.fahrenheit) }
        let goal = app.store.settings.goalMentionInBriefing ? ", plus a plain mention of a goal in progress" : ""
        let text = await app.brain.oneShot("""
            [Morning briefing, read aloud by Siri] Greet them warmly, then the time, the weather, today's events and \
            planned tasks, deadlines, bills due soon, medication doses and their top priority\(goal). Keep it short.
            """)
        // Only a real briefing counts as the day's greeting
        if unlocked { app.store.updateLocalSettings { settings in settings.lastGreetingDay = Day.key() } }
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

/// "Ask Smith …"
struct AskSmithIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Smith"
    // Never from a locked device: what Smith says back is personal
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let description = IntentDescription("Ask Smith anything.")

    @Parameter(title: "Question", requestValueDialog: "What would you like to ask?")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = await AppModel.shared.brain.oneShot(question)
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

/// "What's on my day?"
struct WhatsOnMyDayIntent: AppIntent {
    static let title: LocalizedStringResource = "What's on my day"
    // Never from a locked device: what Smith says back is personal
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let description = IntentDescription("Smith tells you what's planned today.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = await AppModel.shared.brain.oneShot("What's on my day today? Keep it brief, it will be read aloud.")
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

/// Opens Smith listening, in a hands-free conversation. Link this to a "Hey Sam" Vocal Shortcut.
struct TalkToSmithIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Smith"
    // Never from a locked device: what Smith says back is personal
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let description = IntentDescription("Opens Smith, already listening.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        let app = AppModel.shared
        #if os(macOS)
        PanelController.shared.show { PanelView().environment(app) }
        #endif
        // Give the window a moment, then start listening.
        try? await Task.sleep(for: .milliseconds(400))
        app.listenOnce()
        // A conversation only once Smith really is listening. Locked, no permission, or no
        // microphone: it never starts, and the next thing they do is not treated as one.
        for _ in 0..<30 where app.voice.state != .listening { try? await Task.sleep(for: .milliseconds(100)) }
        // Woken by voice: hands-free, so after each reply Sam listens again by itself
        if app.voice.state == .listening { app.brain.conversationMode = true; app.handsFree = true }
        return .result()
    }
}

/// "A letter" (signed with whatever name you chose for your letters)
struct LetterFromHenryIntent: AppIntent {
    static let title: LocalizedStringResource = "A letter"
    // Never from a locked device: what Smith says back is personal
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let description = IntentDescription("Writes you a letter.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try await HenryWriter.write(store: AppModel.shared.store, message: nil).text
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct SmithShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GoodMorningIntent(), phrases: ["Good morning, \(.applicationName)", "\(.applicationName) morning briefing"],
                    shortTitle: "Morning briefing", systemImageName: "sun.max")
        AppShortcut(intent: AskSmithIntent(), phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question"],
                    shortTitle: "Ask Smith", systemImageName: "bubble.left")
        AppShortcut(intent: WhatsOnMyDayIntent(), phrases: ["What's on my day in \(.applicationName)", "\(.applicationName), what's on my day"],
                    shortTitle: "What's on my day", systemImageName: "calendar")
        // "Hey Smith" as a spoken phrase is the Mac's (Vocal Shortcuts); the iPad has no way to wake him by voice
        #if os(macOS)
        AppShortcut(intent: TalkToSmithIntent(), phrases: ["Talk to \(.applicationName)", "Hey \(.applicationName)"],
                    shortTitle: "Talk to Smith", systemImageName: "waveform")
        #else
        AppShortcut(intent: TalkToSmithIntent(), phrases: ["Talk to \(.applicationName)"],
                    shortTitle: "Talk to Smith", systemImageName: "waveform")
        #endif
        AppShortcut(intent: LetterFromHenryIntent(), phrases: ["A letter from \(.applicationName)", "\(.applicationName), write me a letter"],
                    shortTitle: "A letter", systemImageName: "envelope.open")
    }
}
