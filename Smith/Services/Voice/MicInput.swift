import Foundation
import AVFoundation

/// The microphone: one audio engine with one tap on its input. Smith's listening (VoiceIO)
/// and the Mac's "Hey Smith" listener each hold one, and start and stop it the same way.
@MainActor
final class MicInput {
    enum Problem: Error {
        case noMicrophone, couldNotStart
        /// The input is changing (a Bluetooth headset switching to its microphone): its format
        /// isn't settled yet. Try again in a moment.
        case settling
    }

    /// Replaced when the input changes under it (see `start`).
    private(set) var engine = AVAudioEngine()
    /// The input's format when the tap went in. A different one now means the tap is stale.
    private var tapFormat: AVAudioFormat?
    /// Called on the main actor when the engine's input or output changes (the engine has stopped).
    var onConfigurationChange: (() -> Void)? {
        didSet { observe() }
    }
    private var observer: NSObjectProtocol?

    var isRunning: Bool { engine.isRunning }

    /// Running, with a tap that still matches the input: nothing to redo.
    var isCurrent: Bool {
        guard engine.isRunning, let tapFormat else { return false }
        return engine.inputNode.outputFormat(forBus: 0) == tapFormat
    }

    /// Puts the tap in (in the input's format as it is now) and starts the engine.
    /// Whatever was running before is stopped first.
    ///
    /// Installing a tap whose format doesn't match the hardware raises an Objective-C exception
    /// that Swift can't catch: the app is stopped. That happens when the input has just changed
    /// (a Bluetooth microphone runs at a different rate from the built-in one) and the engine
    /// still describes the old one. So the formats are checked first; an engine describing an
    /// old input is replaced by a fresh one, and if the input is still changing, `settling` is
    /// thrown for the caller to try again shortly.
    func start(bufferSize: AVAudioFrameCount, block: @escaping AVAudioNodeTapBlock) throws {
        stop()
        if !formatSettled() {
            engine = AVAudioEngine()
            observe()
            guard formatSettled() else {
                let hardwareFormat = engine.inputNode.inputFormat(forBus: 0)
                throw hardwareFormat.sampleRate > 0 && hardwareFormat.channelCount > 0 ? Problem.settling : Problem.noMicrophone
            }
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: bufferSize, format: format, block: block)
        tapFormat = format
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            tapFormat = nil
            throw Problem.couldNotStart
        }
    }

    /// The input node's two sides agree with each other (and on iPad with the audio session),
    /// and there is a microphone at all: a tap in this format will be accepted.
    private func formatSettled() -> Bool {
        let input = engine.inputNode
        let hardware = input.inputFormat(forBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0, format.sampleRate > 0, format.channelCount > 0 else { return false }
        #if os(iOS)
        // (iPad only: the crash this guards against was seen there, and on the Mac the two
        // sides of the input node may differ without anything being wrong)
        guard format.sampleRate == hardware.sampleRate else { return false }
        let live = AVAudioSession.sharedInstance().sampleRate
        if live > 0, abs(live - hardware.sampleRate) > 1 { return false }
        #endif
        return true
    }

    func stop() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        tapFormat = nil
    }

    /// Watches whichever engine is current.
    private func observe() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard onConfigurationChange != nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onConfigurationChange?() }
        }
    }
}
