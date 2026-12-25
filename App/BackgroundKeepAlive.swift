import AVFoundation
import Foundation

/// Optional silent-audio session that keeps the app polling Spotify while it
/// is in the background (e.g. phone locked, lyrics on CarPlay).
///
/// This is OFF by default. It mixes with Spotify's audio and produces no
/// sound, but it does use battery, and an app submitted to the App Store
/// would need a legitimate background-audio purpose — remove it before any
/// App Store submission. The CarPlay widget does not need this: its timeline
/// is pre-scheduled per lyric line. It mainly helps the Live Activity.
@MainActor
final class BackgroundKeepAlive {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?

    func setEnabled(_ enabled: Bool) {
        if enabled {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        guard engine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0

            let frames = AVAudioFrameCount(44_100)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
                return
            }
            buffer.frameLength = frames // zero-filled = silence
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            self.engine = engine
            self.player = player
        } catch {
            stop()
        }
    }

    private func stop() {
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
