import Foundation
import AVFoundation
import Speech

/// On-device speech to text for the bridge (`speech.start`, `speech.stop`; events
/// `speech.partial`, `speech.final` `{ text }` and `speech.error` `{ message }`). A WKWebView
/// has no Web Speech API, so Chronicles' dictation and the chat's Audio first mode come here.
///
/// It keeps listening until `speech.stop`: no stop on silence. Apple ends each recognition
/// request on its own now and then (a time limit, a long pause); its words go out as a
/// `speech.final` and a new request carries on with the same microphone, so nothing is lost.
/// Speech never leaves the device: where this language has no on-device recognition,
/// nothing is recorded.
@MainActor
final class SpeechListener {
    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Sends a bridge event (`Bridge.sendEvent`).
    var sendEvent: ((String, [String: Any]) -> Void)?

    private(set) var isListening = false

    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let microphone = MicInput()
    private let requestBox = SpeechRequestBox()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// The current request's words so far (each request's words go out as one `speech.final`).
    private var pieceText = ""
    /// Requests in a row that failed before a word: speech to text isn't working (Dictation
    /// off, say), so after a few it stops and says why instead of going quiet.
    private var failuresInARow = 0
    private var piecesStarted = 0
    private static let maxPieces = 500

    init() {
        microphone.onConfigurationChange = { [weak self] in self?.microphoneChanged() }
    }

    /// The recognizer for this device's language can run on the device.
    var isSupported: Bool { recognizer?.supportsOnDeviceRecognition ?? false }

    // MARK: Start and stop

    /// Starts listening. `mayAskPermission` false (the self-test) answers with an error
    /// instead of showing the system's permission prompts.
    func start(mayAskPermission: Bool) async throws {
        if isListening { return }
        guard let recognizer, recognizer.isAvailable else {
            throw Problem(message: "Speech recognition isn't available right now.")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw Problem(message: "On-device speech recognition isn't available for this device's language, so Smith can't listen. You can still type.")
        }
        try await checkSpeechPermission(mayAsk: mayAskPermission)
        try await checkMicrophonePermission(mayAsk: mayAskPermission)

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default,
                                 options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        do {
            try await startMicrophoneWhenSettled()
        } catch {
            releaseAudioSession()
            throw Problem(message: (error as? MicInput.Problem) == .noMicrophone
                          ? "Smith can't find a microphone." : "The microphone couldn't start.")
        }
        isListening = true
        pieceText = ""
        failuresInARow = 0
        piecesStarted = 0
        startPiece()
    }

    /// Stops listening. The words of the request under way go out as a last `speech.final`
    /// and are returned.
    @discardableResult
    func stop() -> String {
        guard isListening else { return "" }
        isListening = false
        let remaining = pieceText.trimmingCharacters(in: .whitespacesAndNewlines)
        pieceText = ""
        requestBox.set(nil)
        task?.cancel()
        request?.endAudio()
        task = nil
        request = nil
        microphone.stop()
        releaseAudioSession()
        if !remaining.isEmpty { sendEvent?("speech.final", ["text": remaining]) }
        return remaining
    }

    // MARK: Permissions

    private func checkSpeechPermission(mayAsk: Bool) async throws {
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            guard mayAsk else { throw Problem(message: "Smith hasn't asked to use speech recognition yet.") }
            status = await Self.askSpeechPermission()
        }
        guard status == .authorized else {
            throw Problem(message: "Speech recognition is off for Smith. You can turn it on in Settings, Privacy & Security, Speech Recognition.")
        }
    }

    /// Asks for speech recognition. Not on the main actor: Apple calls the answer back on a
    /// background queue, and a callback made inside a main-actor method is checked to be on the
    /// main thread, which stopped the app the first time the microphone was used (19 Dec 2026).
    private nonisolated static func askSpeechPermission() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status) }
        }
    }

    private func checkMicrophonePermission(mayAsk: Bool) async throws {
        var permission = AVAudioApplication.shared.recordPermission
        if permission == .undetermined {
            guard mayAsk else { throw Problem(message: "Smith hasn't asked to use the microphone yet.") }
            permission = await AVAudioApplication.requestRecordPermission() ? .granted : .denied
        }
        guard permission == .granted else {
            throw Problem(message: "The microphone is off for Smith. You can turn it on in Settings, Privacy & Security, Microphone.")
        }
    }

    // MARK: The microphone

    private func startMicrophone() throws {
        try microphone.start(bufferSize: 1024, block: SpeechRequestBox.tap(requestBox))
    }

    /// Starts the microphone, trying again for a few seconds while its input is changing
    /// (a Bluetooth headset switching to its microphone).
    private func startMicrophoneWhenSettled() async throws {
        for attempt in 1...14 {
            do {
                try startMicrophone()
                return
            } catch MicInput.Problem.settling where attempt < 14 {
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    /// The input or output changed under the engine (it has stopped): the tap goes back in.
    private func microphoneChanged() {
        guard isListening, !microphone.isCurrent else { return }
        Task {
            do {
                try await startMicrophoneWhenSettled()
            } catch {
                failWith("The microphone stopped.")
            }
        }
    }

    /// Lets other audio (and the page's spoken replies) have the session back.
    private func releaseAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    // MARK: Recognition requests

    private func startPiece() {
        guard isListening, let recognizer else { return }
        piecesStarted += 1
        let previousTask = task
        let previousRequest = request
        let pieceRequest = SFSpeechAudioBufferRecognitionRequest()
        pieceRequest.shouldReportPartialResults = true
        pieceRequest.requiresOnDeviceRecognition = true
        pieceRequest.addsPunctuation = true
        request = pieceRequest
        // Sound that reached the request Apple had just ended goes to this one first
        requestBox.set(pieceRequest, replayLost: true)
        previousTask?.cancel()
        previousRequest?.endAudio()
        pieceText = ""
        let pieceID = ObjectIdentifier(pieceRequest)
        let sharedBox = requestBox
        task = recognizer.recognitionTask(with: pieceRequest, resultHandler: SpeechRequestBox.results(
            ended: { @Sendable in sharedBox.ended(pieceID) }
        ) { @Sendable [weak self] text, isFinal, failure in
            Task { @MainActor in self?.heard(text, isFinal: isFinal, failure: failure, piece: pieceID) }
        })
    }

    private func heard(_ text: String?, isFinal: Bool, failure: SpeechRequestBox.Failure?, piece: ObjectIdentifier) {
        // Only the current request counts (an older one finishing late is ignored)
        guard isListening, let request, ObjectIdentifier(request) == piece else { return }
        if let text, text != pieceText {
            pieceText = text
            if !text.isEmpty { failuresInARow = 0 }
            sendEvent?("speech.partial", ["text": text])
        }
        guard isFinal || failure != nil else { return }
        if let failure, !failure.isNoSpeech, pieceText.isEmpty {
            failuresInARow += 1
            if failuresInARow >= 3 {
                failWith("Speech recognition stopped: \(failure.text)")
                return
            }
        }
        // The request ended (time limit, a long pause, or an error) while they may still be
        // talking: its words go out, and a new request carries straight on
        let finished = pieceText.trimmingCharacters(in: .whitespacesAndNewlines)
        pieceText = ""
        if !finished.isEmpty { sendEvent?("speech.final", ["text": finished]) }
        if piecesStarted < Self.maxPieces {
            startPiece()
        } else {
            stop()
        }
    }

    private func failWith(_ message: String) {
        stop()
        sendEvent?("speech.error", ["message": message])
    }
}

/// What Apple's audio and speech threads call into, built outside the main actor (ported
/// from the old app's SpeechCapture). The microphone feeds whichever recognition request is
/// current, so a new one can take over mid-sentence without stopping the microphone.
///
/// It also keeps the last couple of seconds of sound. Apple ends a request on its own and
/// tells us a moment later; sound that arrives in between goes to a request no longer
/// listening. When the replacement is set, that sound is handed to it first.
nonisolated final class SpeechRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recent: [(number: Int, buffer: AVAudioPCMBuffer)] = []
    private var appendedCount = 0
    /// The number of the first buffer that went to a request already known to have ended.
    private var firstLostNumber: Int?
    /// Two seconds or so at the usual buffer size.
    private static let keepCount = 100

    /// `replayLost`: this request takes over from one that ended while the microphone ran on.
    func set(_ newRequest: SFSpeechAudioBufferRecognitionRequest?, replayLost: Bool = false) {
        lock.withLock {
            request = newRequest
            if replayLost, let newRequest, let firstLostNumber {
                for entry in recent where entry.number >= firstLostNumber { newRequest.append(entry.buffer) }
            }
            firstLostNumber = nil
            if newRequest == nil { recent = [] }
        }
    }

    /// Apple has finished with this request (final result or failure). Ignored if it has
    /// already been replaced: a cancelled request reports too, and that isn't a gap.
    func ended(_ endedRequest: ObjectIdentifier) {
        lock.withLock {
            if let request, ObjectIdentifier(request) == endedRequest, firstLostNumber == nil { firstLostNumber = appendedCount }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            request?.append(buffer)
            // The engine may reuse its buffer: what is kept is a copy
            guard request != nil, let copy = Self.copy(of: buffer) else { return }
            recent.append((appendedCount, copy))
            appendedCount += 1
            if recent.count > Self.keepCount { recent.removeFirst(recent.count - Self.keepCount) }
        }
    }

    private static func copy(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let duplicate = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        duplicate.frameLength = buffer.frameLength
        let channelCount = Int(buffer.format.channelCount)
        let byteCount = Int(buffer.frameLength) * MemoryLayout<Float>.size
        if let source = buffer.floatChannelData, let target = duplicate.floatChannelData {
            for channel in 0..<channelCount { memcpy(target[channel], source[channel], byteCount) }
            return duplicate
        }
        return nil
    }

    /// Why a recognition request failed, as Apple put it.
    struct Failure: Sendable {
        let domain: String
        let code: Int
        let text: String
        /// "No speech detected": an ordinary pause, not a fault.
        var isNoSpeech: Bool { domain == "kAFAssistantErrorDomain" && code == 1110 }
    }

    static func tap(_ box: SpeechRequestBox) -> AVAudioNodeTapBlock {
        { buffer, _ in box.append(buffer) }
    }

    /// (transcript or nil, is final, the failure if it failed)
    static func results(ended: (@Sendable () -> Void)? = nil,
                        _ handle: @escaping @Sendable (String?, Bool, Failure?) -> Void)
        -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            if let result {
                if result.isFinal { ended?() }
                handle(result.bestTranscription.formattedString, result.isFinal, nil)
            } else if let error {
                ended?()
                let nsError = error as NSError
                handle(nil, false, Failure(domain: nsError.domain, code: nsError.code, text: nsError.localizedDescription))
            } else {
                handle(nil, false, nil)
            }
        }
    }
}
