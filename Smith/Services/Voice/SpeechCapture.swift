import Foundation
import AVFoundation
import Speech

// What Apple's audio and speech threads call into. These are built outside the main
// actor (otherwise Swift stops the app with a queue assertion), and shared by Smith's
// listening and the Mac's "Hey Smith" listener.
extension VoiceIO {
    /// The microphone feeds whichever recognition request is current, so a new
    /// one can take over mid-sentence without stopping the microphone.
    ///
    /// It also keeps the last couple of seconds of sound. Apple ends a request on its own
    /// (a time limit, a long pause) and tells us a moment later; sound that arrives in
    /// between goes to a request that is no longer listening. When the replacement is set,
    /// that sound is handed to it first, so no word is lost in the changeover.
    nonisolated final class RequestBox: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var recent: [(number: Int, buffer: AVAudioPCMBuffer)] = []
        private var appended = 0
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
        /// already been replaced: a cancelled request reports too, and it isn't a gap.
        func ended(_ endedRequest: ObjectIdentifier) {
            lock.withLock {
                if let request, ObjectIdentifier(request) == endedRequest, firstLostNumber == nil { firstLostNumber = appended }
            }
        }

        func append(_ buffer: AVAudioPCMBuffer) {
            lock.withLock {
                request?.append(buffer)
                // The engine may reuse its buffer: what is kept is a copy
                guard request != nil, let copy = Self.copy(of: buffer) else { return }
                recent.append((appended, copy))
                appended += 1
                if recent.count > Self.keepCount { recent.removeFirst(recent.count - Self.keepCount) }
            }
        }

        private static func copy(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
            guard let duplicate = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
            duplicate.frameLength = buffer.frameLength
            let channels = Int(buffer.format.channelCount)
            let frames = Int(buffer.frameLength) * MemoryLayout<Float>.size
            if let source = buffer.floatChannelData, let target = duplicate.floatChannelData {
                for channel in 0..<channels { memcpy(target[channel], source[channel], frames) }
                return duplicate
            }
            return nil
        }
    }

    /// Why a recognition piece failed, as Apple put it.
    nonisolated struct Failure: Sendable {
        let domain: String
        let code: Int
        let text: String
        /// "No speech detected": an ordinary pause, not a fault.
        var isNoSpeech: Bool { domain == "kAFAssistantErrorDomain" && code == 1110 }
    }

    nonisolated static func authorizeSpeech() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status == .authorized) }
        }
    }

    nonisolated static func tap(_ box: RequestBox, level: @escaping @Sendable (Float) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            box.append(buffer)
            level(rms(buffer))
        }
    }

    /// (transcript or nil, is final, the failure if it failed)
    nonisolated static func results(ended: (@Sendable () -> Void)? = nil,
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
            } else { handle(nil, false, nil) }
        }
    }

    nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0] else { return 0 }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }
        var sum: Float = 0
        for frame in 0..<frameCount { sum += samples[frame] * samples[frame] }
        return min(1, sqrt(sum / Float(frameCount)) * 12)
    }
}
