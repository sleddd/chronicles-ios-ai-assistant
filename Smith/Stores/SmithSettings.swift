import Foundation
import SmithCore

/// Everything the person chooses in Settings. Synced between devices as one blob.
enum WeatherSource: String, Codable, CaseIterable {
    case chronicles, device, city
    var label: String {
        switch self { case .chronicles: "Home city from Chronicles"; case .device: "This device’s location"; case .city: "A city I choose" }
    }
}

struct SmithSettings: Codable, Equatable {
    var name = CompanionName.fallback
    var model: ClaudeModel = .sonnet
    /// Which AI writes Smith's replies; OpenAI and Gemini use the model chosen for each.
    var aiProvider: AIProvider = .anthropic
    var openAIModel = ""
    var geminiModel = ""
    var smithVoiceID: String?
    var henryVoiceID: String?
    var speechRate: Float = 0.5
    /// ElevenLabs voices (your own key) instead of Apple's.
    var useElevenLabs = false
    var elevenModel: ElevenLabs.Model = .v4Turbo
    /// How freely the ElevenLabs voice moves with what is said (laughs, sighs, tone).
    var elevenExpression: ElevenLabs.Expression = .expressive
    var elevenSmithVoice: String?
    var elevenHenryVoice: String?
    /// Speak replies to typed messages too.
    var speakTypedReplies = true
    var muted = false
    /// How the companion looks (an OrbAvatar id); nil for the standard orb.
    var orbAvatarID: String?
    /// The companion's linguistic voice: an id in the linguistic personality library, nil for none.
    /// Separate from its name, memory and spoken voice, so changing one never replaces the others.
    var linguisticProfileID: String?
    /// The library version the voice was chosen from.
    var linguisticLibraryVersion: String?
    /// The first-run voice choice was answered (a voice chosen, or skipped), so it isn't asked again.
    var voiceStyleOnboardingDone = false
    /// The first-run companion questionnaire was answered (a companion kept) or skipped, so it
    /// isn't offered again on its own; it can still be taken from Settings.
    var companionQuestionnaireDone = false
    /// Seconds of silence before Smith decides you're done talking.
    /// (Kept under a new name so the earlier 3 seconds, and "until I tap", give way to the shorter wait.)
    var sendAfterPause: Double = 2
    var fahrenheit = Locale.current.measurementSystem == .us
    /// Where the weather is for: Chronicles' home city, this device's location, or a city typed here.
    var weatherSource: WeatherSource = .chronicles
    var weatherCity: HomePlace?
    /// The home city last read from Chronicles (so the weather still works while locked).
    var chroniclesHome: HomePlace?
    /// The wallpaper chosen in Chronicles, last read (nil: none), so it shows while locked too.
    var chroniclesWallpaper: String?
    /// The account's sealed "Don't share with AI" choices as last opened, and whose they
    /// are. Kept so that a server which stops sending them can't make Smith forget them.
    var chroniclesPrivacy: JSONValue?
    var chroniclesPrivacyAccount: String?
    /// The highest revision seen of the account's AI key setting (an older one is a replay).
    var chroniclesAIConfigRev: Double = 0

    var journalMode: JournalShareMode = .general
    /// Chronicles topic ids never mentioned (left out of the journal digest).
    var neverMentionTopics: Set<String> = []
    /// Bill ids named just "a bill".
    var privateBills: Set<String> = []
    /// Privacy moved to Chronicles: Smith's own choices above were cleared once.
    var privacyFromChronicles = false

    var memoryEnabled = true
    /// What each reply may recall when it fits: saved memories, past conversations, their Chronicles entries.
    var referenceSavedMemories = true
    var referenceChatHistory = true
    var referenceChroniclesEntries = true
    /// The last dream (memory gone back over and tidied): when, and what it did.
    var lastDream: DreamReport?
    /// When they last said something to the companion: so a conversation later the same day carries on, not starts over.
    var lastSpokeAt: Date?
    /// Each chat's transcript is saved to Chronicles (the Journal) when it closes.
    var saveChatsToChronicles = true
    var concerns = ConcernSettings()
    var freshness = Freshness.Settings()
    var goalMentionInBriefing = true

    var henry = HenryPersona()
    /// The first writer's picture (one of Chronicles' wallpapers). Optional, so settings saved before it still open.
    var firstWriterWallpaper: String?
    /// The other letter writers, after the first (`henry`). Optional, so settings saved before them still open.
    var letterWriters: [LetterWriter]?
    /// Letters were first signed "Henry"; that default moved to the assistant's own name.
    var lettersRenamed = false
    /// The leftover "Henry" was cleared a second time (some devices kept it).
    var lettersNameReset = false

    /// Every letter writer, the first (the one there always was) first.
    var writers: [LetterWriter] {
        get { [LetterWriter(id: LetterWriter.firstID, persona: henry, wallpaperID: firstWriterWallpaper)] + (letterWriters ?? []) }
        set {
            if let first = newValue.first(where: { writer in writer.id == LetterWriter.firstID }) { henry = first.persona; firstWriterWallpaper = first.wallpaperID }
            let others = newValue.filter { writer in writer.id != LetterWriter.firstID }
            letterWriters = others.isEmpty ? nil : others
        }
    }

    /// A writer by id (the first when it's unknown, so a letter from a writer since removed still has one).
    func writer(_ id: UUID?) -> LetterWriter { writers.first { writer in writer.id == id } ?? writers[0] }

    /// Who signs a writer's letters: their chosen name, or the assistant's own.
    func signature(of writer: LetterWriter) -> String {
        let chosenName = writer.persona.name.trimmingCharacters(in: .whitespaces)
        return chosenName.isEmpty ? name : chosenName
    }

    /// Who signs the letters: the name chosen for them, or the assistant's own name.
    var letterName: String {
        let chosenName = henry.name.trimmingCharacters(in: .whitespaces)
        return chosenName.isEmpty ? name : chosenName
    }

    /// Chronicles sign-in: the email and server are remembered; the password never is.
    var chroniclesEmail: String?
    var chroniclesServer: String?
    /// Lock after this many idle minutes (0 = only when you lock or quit).
    var autoLockMinutes = 30
    /// Use the Anthropic key saved in Chronicles (In-App AI) instead of one saved in Smith.
    var useChroniclesAIKey = true
    /// Unlock with Face ID / Touch ID within the same Chronicles session.
    var quickUnlock = false

    /// Words and phrases Smith must never use, added by the person (on top of the built-in list).
    var customBannedPhrases: [String] = []
    /// Words the request log looks for in replies (Settings → Request log). Never sent to Claude.
    var watchWords: [String] = []
    var bannedPhrases: [String] { BannedPhrases.all + customBannedPhrases.filter { phrase in !phrase.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// The stats card on the home screen can be hidden.
    var statsHidden = false
    /// Home's widgets switched off in Settings → Home widgets (HomeWidget raw values).
    var hiddenHomeWidgets: [String] = []
    /// The accent chosen in Chronicles (a hex colour as Chronicles saves it), kept so it shows from the start.
    var chroniclesAccent: String?

    var macWakeWord = false
    /// Mac: Smith's icon in the menu bar (off until chosen; ⌥Space and the Dock work without it).
    var showMenuBarIcon = false
    /// iPad: listen through connected headphones' microphone (the usual), or through the iPad's
    /// own so the headphones keep their better playing sound.
    var useHeadsetMicrophone = true
    var greetOnWake = true
    var lastGreetingDay: String?

    /// Every personal file has been sealed again under the vault key, bound to its name: one
    /// still under the old device key is no longer accepted (see `EncryptedFile.acceptsLegacyDeviceKey`).
    var vaultFilesNameBound = false

    var updatedAt = Date.distantPast
}

/// Decodes saved JSON on top of the current defaults, so adding a new setting
/// (or field) in an update never wipes what was saved before.
nonisolated enum Tolerant {
    static func decode<T: Codable>(_ type: T.Type, from data: Data, defaults: T) -> T? {
        guard let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)),
              let saved = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let whole = decoded(T.self, merge(base, saved)) { return whole }
        // One saved value no longer fits (an option an update renamed or removed, say):
        // that value alone goes back to its default, and everything else saved is kept
        guard var kept = base as? [String: Any], let savedFields = saved as? [String: Any] else { return nil }
        for (field, savedValue) in savedFields.sorted(by: { earlier, later in earlier.key < later.key }) {
            var trial = kept
            trial[field] = trial[field].map { defaultValue in merge(defaultValue, savedValue) } ?? savedValue
            if decoded(T.self, trial) != nil { kept = trial }
        }
        return decoded(T.self, kept)
    }

    private static func decoded<T: Decodable>(_ type: T.Type, _ object: Any) -> T? {
        guard JSONSerialization.isValidJSONObject(object), let json = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? JSONDecoder().decode(T.self, from: json)
    }

    private static func merge(_ base: Any, _ saved: Any) -> Any {
        guard var merged = base as? [String: Any], let savedFields = saved as? [String: Any] else { return saved }
        for (field, savedValue) in savedFields { merged[field] = merged[field].map { defaultValue in merge(defaultValue, savedValue) } ?? savedValue }
        return merged
    }
}
