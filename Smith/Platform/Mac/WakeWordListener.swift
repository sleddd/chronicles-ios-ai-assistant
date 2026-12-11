#if os(macOS)
import AppKit
import SwiftUI
import Speech
import AVFoundation
import SmithCore

/// Optional: Smith's own wake-word listener ("Hey" and the companion's name) while he's in the menu bar.
/// Audio is handled on the Mac; nothing is sent until the phrase is heard.
///
/// It has the microphone only while Smith himself is neither listening nor speaking
/// (`hold` and `release`, from VoiceIO.onBusyChanged): two recognizers on one microphone
/// would hear each other's turn, and it would hear Smith's own voice.
@MainActor
final class WakeWordListener {
    static let shared = WakeWordListener()
    private let microphone = MicInput()
    /// The microphone feeds whichever request is current, so a request is replaced without
    /// the microphone being stopped (and without a gap where the phrase could be missed).
    private let requestBox = VoiceIO.RequestBox()
    /// The quietest the microphone has been lately (the room), and when sound well above it
    /// last arrived: someone speaking up, not a hum or a late transcript of far-off sound.
    private var roomLevel: Float = 1
    private var lastLoudSound = Date.distantPast
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var restartTimer: Timer?
    /// Switched on. The microphone may still be let go for now (see `held`).
    private(set) var isRunning = false
    /// Smith is listening or speaking: the microphone is his until he is idle again.
    private var held = false
    private var resumeTask: Task<Void, Never>?
    /// "Pause for 1 hour" from the menu bar: until then it starts only when turned on by choice.
    private(set) var pausedUntil: Date?
    /// The phrase was heard in the current request, and is about to be handed over.
    private var wakeHeard = false
    private var waitAfterWake: Timer?
    /// Each `start` and `stop`, so a permission answer that arrives late starts nothing.
    private var startCount = 0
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
        let lowered = name.lowercased()
        var forms = [lowered, lowered + "y", lowered + "ie"]
        if let last = lowered.last, !"aeiouy".contains(last) { forms += [lowered + String(last) + "y", lowered + String(last) + "ie"] }
        return Array(Set(forms + ["smith"]))
    }

    /// Being spoken to, the last time it happened in `text`, and what was asked; nil when not.
    /// The name with a greeting before it ("hey Sam", "okay Sam", "morning Sam"), at the start
    /// of what was said or of a sentence ("Sam, …"), or at the end, set off ("…, Sam?",
    /// "thanks Sam"). A name only mentioned along the way ("I told Sam") is not being spoken to.
    /// The request is what follows the name, or, with the name at the end, what came before it.
    static func wakeRequest(in text: String, name: String) -> String? {
        var latestCall: (range: Range<String.Index>, atEnd: Bool)?
        for (patternIndex, expression) in wakeExpressions(for: name).enumerated() {
            guard let match = expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
                  let matchRange = Range(match.range, in: text) else { continue }
            let isLater = latestCall.map { earlier in matchRange.upperBound > earlier.range.upperBound } ?? true
            if isLater { latestCall = (matchRange, patternIndex == endOfSentencePatternIndex) }
        }
        guard let latestCall else { return nil }
        let marks = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let afterName = String(text[latestCall.range.upperBound...]).trimmingCharacters(in: marks)
        guard afterName.isEmpty, latestCall.atEnd else { return afterName }
        // The name at the end: the request is the sentence before it
        let beforeName = text[..<latestCall.range.lowerBound]
        let sentenceStart = beforeName.lastIndex(where: { character in ".!?".contains(character) }).map { endMark in beforeName.index(after: endMark) } ?? beforeName.startIndex
        return String(beforeName[sentenceStart...]).trimmingCharacters(in: marks)
    }

    /// Which of the patterns below is the name at the end ("…, Sam?").
    private static let endOfSentencePatternIndex = 2

    /// The three ways of being called, compiled once per name (a partial transcript arrives
    /// many times a second; compiling them each time is wasted work).
    private static var compiledWakeExpressions: (name: String, expressions: [NSRegularExpression])?

    private static func wakeExpressions(for name: String) -> [NSRegularExpression] {
        if let compiledWakeExpressions, compiledWakeExpressions.name == name { return compiledWakeExpressions.expressions }
        let names = "(?:" + nameForms(name).map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")"
        let greeting = "(?:hey|hi|hello|hiya|okay|ok|yo|oh|so|um|uh|excuse me|good morning|good afternoon|good evening|good night|morning|evening)"
        let patterns = [
            #"\b"# + greeting + #"\W{0,3}\s*"# + names + #"\b"#,     // hey Sam
            // Sam, … (at the start): only when the name stands apart (a comma, a question mark, the end),
            // so a sentence that merely begins with the name ("Smith said it was…") is not a call
            #"(?:^|[.!?]\s*)"# + names + #"(?=\s*[,!?]|\W*$)"#,
            #"(?:,\s*|\s)"# + names + #"\W*$"#,                       // …, Sam? (at the end)
        ]
        let expressions = patterns.compactMap { pattern in try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) }
        compiledWakeExpressions = (name, expressions)
        return expressions
    }

    /// Turned on by choice (Settings): a pause from the menu bar is over.
    func start() {
        pausedUntil = nil
        pauseTimer?.invalidate(); pauseTimer = nil
        startUnlessPaused()
    }

    /// Started by Smith itself (at launch, after a conversation, when a pause ends): not while paused.
    func startUnlessPaused() {
        guard !isRunning else { return }
        // Speech stays on the Mac, or it isn't listened to at all
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            problem = "On-device speech recognition isn't available on this Mac, so “\(Self.phrase)” can't listen."
            return
        }
        if let pausedUntil, pausedUntil > Date() { return }
        pausedUntil = nil
        isRunning = true
        failures = 0
        startCount += 1
        let thisStart = startCount
        Task {
            // Asked (once) or simply read: without both, the engine would be restarted for ever to no end
            let speech = await VoiceIO.authorizeSpeech()
            let microphone = speech ? await AVAudioApplication.requestRecordPermission() : false
            guard self.startCount == thisStart, self.isRunning else { return }
            guard speech, microphone else {
                self.isRunning = false
                // It isn't listening, so the setting must not say it is: switched on again by choice
                AppModel.shared.store.updateLocalSettings { settings in settings.macWakeWord = false }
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
        startCount += 1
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
            try? await Task.sleep(for: Self.resumeDelay)
            guard !Task.isCancelled, let self else { return }
            self.resumeTask = nil
            self.begin()
        }
    }

    func pause(hours: Double = 1) {
        let pauseSeconds = hours * 3600
        pausedUntil = Date().addingTimeInterval(pauseSeconds)
        stop()
        pauseTimer?.invalidate()
        pauseTimer = Timer.scheduledTimer(withTimeInterval: pauseSeconds, repeats: false) { _ in
            Task { @MainActor in
                // Switched off in Settings meanwhile: it stays off
                guard AppModel.shared.store.settings.macWakeWord else { return }
                WakeWordListener.shared.startUnlessPaused()
            }
        }
    }

    private var pauseTimer: Timer?

    /// Which recognition request is the current one. A cancelled request still reports
    /// (as a failure); acting on that would cancel its replacement, whose failure would
    /// cancel the next, restarting the microphone over and over.
    private var requestGeneration = 0

    /// The microphone and the recognizer let go. Whether it is switched on is untouched.
    private func teardown() {
        requestGeneration += 1   // whatever the old request still reports is ignored
        restartTimer?.invalidate(); restartTimer = nil
        // Stopped just after the phrase was heard: nothing is handed over a moment later
        waitAfterWake?.invalidate(); waitAfterWake = nil
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        requestBox.set(nil)
        microphone.stop()
    }

    /// A buffer's loudness: tracks the room and notes sound well above it.
    private func heardSound(_ soundLevel: Float) {
        // The room's level drifts up slowly (so a quiet moment doesn't set it for good) and drops at once
        roomLevel = min(soundLevel, roomLevel * Self.roomLevelDrift + Self.roomLevelFloorStep)
        if soundLevel > max(Self.loudSoundMinimum, roomLevel * Self.loudAboveRoom) { lastLoudSound = Date() }
    }

    private static let roomLevelDrift: Float = 1.002
    private static let roomLevelFloorStep: Float = 0.0001
    /// Sound at least this loud, and this many times the room's level, is someone speaking up.
    private static let loudSoundMinimum: Float = 0.06
    private static let loudAboveRoom: Float = 3
    /// A wake phrase counts only if someone spoke up within this many seconds of it.
    private static let spokeUpWithin: TimeInterval = 3
    /// After the phrase, a moment for them to finish the sentence before it is handed over.
    private static let finishSentenceWait: TimeInterval = 1.4
    /// The recognizer is recycled this often, so it doesn't build up a long transcript.
    private static let recycleInterval: TimeInterval = 45
    /// A breath between one silent request ending and the next starting.
    private static let afterSilenceDelay = Duration.milliseconds(300)
    /// After Smith is idle again, before listening for the phrase (a reply is often followed at once by listening).
    private static let resumeDelay = Duration.seconds(1.5)
    /// The longest wait between tries after a failure, in seconds, and the most doublings.
    private static let longestRetryWait: Double = 60
    private static let mostRetryDoublings = 6
    private static let microphoneBufferSize: AVAudioFrameCount = 2048

    /// Listening for the phrase. With the microphone already running on the right input, only
    /// the recognition request is replaced; otherwise the microphone is started too. Nothing
    /// while it is switched off or held.
    private func begin() {
        guard isRunning, !held else { return }
        if !microphone.isCurrent {
            teardown()
            roomLevel = 1
            microphone.onConfigurationChange = { [weak self] in
                // The input changed under the engine (it stops itself): put it back
                guard let self, self.isRunning, !self.held, !self.microphone.isCurrent else { return }
                self.begin()
            }
            let sharedRequestBox = requestBox
            do {
                try microphone.start(bufferSize: Self.microphoneBufferSize, block: VoiceIO.tap(sharedRequestBox) { @Sendable [weak self] soundLevel in
                    Task { @MainActor in self?.heardSound(soundLevel) }
                })
            } catch {
                let noMicrophone = (error as? MicInput.Problem) == .noMicrophone
                retryLater(why: noMicrophone ? "“\(Self.phrase)” can't find a microphone." : "“\(Self.phrase)” couldn't start the microphone.")
                return
            }
        }
        newRequest()
    }

    /// A fresh recognition request in place of the current one, on the running microphone.
    private func newRequest() {
        guard let recognizer else { return }
        // What the old request still reports as it ends is ignored; nothing handed over a moment later
        requestGeneration += 1
        restartTimer?.invalidate(); restartTimer = nil
        waitAfterWake?.invalidate(); waitAfterWake = nil
        let thisGeneration = requestGeneration
        let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        recognitionRequest.requiresOnDeviceRecognition = true
        recognitionRequest.shouldReportPartialResults = true
        // Punctuation lets a bare "Sam, …" be told from a sentence that merely begins with the name
        recognitionRequest.addsPunctuation = true
        recognitionRequest.contextualStrings = [Self.phrase, Self.name, "Okay \(Self.name)", "Hey Smith", "Smith"]
        let oldTask = task, oldRequest = request
        request = recognitionRequest
        requestBox.set(recognitionRequest, replayLost: true)
        oldTask?.cancel()
        oldRequest?.endAudio()
        wakeHeard = false
        let requestID = ObjectIdentifier(recognitionRequest)
        let sharedRequestBox = requestBox
        task = recognizer.recognitionTask(with: recognitionRequest, resultHandler: VoiceIO.results(ended: { @Sendable in sharedRequestBox.ended(requestID) }) { @Sendable [weak self] transcript, _, failed in
            Task { @MainActor in
                guard let self, self.requestGeneration == thisGeneration, self.isRunning else { return }
                if let text = transcript?.lowercased() {
                    // Words are arriving: it works
                    if !text.isEmpty { self.failures = 0; self.problem = nil }
                    // Heard as a call only if someone spoke up just now: a transcript of far-off sound
                    // (a television across the room, a late echo) arrives without that
                    let spokeUp = Date().timeIntervalSince(self.lastLoudSound) < Self.spokeUpWithin
                    if spokeUp, let request = Self.wakeRequest(in: text, name: Self.name) {
                        self.wakeHeard = true
                        // Give them a moment to finish the sentence, then hand it over.
                        self.waitAfterWake?.invalidate()
                        self.waitAfterWake = Timer.scheduledTimer(withTimeInterval: Self.finishSentenceWait, repeats: false) { _ in
                            Task { @MainActor in
                                // Stopped or held meanwhile (the timer was dropped, or this is a later request): nothing is handed over
                                guard self.requestGeneration == thisGeneration, self.isRunning else { return }
                                self.stop()
                                self.onWake?(request)
                            }
                        }
                    } else if self.wakeHeard, Self.wakeRequest(in: text, name: Self.name) == nil {
                        // What followed shows the name was only mentioned ("I told Sam… about it"): not woken after all
                        self.wakeHeard = false
                        self.waitAfterWake?.invalidate(); self.waitAfterWake = nil
                    }
                }
                guard let failed, !self.wakeHeard else { return }
                if failed.isNoSpeech {
                    // An ordinary silence ended the request: another one on the same microphone,
                    // after a breath so a fault can't make this a tight loop
                    try? await Task.sleep(for: Self.afterSilenceDelay)
                    if self.requestGeneration == thisGeneration { self.begin() }
                } else {
                    self.retryLater(why: "“\(Self.phrase)” couldn't listen. Apple said: \(failed.text) (\(failed.code))")
                }
            }
        })
        // Recycle the recognizer regularly so it doesn't build up a long transcript.
        restartTimer = Timer.scheduledTimer(withTimeInterval: Self.recycleInterval, repeats: false) { _ in
            Task { @MainActor in
                let listener = WakeWordListener.shared
                if listener.requestGeneration == thisGeneration, !listener.wakeHeard { listener.begin() }
            }
        }
    }

    /// Something is wrong (no microphone, speech-to-text failing): let go, and try again
    /// after a wait that doubles each time, up to a minute, instead of every second.
    private func retryLater(why: String) {
        teardown()
        failures += 1
        problem = why
        let wait = min(Self.longestRetryWait, pow(2, Double(min(failures, Self.mostRetryDoublings))))
        let thisGeneration = requestGeneration
        restartTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { _ in
            Task { @MainActor in
                let listener = WakeWordListener.shared
                if listener.requestGeneration == thisGeneration { listener.begin() }
            }
        }
    }
}

#endif
