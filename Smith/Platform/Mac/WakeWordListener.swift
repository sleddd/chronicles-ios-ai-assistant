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
    private let box = VoiceIO.RequestBox()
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
        let names = "(?:" + nameForms(name).map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")"
        let greet = "(?:hey|hi|hello|hiya|okay|ok|yo|oh|so|um|uh|excuse me|good morning|good afternoon|good evening|good night|morning|evening)"
        let patterns = [
            #"\b"# + greet + #"\W{0,3}\s*"# + names + #"\b"#,     // hey Sam
            // Sam, … (at the start): only when the name stands apart (a comma, a question mark, the end),
            // so a sentence that merely begins with the name ("Smith said it was…") is not a call
            #"(?:^|[.!?]\s*)"# + names + #"(?=\s*[,!?]|\W*$)"#,
            #"(?:,\s*|\s)"# + names + #"\W*$"#,                    // …, Sam? (at the end)
        ]
        var best: (range: Range<String.Index>, atEnd: Bool)?
        for (patternIndex, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
                  let matchRange = Range(match.range, in: text) else { continue }
            if best == nil || matchRange.upperBound > best!.range.upperBound { best = (matchRange, patternIndex == 2) }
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
                // It isn't listening, so the setting must not say it is: switched on again by choice
                AppModel.shared.store.updateLocalSettings { $0.macWakeWord = false }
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
        box.set(nil)
        microphone.stop()
    }

    /// A buffer's loudness: tracks the room and notes sound well above it.
    private func heardSound(_ soundLevel: Float) {
        roomLevel = min(soundLevel, roomLevel * 1.002 + 0.0001)
        if soundLevel > max(0.06, roomLevel * 3) { lastLoudSound = Date() }
    }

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
            let sharedBox = box
            do {
                try microphone.start(bufferSize: 2048, block: VoiceIO.tap(sharedBox) { @Sendable [weak self] soundLevel in
                    Task { @MainActor in self?.heardSound(soundLevel) }
                })
            } catch {
                let none = (error as? MicInput.Problem) == .noMicrophone
                retryLater(why: none ? "“\(Self.phrase)” can't find a microphone." : "“\(Self.phrase)” couldn't start the microphone.")
                return
            }
        }
        newRequest()
    }

    /// A fresh recognition request in place of the current one, on the running microphone.
    private func newRequest() {
        guard let recognizer else { return }
        // What the old request still reports as it ends is ignored; nothing handed over a moment later
        round += 1
        restartTimer?.invalidate(); restartTimer = nil
        waitAfterWake?.invalidate(); waitAfterWake = nil
        let mine = round
        let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        recognitionRequest.requiresOnDeviceRecognition = true
        recognitionRequest.shouldReportPartialResults = true
        // Punctuation lets a bare "Sam, …" be told from a sentence that merely begins with the name
        recognitionRequest.addsPunctuation = true
        recognitionRequest.contextualStrings = [Self.phrase, Self.name, "Okay \(Self.name)", "Hey Smith", "Smith"]
        let oldTask = task, oldRequest = request
        request = recognitionRequest
        box.set(recognitionRequest, replayLost: true)
        oldTask?.cancel()
        oldRequest?.endAudio()
        fired = false
        let requestID = ObjectIdentifier(recognitionRequest)
        let sharedBox = box
        task = recognizer.recognitionTask(with: recognitionRequest, resultHandler: VoiceIO.results(ended: { @Sendable in sharedBox.ended(requestID) }) { @Sendable [weak self] transcript, _, failed in
            Task { @MainActor in
                guard let self, self.round == mine, self.isRunning else { return }
                if let text = transcript?.lowercased() {
                    // Words are arriving: it works
                    if !text.isEmpty { self.failures = 0; self.problem = nil }
                    // Heard as a call only if someone spoke up just now: a transcript of far-off sound
                    // (a television across the room, a late echo) arrives without that
                    let spokeUp = Date().timeIntervalSince(self.lastLoudSound) < 3
                    if spokeUp, let after = Self.wakeRequest(in: text, name: Self.name) {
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
                    } else if self.fired, Self.wakeRequest(in: text, name: Self.name) == nil {
                        // What followed shows the name was only mentioned ("I told Sam… about it"): not woken after all
                        self.fired = false
                        self.waitAfterWake?.invalidate(); self.waitAfterWake = nil
                    }
                }
                guard let failed, !self.fired else { return }
                if failed.isNoSpeech {
                    // An ordinary silence ended the request: another one on the same microphone,
                    // after a breath so a fault can't make this a tight loop
                    try? await Task.sleep(for: .milliseconds(300))
                    if self.round == mine { self.begin() }
                } else {
                    self.retryLater(why: "“\(Self.phrase)” couldn't listen. Apple said: \(failed.text) (\(failed.code))")
                }
            }
        })
        // Recycle the recognizer regularly so it doesn't build up a long transcript.
        restartTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { _ in
            Task { @MainActor in
                let listener = WakeWordListener.shared
                if listener.round == mine, !listener.fired { listener.begin() }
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
                let listener = WakeWordListener.shared
                if listener.round == mine { listener.begin() }
            }
        }
    }
}

#endif
