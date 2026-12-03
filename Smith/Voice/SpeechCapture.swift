import Foundation
import AVFoundation
import Speech

// What Apple's audio and speech threads call into. These are built outside the main
// actor (otherwise Swift stops the app with a queue assertion), and shared by Smith's
// listening and the Mac's "Hey Smith" listener.
extension VoiceIO {
    /// The microphone feeds whichever recognition request is current, so a new
    /// one can take over mid-sentence without stopping the microphone.
    nonisolated final class RequestBox: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        func set(_ r: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { request = r } }
        func append(_ b: AVAudioPCMBuffer) { lock.withLock { request?.append(b) } }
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
        await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    nonisolated static func tap(_ box: RequestBox, level: @escaping @Sendable (Float) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            box.append(buffer)
            level(rms(buffer))
        }
    }

    nonisolated static func tap(_ req: SFSpeechAudioBufferRecognitionRequest,
                                level: @escaping @Sendable (Float) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            req.append(buffer)
            level(rms(buffer))
        }
    }

    /// (transcript or nil, is final, the failure if it failed)
    nonisolated static func results(_ handle: @escaping @Sendable (String?, Bool, Failure?) -> Void)
        -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            if let result { handle(result.bestTranscription.formattedString, result.isFinal, nil) }
            else if let error {
                let e = error as NSError
                handle(nil, false, Failure(domain: e.domain, code: e.code, text: e.localizedDescription))
            } else { handle(nil, false, nil) }
        }
    }

    nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        return min(1, sqrt(sum / Float(n)) * 12)
    }
}
