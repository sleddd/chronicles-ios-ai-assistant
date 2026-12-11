import Foundation
import AVFoundation
import Speech
import Observation
import SmithCore

/// Listening (on-device speech recognition) and speaking (Apple voices, or ElevenLabs).
///
/// This file holds what shares `state`: listening, the speech queue with its two
/// back-ends, and the audio session. Beside it:
///  - MicInput.swift: the microphone engine and its tap
///  - SpeechCapture.swift: what Apple's audio and speech threads call into
///  - VoiceText.swift: text in and out of speech, and the list of voices
@MainActor @Observable
final class VoiceIO: NSObject {
    enum State: Equatable { case idle, listening, speaking }
    private(set) var state: State = .idle
    /// 0…1, for the orb's ripple while listening and swirl while speaking.
    private(set) var level: Float = 0
    /// Sound is coming out right now: an ElevenLabs piece playing, or Apple's voice saying an
    /// utterance. False while the audio is still on its way, or between pieces, so the mouth
    /// moves only with the voice.
    private(set) var sounding = false
    /// Listening, and the microphone's sound has started to arrive: a word said now is heard.
    /// False for the moment after listening starts while the microphone warms up (longer after
    /// speaking, or on Bluetooth), so the orb only looks like it's listening once it is.
    private(set) var hearing = false

    /// A word Apple's voice is saying: when it began, its syllables, and about how long it
    /// lasts at the current speed. ElevenLabs gives no words, only how loud the sound is.
    struct SpokenWord: Equatable { let startedAt: Date; let syllables: Int; let length: TimeInterval }
    private(set) var word: SpokenWord?

    /// Syllables in a word, roughly: its groups of vowels, a silent final "e" left out.
    nonisolated static func syllables(in word: String) -> Int {
        let letters = word.lowercased().filter(\.isLetter)
        guard !letters.isEmpty else { return 1 }
        var groups = 0, inVowel = false
        for letter in letters {
            let isVowel = "aeiouy".contains(letter)
            if isVowel && !inVowel { groups += 1 }
            inVowel = isVowel
        }
        if letters.hasSuffix("e"), !letters.hasSuffix("le"), groups > 1 { groups -= 1 }
        return min(6, max(1, groups))
    }
    private(set) var partialTranscript = ""
    private(set) var permissionProblem: String?

    private let microphone = MicInput()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var silenceTimer: Timer?
    private var onFinal: ((String) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var onSpeechDone: (() -> Void)?

    var rate: Float = 0.5
    /// Bluetooth, USB or wired headphones' own microphone when connected (as dictation does).
    /// Off: the device's microphone listens and the headphones only play, which keeps their
    /// better sound quality (Bluetooth drops to a telephone-quality mode when it has to listen).
    var useHeadsetMicrophone = true
    /// How freely an ElevenLabs voice moves with the words (set from Settings).
    var expression: ElevenLabs.Expression = .expressive
    /// Seconds of silence before Smith decides you're done and sends what was said.
    var pauseWait: Double = 2

    /// A saved pause as one of the choices offered.
    static func pause(_ saved: Double) -> Double { [1.5, 2, 3, 4].contains(saved) ? saved : 2 }

    // MARK: what the owner is told

    /// True when Smith starts to listen or speak (before the microphone is taken), false
    /// once he is idle again. The Mac's "Hey Smith" listener lets go of the microphone meanwhile.
    @ObservationIgnored var onBusyChanged: ((Bool) -> Void)?
    /// A call, Siri or an alarm cut in, or the headphones went away while Smith was speaking:
    /// he has stopped, and a conversation that was going back and forth is over.
    @ObservationIgnored var onInterrupted: (() -> Void)?

    @ObservationIgnored private var saidBusy = false
    private func reportBusy(_ busy: Bool) {
        guard busy != saidBusy else { return }
        saidBusy = busy
        onBusyChanged?(busy)
    }

    private func become(_ new: State) {
        state = new
        reportBusy(new != .idle)
    }

    override init() {
        super.init()
        synthesizer.delegate = self
        watchForInterruptions()
    }

    // MARK: permissions

    func requestPermissions() async -> Bool {
        // Already allowed (every time but the first): no waiting before the microphone starts
        if SFSpeechRecognizer.authorizationStatus() == .authorized, AVAudioApplication.shared.recordPermission == .granted {
            permissionProblem = nil
            return true
        }
        let speech = await Self.authorizeSpeech()
        let microphoneAllowed = await AVAudioApplication.requestRecordPermission()
        permissionProblem = !speech ? "Speech recognition is off for Smith in Settings." : !microphoneAllowed ? "The microphone is off for Smith in Settings." : nil
        return speech && microphoneAllowed
    }

    // MARK: listening

    private let requestBox = RequestBox()
    /// What was heard in earlier pieces of this turn (Apple's recognizer ends a
    /// piece after about a minute, or at a long pause; the next piece carries on).
    private var committed = ""
    /// The current piece's text so far.
    private var pieceText = ""
    private var restarts = 0
    /// Pieces in a row that failed before a single word: speech-to-text isn't working
    /// (Dictation off, say), so after a few Smith stops and says why instead of going quiet.
    private var failuresInARow = 0
    /// The loudest the microphone got this turn, to tell "you didn't speak" from "no sound arrives".
    private var peakLevel: Float = 0
    /// When listening last began (the microphone often changes in its first moment).
    private var listenStarted = Date.distantPast
    /// Times the microphone was put back after it changed just as listening began.
    private var inputRestarts = 0

    /// Listens until you pause (your pause setting) or tap the orb, however long
    /// you talk, then calls `done` with everything that was said.
    func listen(done: @escaping (String) -> Void) {
        stopSpeaking()
        permissionProblem = nil
        guard let recognizer, recognizer.isAvailable else { permissionProblem = "Speech recognition isn't available right now."; return }
        // Smith says speech stays on the device, so it does: where this language has no
        // on-device recognition, nothing is recorded rather than sent to Apple's servers
        guard recognizer.supportsOnDeviceRecognition else {
            permissionProblem = "On-device speech recognition isn't available for this device's language, so Smith can't listen. You can still type."
            return
        }
        stopListening()
        onFinal = done
        partialTranscript = ""
        committed = ""; pieceText = ""; restarts = 0; failuresInARow = 0; peakLevel = 0; inputRestarts = 0
        roomLevel = 1; lastVoice = .distantPast; lastWords = Date()
        hearing = false

        // Said before the microphone is taken, so nothing else of Smith's is still on it
        reportBusy(true)

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .duckOthers])
        releaseTask?.cancel()
        Self.chooseMicrophone(session, headset: useHeadsetMicrophone)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        // Speaking carries on in this same session, so headphones don't switch between
        // their listening and playing modes (a second or more, clipping the first words)
        sessionOn = true; sessionIsConversational = true
        #endif

        var settling = false
        do {
            try startMicrophone()
        } catch MicInput.Problem.settling {
            // A Bluetooth microphone still coming on: listening begins (the orb shows it isn't
            // hearing yet) and the microphone is started as soon as it has settled
            settling = true
        } catch {
            permissionProblem = (error as? MicInput.Problem) == .noMicrophone ? "Smith can't find a microphone." : "Couldn't start the microphone."
            onFinal = nil
            reportBusy(false)
            releaseSessionWhenIdle()
            return
        }
        become(.listening)
        listenStarted = Date()
        startPiece()
        restartSilenceTimer(initial: true)
        if settling { startMicrophoneWhenSettled() }
    }

    /// Tries the microphone again every few tenths of a second while its input is changing,
    /// for up to about four seconds; then gives up, saying so.
    private func startMicrophoneWhenSettled(attempt: Int = 1) {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.state == .listening, !self.microphone.isRunning else { return }
            do {
                try self.startMicrophone()
                // The wait for a first word runs from the microphone that works
                self.restartSilenceTimer(initial: Self.join(self.committed, self.pieceText).isEmpty)
            } catch MicInput.Problem.settling where attempt < 14 {
                self.startMicrophoneWhenSettled(attempt: attempt + 1)
            } catch {
                self.deliver(Self.join(self.committed, self.pieceText).trimmingCharacters(in: .whitespacesAndNewlines),
                             problem: "The microphone didn't come on in time. Tap to try again.")
            }
        }
    }
    private var settleTask: Task<Void, Never>?

    /// The tap (in the input's format as it is now) and the engine.
    private func startMicrophone() throws {
        try microphone.start(bufferSize: 1024, block: Self.tap(requestBox) { @Sendable [weak self] soundLevel in
            Task { @MainActor in self?.sound(soundLevel) }
        })
    }

    /// The quietest the microphone has been this turn, rising slowly: the room itself.
    private var roomLevel: Float = 1
    /// When a voice (sound well above the room) last reached the microphone.
    private var lastVoice = Date.distantPast
    /// When a voice was last heard, and when the transcript was handed over (monotonic clock):
    /// the start of the wait until Smith speaks.
    private(set) var voiceLastHeard: ContinuousClock.Instant?
    private(set) var transcriptReady: ContinuousClock.Instant?
    /// When words last arrived from the recognizer (or listening began).
    private var lastWords = Date.distantPast

    /// Each buffer's loudness. Sound well above the room counts as them still talking,
    /// even when the recognizer is slow to turn it into words.
    private func sound(_ soundLevel: Float) {
        level = soundLevel
        if soundLevel > peakLevel { peakLevel = soundLevel }
        guard state == .listening else { return }
        if !hearing { hearing = true }
        roomLevel = min(soundLevel, roomLevel * 1.002 + 0.0001)
        if soundLevel > max(0.1, roomLevel * 4) { lastVoice = Date(); voiceLastHeard = ContinuousClock.now }
    }

    /// A new recognition request, fed by the same microphone.
    private func startPiece() {
        guard let recognizer, state == .listening else { return }
        let oldTask = task, oldRequest = request
        let pieceRequest = SFSpeechAudioBufferRecognitionRequest()
        pieceRequest.shouldReportPartialResults = true
        pieceRequest.requiresOnDeviceRecognition = true
        pieceRequest.addsPunctuation = true
        request = pieceRequest
        // Sound that reached the request Apple had just ended goes to this one first
        requestBox.set(pieceRequest, replayLost: true)
        // The old request is let go only after the new one has the microphone, so what it
        // reports as it ends is not mistaken for a gap in the new one
        oldTask?.cancel()
        oldRequest?.endAudio()
        pieceText = ""
        let pieceID = ObjectIdentifier(pieceRequest)
        let sharedRequestBox = requestBox
        task = recognizer.recognitionTask(with: pieceRequest, resultHandler: Self.results(ended: { @Sendable in sharedRequestBox.ended(pieceID) }) { @Sendable [weak self] text, isFinal, failure in
            Task { @MainActor in self?.heard(text, isFinal: isFinal, failure: failure, piece: pieceID) }
        })
    }

    private func heard(_ text: String?, isFinal: Bool, failure: Failure?, piece: ObjectIdentifier) {
        // Only the current piece counts (an older one finishing late is ignored)
        guard state == .listening, let request, ObjectIdentifier(request) == piece else { return }
        let failed = failure != nil
        if let failure, !failure.isNoSpeech, (text ?? "").isEmpty, pieceText.isEmpty {
            failuresInARow += 1
            if failuresInARow >= 3 {
                deliver(committed, problem: Self.explain(failure))
                return
            }
        }
        if let text, !text.isEmpty { failuresInARow = 0 }
        if let text {
            // The recognizer sometimes starts its text over after a pause: keep what it had
            if !pieceText.isEmpty, text.count < pieceText.count / 2, !text.hasPrefix(String(pieceText.prefix(12))) {
                committed = Self.join(committed, pieceText)
            }
            if text != pieceText { lastWords = Date() }
            pieceText = text
            partialTranscript = Self.join(committed, pieceText)
            restartSilenceTimer()
        }
        // The piece ended (time limit, a long pause, or an error) while you may still be
        // talking: keep its words and carry straight on. Only your pause or a tap ends the turn.
        if isFinal || failed {
            commitPiece()
            restarts += 1
            if restarts < 200 { startPiece() } else { finishListening() }
        }
    }

    /// The current piece's words join what was heard before it.
    private func commitPiece() {
        committed = Self.join(committed, pieceText)
        pieceText = ""
        partialTranscript = committed
    }

    private func restartSilenceTimer(initial: Bool = false) {
        silenceTimer?.invalidate()
        // Before the first word: a generous wait. After that: your pause setting.
        waitForSilence(initial ? pauseWait + 5 : pauseWait, full: initial ? pauseWait + 5 : pauseWait)
    }

    /// After `wait` seconds the turn ends, unless a voice was heard more recently than the
    /// full pause: then they are still talking (the words are only late), and the wait runs
    /// from that sound. Sound alone holds the turn open a few seconds at most, so a noisy
    /// room or a television cannot keep Smith listening.
    private func waitForSilence(_ wait: Double, full: Double) {
        silenceTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .listening else { return }
                let quiet = Date().timeIntervalSince(self.lastVoice)
                let sinceWords = Date().timeIntervalSince(self.lastWords)
                if quiet < full, sinceWords < full + 6 {
                    self.waitForSilence(max(0.2, full - quiet), full: full)
                } else {
                    self.finishListening()
                }
            }
        }
    }

    /// Your pause or a tap: listening ends, and `done` gets everything that was said.
    func finishListening() {
        guard state == .listening else { return }
        let text = Self.join(committed, pieceText).trimmingCharacters(in: .whitespacesAndNewlines)
        let silentMic = text.isEmpty && peakLevel < 0.002 && Date().timeIntervalSince(listenStarted) > 3
        deliver(text, problem: silentMic ? Self.noSoundMessage : nil)
    }

    /// Listening ends here and `done` is called, once, with what was heard.
    private func deliver(_ text: String, problem: String? = nil) {
        stopListening()
        if let problem { permissionProblem = problem }
        let callback = onFinal
        onFinal = nil
        transcriptReady = ContinuousClock.now
        callback?(text)
    }

    /// Stops listening without handing anything over: `done` is never called. (Take
    /// `partialTranscript` first to keep what was said.)
    func cancelListening() {
        stopListening()
        onFinal = nil
    }

    /// The microphone and the recognizer let go; who was waiting for the words is untouched.
    private func stopListening() {
        silenceTimer?.invalidate()
        settleTask?.cancel(); settleTask = nil
        requestBox.set(nil)
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        microphone.stop()
        hearing = false
        if state == .listening { become(.idle) }
        level = 0
        releaseSessionWhenIdle()
    }

    /// The input changed under the engine, which stops itself when that happens.
    private func inputChanged() {
        guard state == .listening else { return }
        let nothingHeard = Self.join(committed, pieceText).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // Before any words the change is usually the start itself: headphones switching to
        // their microphone, which for a Bluetooth one can take several seconds. Later it is
        // a headset connecting or the Mac's input changing mid-sentence: the words so far are
        // kept and the turn goes on from the new microphone. Still running on the same
        // format: nothing happened.
        guard !microphone.isCurrent else { return }
        // Otherwise the engine has stopped and the tap's format is stale: both are put
        // back, so the microphone is never dead while the screen says "listening"
        inputRestarts += 1
        requestBox.set(nil)
        var restarted = false
        if inputRestarts <= 5 {
            do { try startMicrophone(); restarted = true } catch MicInput.Problem.settling {
                // Still changing: picked up again once it has settled
                commitPiece(); startPiece()
                startMicrophoneWhenSettled()
                return
            } catch {}
        }
        guard restarted else {
            deliver(Self.join(committed, pieceText).trimmingCharacters(in: .whitespacesAndNewlines),
                    problem: "The microphone changed and Smith couldn't pick it up again. Tap to try again.")
            return
        }
        // A fresh request for the new format (the old one's words are kept)
        commitPiece()
        startPiece()
        // Nothing said yet: the wait for a first word starts again from the microphone that works.
        // Words already said: the pause starts over too, so the changeover is not taken for silence.
        restartSilenceTimer(initial: nothingHeard)
    }

    #if os(iOS)
    /// With `headset`: a Bluetooth, USB or wired microphone, when one is connected, rather than
    /// the iPad's own (as dictation does). Without: the iPad's own, so headphones stay in their
    /// playing mode. The listening category allows Bluetooth; this asks for it by name.
    static func chooseMicrophone(_ session: AVAudioSession, headset: Bool) {
        let inputs = session.availableInputs ?? []
        let chosenInput: AVAudioSessionPortDescription?
        if headset {
            let order: [AVAudioSession.Port] = [.bluetoothHFP, .usbAudio, .headsetMic, .carAudio]
            chosenInput = order.lazy.compactMap { port in inputs.first { input in input.portType == port } }.first
        } else {
            chosenInput = inputs.first { input in input.portType == .builtInMic }
        }
        guard let chosenInput else { return }
        if session.preferredInput?.uid != chosenInput.uid { try? session.setPreferredInput(chosenInput) }
    }
    #endif

    // MARK: speaking

    /// Whose voice: an Apple voice (on the device) or an ElevenLabs voice (your key).
    enum Speaker: Equatable {
        case apple(String?)
        case eleven(voice: String, model: ElevenLabs.Model)

        /// ElevenLabs' v4 models perform audio tags like [laughs] and [sighs].
        var performsEmotes: Bool {
            if case .eleven(_, let model) = self { return model == .v4 || model == .v4Turbo }
            return false
        }
    }

    /// Smith's voice, set from Settings.
    var smithVoice: Speaker = .apple(nil)

    /// Sentences waiting to be spoken, each with its subtitle ("show this now"). While
    /// one piece plays, the next sentences gather here and are spoken together, so the
    /// voice keeps its natural rise and fall instead of resetting at every full stop.
    private struct Piece { let text: String; let show: Subtitle? }
    private var pending: [Piece] = []
    /// Shows for each Apple utterance, keyed by the utterance.
    private var appleShows: [ObjectIdentifier: [Subtitle]] = [:]

    /// Runs once: when its audio starts, when speech is stopped, or after a safety wait.
    final class Subtitle {
        private var action: (() -> Void)?
        init(_ action: @escaping () -> Void) { self.action = action }
        var fired: Bool { action == nil }
        func fire() { let pendingAction = action; action = nil; pendingAction?() }
    }
    private var pendingVoice: Speaker = .apple(nil)
    /// True from the moment something is queued until its audio actually starts
    /// (ElevenLabs can take a few seconds), so the screen can show it's loading.
    private(set) var preparing = false
    private var inFlight = 0
    /// Nothing of this reply has been said yet: its first sound is given a short lead-in of
    /// silence, so a route that is still switching (Bluetooth) swallows that and not the words.
    private var replyJustBegan = false
    private var gatherTask: Task<Void, Never>?

    /// About a paragraph per request: speech starts quickly, and the next piece
    /// is fetched while this one plays. Long letters go out piece by piece.
    static let pieceLimit = 450
    /// The first piece is shorter, so the voice starts quickly.
    static let firstPieceLimit = 200

    // ElevenLabs: one request at a time (more and it answers 429), audio played in order
    private var elevenFetching = false
    private var fetchTask: Task<Void, Never>?
    private var audioQueue: [(audio: Data, shows: [Subtitle])] = []
    private var player: AVAudioPlayer?
    private var meterTimer: Timer?
    /// What was just said, sent along so the next piece continues in the same tone.
    private var spokenSoFar = ""
    /// After a failure, Apple's voice for a minute (no waiting on a dead network each sentence).
    private var elevenDownUntil = Date.distantPast
    private var generation = 0
    private(set) var lastVoiceError: String?
    /// The utterances handed to the synthesizer and not yet finished or stopped. A
    /// "finished" that arrives late, for speech already stopped, is not counted
    /// against whatever is being said now.
    private var liveUtterances: Set<ObjectIdentifier> = []
    /// The same for ElevenLabs audio: players started and not yet finished or stopped.
    private var livePlayers: Set<ObjectIdentifier> = []

    #if DEBUG
    /// Debug: shows the listening state with this transcript (for screenshots).
    func fakeListening(_ text: String) { state = .listening; partialTranscript = text }
    #endif
    /// Debug: what the speaking pipeline did, step by step.
    var trace: [String] = []
    private func note(_ step: String) {
        #if DEBUG
        trace.append(step)
        #endif
    }

    /// Queues a sentence (or a paragraph). Emotes in *asterisks*, markdown and emoji are left out of speech.
    /// `nonverbal`: the linguistic voice and the engine's reaction that shape its laughs, sighs and
    /// pauses (none: the cues as written).
    func speak(_ sentence: String, as voice: Speaker? = nil, nonverbal: NonverbalVoice = .unstyled, onStart: (() -> Void)? = nil) {
        let show = onStart.map(Subtitle.init)
        // ElevenLabs v4 voices perform emotes (*laughs* → a real laugh); others leave them silent
        let target = voice ?? smithVoice
        let clean = Self.speakable(target.performsEmotes ? Self.withAudioTags(sentence, voice: nonverbal) : sentence, voice: nonverbal)
        guard !clean.isEmpty else { show?.fire(); return }
        // Listening (they tapped the orb while a reply was still arriving): shown, not said.
        // Speaking here would flip the state to .speaking and leave the microphone running unseen.
        if state == .listening { show?.fire(); return }
        if pending.isEmpty && inFlight == 0 {
            pendingVoice = target
            preparing = true
            // A gap inside a reply he is still speaking is not a new start
            if state != .speaking { replyJustBegan = true }
        }
        // Long text (a whole letter) goes in sentence by sentence, so the first
        // request is short and the voice starts in seconds, not after the whole letter is made
        let parts = clean.count > Self.firstPieceLimit ? Self.sentences(clean) : [clean]
        for (partIndex, part) in parts.enumerated() { pending.append(Piece(text: part, show: partIndex == 0 ? show : nil)) }
        if let show { safetyNet(show) }
        become(.speaking)
        guard inFlight == 0, gatherTask == nil else { return }
        // A short gather at the start lets the first two sentences flow together.
        gatherTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            // Stopped meanwhile: this gather belongs to speech that was cancelled, and
            // must not clear (or start) the one that replaced it
            guard !Task.isCancelled else { return }
            self?.gatherTask = nil
            self?.speakPending()
        }
    }

    /// Never left waiting: text whose audio hasn't started is shown anyway — but
    /// not while earlier audio is still playing (that would run ahead of the voice).
    private func safetyNet(_ show: Subtitle) {
        let speechGeneration = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while let self, self.generation == speechGeneration, !show.fired, self.player?.isPlaying == true || self.synthesizer.isSpeaking {
                try? await Task.sleep(for: .seconds(1))
            }
            show.fire()
        }
    }

    /// The next piece: whole sentences up to about `pieceLimit` characters (at least one).
    private func takePiece() -> (text: String, shows: [Subtitle]) {
        var taken: [Piece] = []
        var size = 0
        let limit = spokenSoFar.isEmpty ? Self.firstPieceLimit : Self.pieceLimit
        while let next = pending.first, taken.isEmpty || size + next.text.count <= limit {
            taken.append(pending.removeFirst())
            size += next.text.count + 1
        }
        return (taken.map(\.text).joined(separator: " "), taken.compactMap(\.show))
    }

    private func speakPending() {
        guard !pending.isEmpty else { return }
        if case .eleven(let voice, let model) = pendingVoice, let key = ElevenLabs.apiKey, Date() > elevenDownUntil {
            guard !elevenFetching else { return } // picked up when the current request finishes
            let (text, shows) = takePiece()
            prepareSession()
            elevenFetching = true
            inFlight += 1
            let previous = spokenSoFar
            spokenSoFar += (spokenSoFar.isEmpty ? "" : " ") + text
            let speechGeneration = generation
            let expression = self.expression
            note("fetch \(text.count) chars")
            fetchTask = Task { [weak self] in
                do {
                    let audio = try await ElevenLabs.speech(text, voice: voice, model: model, expression: expression, previous: previous, key: key)
                    guard let self, self.generation == speechGeneration, !Task.isCancelled else { return }
                    self.note("got \(audio.count) bytes")
                    self.elevenFetching = false
                    self.audioQueue.append((audio, shows))
                    self.playNext()
                    // Fetch the next piece while this one plays
                    if !self.pending.isEmpty { self.speakPending() }
                } catch {
                    self?.note("fetch error \(error)")
                    guard let self, self.generation == speechGeneration, !Task.isCancelled else { return }
                    self.elevenFetching = false
                    self.lastVoiceError = error.localizedDescription
                    self.elevenDownUntil = Date().addingTimeInterval(60)
                    // Said in Apple's voice instead
                    self.inFlight -= 1
                    self.speakWithApple(text, voiceID: nil, shows: shows)
                }
            }
            return
        }
        let (text, shows) = takePiece()
        if case .apple(let voiceID) = pendingVoice { speakWithApple(text, voiceID: voiceID, shows: shows) } else { speakWithApple(text, voiceID: nil, shows: shows) }
    }

    // Back-end 1: Apple's voices

    private func speakWithApple(_ text: String, voiceID: String?, shows: [Subtitle] = []) {
        prepareSession()
        let utterance = AVSpeechUtterance(string: text)
        if let voiceID, let chosenVoice = AVSpeechSynthesisVoice(identifier: voiceID) { utterance.voice = chosenVoice }
        else if case .apple(let savedID) = smithVoice, let savedID, let chosenVoice = AVSpeechSynthesisVoice(identifier: savedID) { utterance.voice = chosenVoice }
        else { utterance.voice = Self.bestDefaultVoice() }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * (0.85 + rate * 0.3)
        utterance.pitchMultiplier = 1.0
        // The first words of a reply wait a moment: headphones may still be changing mode
        utterance.preUtteranceDelay = replyJustBegan ? 0.2 : 0
        replyJustBegan = false
        utterance.postUtteranceDelay = 0
        inFlight += 1
        liveUtterances.insert(ObjectIdentifier(utterance))
        if !shows.isEmpty { appleShows[ObjectIdentifier(utterance)] = shows }
        synthesizer.speak(utterance)
    }

    // Back-end 2: ElevenLabs audio, played in order

    private func playNext() {
        guard player?.isPlaying != true, !audioQueue.isEmpty else { return }
        let (data, shows) = audioQueue.removeFirst()
        // The text appears as its audio starts
        defer { for show in shows { show.fire() } }
        // Audio that can't be opened: no "finished" will ever arrive for it, so move on to
        // whatever is queued behind it rather than leave that waiting for good
        guard let newPlayer = try? AVAudioPlayer(data: data) else { note("player failed"); elevenPieceEnded(); return }
        newPlayer.delegate = self
        newPlayer.isMeteringEnabled = true
        newPlayer.enableRate = true
        newPlayer.rate = 0.85 + rate * 0.3
        player = newPlayer
        livePlayers.insert(ObjectIdentifier(newPlayer))
        // The first piece of a reply starts after a quarter second of silence (see `replyJustBegan`)
        let started = replyJustBegan ? newPlayer.play(atTime: newPlayer.deviceCurrentTime + 0.25) : newPlayer.play()
        replyJustBegan = false
        note("play \(started) duration \(newPlayer.duration)")
        preparing = false
        sounding = started
        // Couldn't play (the audio route went away, a call came in): no "finished" will
        // ever arrive, so move on now rather than stay "speaking" for good
        guard started else { livePlayers.remove(ObjectIdentifier(newPlayer)); elevenPieceEnded(); return }
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let playing = self.player, playing.isPlaying else { return }
                playing.updateMeters()
                self.level = min(1, pow(10, playing.averagePower(forChannel: 0) / 20) * 2.5)
            }
        }
    }

    private func elevenPieceEnded() {
        meterTimer?.invalidate(); meterTimer = nil
        player = nil
        playNext()
        utteranceEnded()
    }

    /// The reply being spoken is still arriving from Claude. Between two spoken pieces the
    /// queue is briefly empty; while more is on its way that is a gap, not the end, so Smith
    /// stays "speaking": the microphone isn't handed back, the audio session isn't released
    /// and a tap on the orb still means "stop".
    @ObservationIgnored var replyArriving = false {
        didSet { if oldValue, !replyArriving { finishIfEverythingSpoken(); releaseSessionWhenIdle() } }
    }

    /// Called once everything queued has been spoken.
    func whenDoneSpeaking(_ action: @escaping () -> Void) {
        if inFlight == 0 && pending.isEmpty && gatherTask == nil && !replyArriving { action() } else { onSpeechDone = action }
    }

    func stopSpeaking() {
        note("stop")
        generation += 1
        gatherTask?.cancel(); gatherTask = nil
        let waiting = pending.compactMap(\.show)
        pending = []
        preparing = false
        onSpeechDone = nil
        // Querying the synthesizer here can block the main thread, even when idle.
        if !liveUtterances.isEmpty { synthesizer.stopSpeaking(at: .immediate) }
        player?.stop(); player = nil
        meterTimer?.invalidate(); meterTimer = nil
        // The request in flight is cancelled, so a new one never runs beside it (ElevenLabs' 429)
        fetchTask?.cancel(); fetchTask = nil
        // Whatever was waiting for its audio is shown now, so nothing is lost
        for show in waiting + audioQueue.flatMap(\.shows) + appleShows.values.joined() { show.fire() }
        appleShows = [:]
        liveUtterances = []
        livePlayers = []
        audioQueue = []
        elevenFetching = false
        spokenSoFar = ""
        inFlight = 0
        if state == .speaking { become(.idle) }
        level = 0
        sounding = false
        word = nil
        releaseSessionWhenIdle()
    }

    /// Hear a voice (Settings), or a letter in Henry's voice.
    func preview(_ voice: Speaker, text: String) {
        stopSpeaking()
        speak(text, as: voice)
    }

    // MARK: the audio session, and what cuts in

    /// Whether Smith holds the audio session now, and whether it is the listening kind
    /// (play and record) that speech then simply carries on in.
    private var sessionOn = false
    private var sessionIsConversational = false

    /// iPad: speaking on its own uses the playback category, which goes to whatever they are
    /// listening on (Bluetooth or wired headphones, else the speaker). In a conversation the
    /// session listening opened is kept as it is, so nothing switches between turns.
    private func prepareSession() {
        #if os(iOS)
        releaseTask?.cancel()
        guard !sessionOn else { return }
        if !sessionIsConversational {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        sessionOn = true
        #endif
    }

    /// iPad: once Smith has been quiet for a moment, the audio session is given back,
    /// so other apps' sound (music, a podcast) comes back up instead of staying ducked.
    /// The short wait covers the gap between a reply ending and listening starting again,
    /// and the wait for a reply to start (Smith is thinking) is not a quiet moment.
    private func releaseSessionWhenIdle() {
        #if os(iOS)
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, self.state == .idle, !self.microphone.isRunning, self.inFlight == 0, !self.replyArriving else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            self.sessionOn = false; self.sessionIsConversational = false
        }
        #endif
    }
    private var releaseTask: Task<Void, Never>?

    /// A phone call, Siri, an alarm, or the microphone / headphones changing under us:
    /// stop cleanly, so Smith is never left "speaking" or "listening" with nothing happening.
    private func watchForInterruptions() {
        let center = NotificationCenter.default
        #if os(iOS)
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            let began = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            guard began else { return }
            MainActor.assumeIsolated { self?.interrupted() }
        }
        // Headphones unplugged or switched off mid-reply: what Smith was saying (doses,
        // bills) must not carry on out loud through the speaker
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap { rawReason in AVAudioSession.RouteChangeReason(rawValue: rawReason) }
            guard reason == .oldDeviceUnavailable else { return }
            // Only a private route (headphones, Bluetooth, a car) giving way to the device's
            // own speaker: a change from one private route to another is left alone
            let builtIn: Set<AVAudioSession.Port> = [.builtInSpeaker, .builtInReceiver]
            let before = (notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?.outputs ?? []
            let now = AVAudioSession.sharedInstance().currentRoute.outputs
            let wasPrivate = before.contains { port in !builtIn.contains(port.portType) }
            let isPrivate = now.contains { port in !builtIn.contains(port.portType) }
            guard wasPrivate, !isPrivate else { return }
            MainActor.assumeIsolated { self?.outputWentAway() }
        }
        #endif
        // The microphone watches whichever engine it has now (it replaces a stale one)
        microphone.onConfigurationChange = { [weak self] in self?.inputChanged() }
    }

    private func interrupted() {
        // The system took the session: it is activated afresh next time
        sessionOn = false; sessionIsConversational = false
        guard state != .idle else { return }
        // Told first, so what was heard so far (kept and sent, below) doesn't start another round of listening
        onInterrupted?()
        stopSpeaking()
        finishListening()
    }

    private func outputWentAway() {
        guard state == .speaking else { return }
        onInterrupted?()
        stopSpeaking()
    }
}

extension VoiceIO: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in self.preparing = false; self.sounding = true; self.appleShows.removeValue(forKey: key)?.forEach { show in show.fire() } }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        // Only one still counted: a late "finished" for speech that was stopped is ignored
        Task { @MainActor in if self.liveUtterances.remove(key) != nil { self.sounding = false; self.utteranceEnded() } }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let text = (utterance.speechString as NSString).substring(with: characterRange)
        let syllables = Self.syllables(in: text)
        Task { @MainActor in
            self.level = Float.random(in: 0.35...0.8)
            // About a fifth of a second a syllable at the usual speed, quicker when it speaks faster
            let speed = Double(0.85 + self.rate * 0.3)
            self.word = SpokenWord(startedAt: Date(), syllables: syllables, length: Double(syllables) * 0.2 / speed)
        }
    }

    fileprivate func utteranceEnded() {
        note("utteranceEnded inFlight \(inFlight) pending \(pending.count)")
        inFlight = max(0, inFlight - 1)
        if !pending.isEmpty { speakPending(); return }
        finishIfEverythingSpoken()
    }

    /// Speech ends when nothing is queued, playing or being fetched, and no more is arriving.
    fileprivate func finishIfEverythingSpoken() {
        guard inFlight == 0, gatherTask == nil, !elevenFetching, audioQueue.isEmpty, !replyArriving else { return }
        // Nothing was ever said (muted, or only shown): nothing to finish
        guard state == .speaking || onSpeechDone != nil || sounding || preparing else { return }
        spokenSoFar = ""
        preparing = false
        sounding = false
        // Stopped meanwhile and now listening: that state is not this speech's to end
        if state == .speaking { become(.idle) }
        level = 0
        let done = onSpeechDone
        onSpeechDone = nil
        done?()
        releaseSessionWhenIdle()
    }
}

extension VoiceIO: AVAudioPlayerDelegate {
    // Only for the player that is playing now: one that was stopped and replaced says nothing
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let key = ObjectIdentifier(player)
        Task { @MainActor in
            // Stopped since: says nothing. Finished but already replaced by the next piece: still counted
            guard self.livePlayers.remove(key) != nil else { return }
            self.note("finished \(flag)")
            self.sounding = false
            if self.player.map(ObjectIdentifier.init) == key { self.elevenPieceEnded() } else { self.utteranceEnded() }
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let key = ObjectIdentifier(player)
        Task { @MainActor in
            guard self.livePlayers.remove(key) != nil else { return }
            self.note("decode error \(String(describing: error))")
            self.sounding = false
            if self.player.map(ObjectIdentifier.init) == key { self.elevenPieceEnded() } else { self.utteranceEnded() }
        }
    }
}
