// Lightweight procedural snowball-impact SFX.
//
// Upstream SnowTale has a procedural `Jingle` engine for Santa gags but no
// sound when a cannonball hits a buddy or snowman. This module adds a short,
// generated puff/thud so hits are audible without shipping another asset or
// touching the holiday music player. Audio is optional: any output failure
// simply leaves the visual reaction intact.
import AVFoundation
import Foundation

@MainActor
final class SnowImpactAudio {
    static let shared = SnowImpactAudio()

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var lastPlay = Date.distantPast
    private(set) var plays: UInt64 = 0

    private init() {}

    func snapshot() -> [String: Any] { ["plays": plays] }

    /// Short cooldown prevents a burst of simultaneous cannons from turning
    /// into a harsh cluster of overlapping thuds.
    func playHit() {
        // Off by default; the panel/native settings toggle opts in.
        guard SnowSettings.shared.impactSound else { return }
        let now = Date()
        guard now.timeIntervalSince(lastPlay) >= 0.09 else { return }
        lastPlay = now
        plays += 1

        let sampleRate = 44_100.0
        let duration = 0.19
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frameCount

        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            let envelope = exp(-17 * t)
            let pitch = 210 - 110 * min(1, t / 0.16)
            let thump = sin(2 * Double.pi * pitch * t) * 0.30
            let crack = Double.random(in: -1...1) * 0.15 * exp(-30 * t)
            let sleighBell = sin(2 * Double.pi * 1760 * t) * 0.06 * exp(-24 * t)
            let value = (thump + crack + sleighBell) * envelope
            samples[i] = Float(max(-0.85, min(0.85, value)))
        }

        let audioEngine: AVAudioEngine
        let audioPlayer: AVAudioPlayerNode
        if let engine, let player {
            audioEngine = engine
            audioPlayer = player
        } else {
            audioEngine = AVAudioEngine()
            audioPlayer = AVAudioPlayerNode()
            audioEngine.attach(audioPlayer)
            audioEngine.connect(audioPlayer, to: audioEngine.mainMixerNode, format: format)
            engine = audioEngine
            player = audioPlayer
        }
        do {
            if !audioEngine.isRunning { try audioEngine.start() }
            audioPlayer.stop()
            audioPlayer.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
            audioPlayer.play()
        } catch {
            // Audio is optional on headless/virtual output devices.
        }
    }

    func shutdown() {
        player?.stop()
        if engine?.isRunning == true { engine?.stop() }
        engine = nil
        player = nil
        lastPlay = .distantPast
    }
}
