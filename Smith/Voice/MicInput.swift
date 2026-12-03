import Foundation
import AVFoundation

/// The microphone: one audio engine with one tap on its input. Smith's listening (VoiceIO)
/// and the Mac's "Hey Smith" listener each hold one, and start and stop it the same way.
@MainActor
final class MicInput {
    enum Problem: Error { case noMicrophone, couldNotStart }

    /// Exposed for the engine's own notices (AVAudioEngineConfigurationChange).
    let engine = AVAudioEngine()
    /// The input's format when the tap went in. A different one now means the tap is stale.
    private var tapFormat: AVAudioFormat?

    var isRunning: Bool { engine.isRunning }

    /// Running, with a tap that still matches the input: nothing to redo.
    var isCurrent: Bool {
        guard engine.isRunning, let tapFormat else { return false }
        return engine.inputNode.outputFormat(forBus: 0) == tapFormat
    }

    /// Puts the tap in (in the input's format as it is now) and starts the engine.
    /// Whatever was running before is stopped first.
    func start(bufferSize: AVAudioFrameCount, block: @escaping AVAudioNodeTapBlock) throws {
        stop()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // No microphone (or it was unplugged): installing a tap with an empty format stops the app
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem.noMicrophone }
        input.installTap(onBus: 0, bufferSize: bufferSize, format: format, block: block)
        tapFormat = format
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            tapFormat = nil
            throw Problem.couldNotStart
        }
    }

    func stop() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        tapFormat = nil
    }
}
