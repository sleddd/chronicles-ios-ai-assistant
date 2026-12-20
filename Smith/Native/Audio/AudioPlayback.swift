import AVFoundation

/// Plays a spoken reply's audio (the MP3 the client fetched from ElevenLabs) natively
/// (`audio.play` / `audio.stop`). The page's own Web Audio isn't always there: on the owner's
/// iPad the web view had no AudioContext at all (as under Lockdown Mode), and where it exists
/// iOS keeps it silent until a touch. One piece at a time: a new one stops the last.
final class AudioPlayback: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var finished: CheckedContinuation<Void, Never>?

    /// Plays to the end (or until `stop()` or a newer piece); returns then.
    func play(_ audio: Data) async throws {
        stop()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        // Playback: heard with the silent switch on, as a spoken reply should be
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
        #endif
        let player = try AVAudioPlayer(data: audio)
        player.delegate = self
        self.player = player
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            finished = continuation
            if !player.play() { finish() }
        }
    }

    func stop() {
        player?.stop()
        finish()
    }

    private func finish() {
        player = nil
        finished?.resume()
        finished = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let ended = ObjectIdentifier(player)
        Task { @MainActor in self.finishIfCurrent(ended) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let ended = ObjectIdentifier(player)
        Task { @MainActor in self.finishIfCurrent(ended) }
    }

    /// Only the piece playing now: one that a newer piece replaced has already been finished.
    private func finishIfCurrent(_ ended: ObjectIdentifier) {
        if let player, ObjectIdentifier(player) == ended { finish() }
    }
}
