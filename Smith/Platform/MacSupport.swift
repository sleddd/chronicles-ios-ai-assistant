#if os(macOS)
import AppKit
import SwiftUI
import Carbon.HIToolbox
import ServiceManagement
import Speech
import AVFoundation
import SmithCore

/// The floating, borderless glass panel (about 420 × 640) opened by the hotkey or the menu bar orb.
@MainActor
final class PanelController {
    static let shared = PanelController()
    private var panel: NSPanel?

    func toggle<Content: View>(@ViewBuilder content: () -> Content) {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        show(content: content)
    }

    func show<Content: View>(@ViewBuilder content: () -> Content) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
                            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
                            backing: .buffered, defer: false)
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isMovableByWindowBackground = true
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.standardWindowButton(.miniaturizeButton)?.isHidden = true
            p.standardWindowButton(.zoomButton)?.isHidden = true
            panel = p
        }
        guard let panel else { return }
        let host = NSHostingView(rootView: content().clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)))
        panel.contentView = host
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - 440, y: f.maxY - 660))
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func hide() { panel?.orderOut(nil) }
}

/// Just the orb, floating in the corner, for a "Hey Sam": no panel, and the app in front
/// keeps its focus. It shows what Sam is doing, and goes once Sam has been quiet a while.
@MainActor
final class OrbPanelController {
    static let shared = OrbPanelController()
    private var panel: NSPanel?
    static let side: CGFloat = 150

    func show(_ app: AppModel) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.side, height: Self.side),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.isMovableByWindowBackground = true
            p.becomesKeyOnlyIfNeeded = true
            panel = p
        }
        guard let panel else { return }
        panel.contentView = NSHostingView(rootView: FloatingOrb().environment(app))
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - Self.side - 16, y: f.maxY - Self.side - 8))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.4
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                // Shown again meanwhile: it stays
                guard let panel = self?.panel, panel.alphaValue == 0 else { return }
                panel.orderOut(nil)
            }
        })
    }

    var isShowing: Bool { panel?.isVisible == true && (panel?.alphaValue ?? 0) > 0 }
}

/// The orb for the floating panel: a click talks, a right-click opens Sam or hides it.
/// Once Sam has been idle for `quietFor` seconds, it fades away.
struct FloatingOrb: View {
    @Environment(AppModel.self) private var app
    static let quietFor: TimeInterval = 5

    var body: some View {
        TalkOrb(size: 112)
            .frame(width: OrbPanelController.side, height: OrbPanelController.side)
            .contextMenu {
                Button("Open \(app.store.settings.name)") {
                    OrbPanelController.shared.hide()
                    PanelController.shared.show { PanelView().environment(app) }
                }
                Button("Hide") { OrbPanelController.shared.hide() }
            }
            .task {
                var quietSince = Date()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    let busy = app.voice.state != .idle || app.brain.isThinking
                    if busy { quietSince = Date() }
                    else if Date().timeIntervalSince(quietSince) > Self.quietFor {
                        OrbPanelController.shared.hide()
                        return
                    }
                }
            }
    }
}

/// ⌥Space opens Smith's panel from anywhere. Carbon hotkeys work inside the sandbox
/// and need no Accessibility permission.
@MainActor
final class HotKey {
    static let shared = HotKey()
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: (@MainActor () -> Void)?

    func register(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey)) {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in HotKey.shared.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x534D5448), id: 1) // "SMTH"
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil; handler = nil
    }
}

/// Start at login, as a menu bar companion.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {}
    }
}

/// Notices the first screen wake or unlock of the day.
@MainActor
final class WakeWatcher {
    static let shared = WakeWatcher()
    /// Returns whether the greeting was started (false while Smith is locked, or it's switched off).
    var onFirstWakeOfDay: (() -> Bool)?
    private var observers: [Any] = []

    private var lastGreetingDay: (() -> String?)?

    func start(lastGreetingDay: @escaping () -> String?) {
        self.lastGreetingDay = lastGreetingDay
        // Only once the Mac is unlocked: the briefing (doses, bills) must never be read out
        // at the login screen. The screen waking counts on a Mac that asks for no password
        // (`check` looks at whether the screen is locked); otherwise the unlock notice does.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WakeWatcher.shared.check() }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WakeWatcher.shared.check() }
        })
    }

    /// The day already acted on here: the saved greeting day is only written once
    /// the briefing has finished, and a second unlock notice can arrive before that.
    private var handledDay: String?

    private func check() {
        let today = Day.key()
        guard handledDay != today, lastGreetingDay?() != today, Calendar.current.component(.hour, from: Date()) >= 4,
              !Self.screenIsLocked else { return }
        // Marked only when the greeting really started: locked this time, it gets another chance
        if onFirstWakeOfDay?() == true { handledDay = today }
    }

    /// Smith was just unlocked: the day's greeting, if it hasn't been given yet.
    func smithUnlocked() { check() }

    static var screenIsLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}

/// Optional: Smith's own wake-word listener ("Hey" and the companion's name) while he's in the menu bar.
/// Audio is handled on the Mac; nothing is sent until the phrase is heard.
///
/// It has the microphone only while Smith himself is neither listening nor speaking
/// (`hold` and `release`, from VoiceIO.onBusyChanged): two recognizers on one microphone
/// would hear each other's turn, and it would hear Smith's own voice.
@MainActor
final class WakeWordListener {
    static let shared = WakeWordListener()
    private let mic = MicInput()
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var restartTimer: Timer?
    /// Switched on. The microphone may still be let go for now (see `held`).
    private(set) var isRunning = false
    /// Smith is listening or speaking: the microphone is his until he is idle again.
    private var held = false
    private var resumeTask: Task<Void, Never>?
    private var pausedUntil: Date?
    private var fired = false
    private var waitAfterWake: Timer?
    /// Each `start` and `stop`, so a permission answer that arrives late starts nothing.
    private var starts = 0
    /// Failures in a row, each making the wait before the next try longer.
    private var failures = 0
    /// Why "Hey Smith" isn't listening, when it should be (for Settings to show).
    private(set) var problem: String?
    /// Called with whatever was said after the wake phrase (may be empty).
    var onWake: ((String) -> Void)?

    /// The companion's name as set now (Sam when none is set).
    static var name: String { CompanionName.resolved(AppModel.shared.store.settings.name) }
    /// The phrase to say, for messages: "Hey Sam".
    static var phrase: String { "Hey \(name)" }

    /// The forms of the name it answers to: the name, a pet form ("Sammy", "Sammie"), and
    /// "Smith", the app's own name.
    static func nameForms(_ name: String) -> [String] {
        let n = name.lowercased()
        var forms = [n, n + "y", n + "ie"]
        if let last = n.last, !"aeiouy".contains(last) { forms += [n + String(last) + "y", n + String(last) + "ie"] }
        return Array(Set(forms + ["smith"]))
    }

    /// Being spoken to, the last time it happened in `text`, and what was asked; nil when not.
    /// The name with a greeting before it ("hey Sam", "okay Sam", "morning Sam"), at the start
    /// of what was said or of a sentence ("Sam, …"), or at the end, set off ("…, Sam?",
    /// "thanks Sam"). A name only mentioned along the way ("I told Sam") is not being spoken to.
    /// The request is what follows the name, or, with the name at the end, what came before it.
    static func wakeRequest(in text: String, name: String) -> String? {
        let names = "(?:" + nameForms(name).map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")"
        let greet = "(?:hey|hi|hello|hiya|okay|ok|yo|oh|so|um|uh|excuse me|good morning|good afternoon|good evening|good night|morning|evening)"
        let patterns = [
            #"\b"# + greet + #"\W{0,3}\s*"# + names + #"\b"#,     // hey Sam
            #"(?:^|[.!?]\s*)"# + names + #"\b"#,                    // Sam, … (at the start)
            #"(?:,\s*|\s)"# + names + #"\W*$"#,                    // …, Sam? (at the end)
        ]
        var best: (range: Range<String.Index>, atEnd: Bool)?
        for (i, pattern) in patterns.enumerated() {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
                  let r = Range(m.range, in: text) else { continue }
            if best == nil || r.upperBound > best!.range.upperBound { best = (r, i == 2) }
        }
        guard let best else { return nil }
        let marks = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let after = String(text[best.range.upperBound...]).trimmingCharacters(in: marks)
        guard after.isEmpty, best.atEnd else { return after }
        // The name at the end: the request is the sentence before it
        let before = text[..<best.range.lowerBound]
        let start = before.lastIndex(where: { ".!?".contains($0) }).map { before.index(after: $0) } ?? before.startIndex
        return String(before[start...]).trimmingCharacters(in: marks)
    }

    func start() {
        guard !isRunning else { return }
        // Speech stays on the Mac, or it isn't listened to at all
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            problem = "On-device speech recognition isn't available on this Mac, so “\(Self.phrase)” can't listen."
            return
        }
        if let pausedUntil, pausedUntil > Date() { return }
        isRunning = true
        failures = 0
        starts += 1
        let mine = starts
        Task {
            // Asked (once) or simply read: without both, the engine would be restarted for ever to no end
            let speech = await VoiceIO.authorizeSpeech()
            let microphone = speech ? await AVAudioApplication.requestRecordPermission() : false
            guard self.starts == mine, self.isRunning else { return }
            guard speech, microphone else {
                self.isRunning = false
                self.problem = speech ? "The microphone is off for Smith (System Settings → Privacy & Security → Microphone), so “\(Self.phrase)” can't listen."
                    : "Speech Recognition is off for Smith (System Settings → Privacy & Security), so “\(Self.phrase)” can't listen."
                return
            }
            self.problem = nil
            self.begin()
        }
    }

    func stop() {
        isRunning = false
        starts += 1
        resumeTask?.cancel(); resumeTask = nil
        teardown()
    }

    /// Smith is about to listen or speak: the microphone is let go, and a phrase heard
    /// a moment ago is not handed over on top of what they are now saying.
    func hold() {
        guard !held else { return }
        held = true
        resumeTask?.cancel(); resumeTask = nil
        teardown()
    }

    /// Smith is idle again. After a short wait (a reply is often followed at once by
    /// listening), the phrase is listened for again.
    func release() {
        guard held else { return }
        held = false
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            self.resumeTask = nil
            self.begin()
        }
    }

    func pause(hours: Double = 1) {
        pausedUntil = Date().addingTimeInterval(hours * 3600)
        stop()
        pauseTimer?.invalidate()
        pauseTimer = Timer.scheduledTimer(withTimeInterval: hours * 3600, repeats: false) { _ in
            Task { @MainActor in
                // Switched off in Settings meanwhile: it stays off
                guard AppModel.shared.store.settings.macWakeWord else { return }
                WakeWordListener.shared.start()
            }
        }
    }

    private var pauseTimer: Timer?

    /// Which recognition request is the current one. A cancelled request still reports
    /// (as a failure); acting on that would cancel its replacement, whose failure would
    /// cancel the next, restarting the microphone over and over.
    private var round = 0

    /// The microphone and the recognizer let go. Whether it is switched on is untouched.
    private func teardown() {
        round += 1   // whatever the old request still reports is ignored
        restartTimer?.invalidate(); restartTimer = nil
        // Stopped just after the phrase was heard: nothing is handed over a moment later
        waitAfterWake?.invalidate(); waitAfterWake = nil
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        mic.stop()
    }

    /// A fresh request on the microphone, replacing any there was. Nothing while it is
    /// switched off or held.
    private func begin() {
        guard isRunning, !held, let recognizer else { return }
        teardown()
        let mine = round
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        req.contextualStrings = [Self.phrase, Self.name, "Okay \(Self.name)", "Hey Smith", "Smith"]
        do {
            try mic.start(bufferSize: 2048, block: VoiceIO.tap(req) { @Sendable _ in })
        } catch {
            let none = (error as? MicInput.Problem) == .noMicrophone
            retryLater(why: none ? "“\(Self.phrase)” can't find a microphone." : "“\(Self.phrase)” couldn't start the microphone.")
            return
        }
        request = req
        fired = false
        task = recognizer.recognitionTask(with: req, resultHandler: VoiceIO.results { @Sendable [weak self] transcript, _, failed in
            Task { @MainActor in
                guard let self, self.round == mine, self.isRunning else { return }
                if let text = transcript?.lowercased() {
                    // Words are arriving: it works
                    if !text.isEmpty { self.failures = 0; self.problem = nil }
                    if let after = Self.wakeRequest(in: text, name: Self.name) {
                        self.fired = true
                        // Give them a moment to finish the sentence, then hand it over.
                        self.waitAfterWake?.invalidate()
                        self.waitAfterWake = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: false) { _ in
                            Task { @MainActor in
                                // Stopped or held meanwhile (the timer was dropped, or this is a later round): nothing is handed over
                                guard self.round == mine, self.isRunning else { return }
                                self.stop()
                                self.onWake?(after)
                            }
                        }
                    } else if self.fired {
                        // What followed shows the name was only mentioned ("I told Sam… about it"): not woken after all
                        self.fired = false
                        self.waitAfterWake?.invalidate(); self.waitAfterWake = nil
                    }
                }
                guard let failed, !self.fired else { return }
                if failed.isNoSpeech {
                    // An ordinary silence ended the request: start again after a breath, not in a tight loop
                    self.round += 1
                    let next = self.round
                    try? await Task.sleep(for: .seconds(1))
                    if self.round == next { self.begin() }
                } else {
                    self.retryLater(why: "“\(Self.phrase)” couldn't listen. Apple said: \(failed.text) (\(failed.code))")
                }
            }
        })
        // Recycle the recognizer regularly so it doesn't build up a long transcript.
        restartTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { _ in
            Task { @MainActor in
                let me = WakeWordListener.shared
                if me.round == mine, !me.fired { me.begin() }
            }
        }
    }

    /// Something is wrong (no microphone, speech-to-text failing): let go, and try again
    /// after a wait that doubles each time, up to a minute, instead of every second.
    private func retryLater(why: String) {
        teardown()
        failures += 1
        problem = why
        let wait = min(60, pow(2, Double(min(failures, 6))))
        let mine = round
        restartTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { _ in
            Task { @MainActor in
                let me = WakeWordListener.shared
                if me.round == mine { me.begin() }
            }
        }
    }
}
#endif
