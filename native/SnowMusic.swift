// Built-in holiday music adapted from SnowTale Sources/Audio.swift at
// 55524ebb2b6dee7c82551109753477957b56e139; MIT code, CC BY 4.0 audio.
// No UserDefaults, local imports or global state: tracks come only from the
// validated native plugin directory supplied by the host on each invoke.
import AVFoundation
import Foundation

@MainActor
final class SnowMusic: NSObject, AVAudioPlayerDelegate {
    static let shared = SnowMusic()

    struct Track {
        let title: String
        let subtitle: String
        let file: String
        let url: URL?
    }

    private static let definitions: [(file: String, title: String)] = [
        ("We Wish You.mp3", "We Wish You a Merry Christmas"),
        ("Jingle Bells.mp3", "Jingle Bells · 铃儿响叮当"),
        ("Deck the Halls B.mp3", "Deck the Halls · 装饰大厅"),
        ("Silent Night.mp3", "Silent Night · 平安夜"),
        ("Dance Of The Sugar Plum Fairies.mp3", "糖梅仙子舞曲"),
    ]

    private(set) var tracks: [Track] = []
    private(set) var currentIndex = 0
    private(set) var isPlaying = false
    private(set) var shuffle = false
    private(set) var volume: Float = 0.68
    private var player: AVAudioPlayer?
    private var configuredRoot: String?

    private override init() {
        super.init()
    }

    func configure(pluginDir: String?) {
        guard let pluginDir, !pluginDir.isEmpty else { return }
        if configuredRoot == pluginDir, !tracks.isEmpty { return }
        configuredRoot = pluginDir
        stop()
        let fm = FileManager.default
        let root = URL(fileURLWithPath: pluginDir, isDirectory: true)
        tracks = Self.definitions.compactMap { definition in
            let url = root.appendingPathComponent("assets/music", isDirectory: true)
                .appendingPathComponent(definition.file)
            guard fm.fileExists(atPath: url.path) else { return nil }
            return Track(title: definition.title,
                         subtitle: "Kevin MacLeod · CC BY 4.0",
                         file: definition.file,
                         url: url)
        }
        currentIndex = tracks.isEmpty ? 0 : min(currentIndex, tracks.count - 1)
    }

    var currentTrack: Track? {
        guard tracks.indices.contains(currentIndex) else { return nil }
        return tracks[currentIndex]
    }

    func snapshot() -> [String: Any] {
        [
            "tracks": tracks.map { ["title": $0.title, "subtitle": $0.subtitle, "file": $0.file] },
            "currentIndex": currentIndex,
            "currentTitle": currentTrack?.title ?? "",
            "isPlaying": isPlaying,
            "shuffle": shuffle,
            "volume": volume,
        ]
    }

    func action(_ patch: [String: Any]) -> [String: Any] {
        guard let action = patch["action"] as? String else {
            return ["ok": false, "error": "invalidMusicAction"]
        }
        switch action {
        case "play":
            playCurrent()
        case "pause":
            pause()
        case "toggle":
            if isPlaying { pause() } else { playCurrent() }
        case "stop":
            stop()
        case "next":
            nextTrack()
        case "prev":
            prevTrack()
        case "shuffle":
            if let value = Self.flag(patch["shuffle"]) { shuffle = value }
            else { shuffle.toggle() }
        case "volume":
            guard let value = Self.number(patch["volume"]), (0...1).contains(value) else {
                return ["ok": false, "error": "invalidMusicVolume"]
            }
            volume = Float(value)
            player?.volume = volume
        case "setTrack":
            guard let raw = patch["index"], let index = Self.integer(raw),
                  tracks.indices.contains(index) else {
                return ["ok": false, "error": "invalidMusicTrack"]
            }
            currentIndex = index
            if isPlaying { playCurrent() }
        default:
            return ["ok": false, "error": "unknownMusicAction"]
        }
        return ["ok": true, "data": snapshot()]
    }

    private func playCurrent() {
        guard let track = currentTrack, let url = track.url else {
            isPlaying = false
            return
        }
        if let player, player.url == url {
            if !player.isPlaying {
                player.volume = volume
                player.play()
            }
            isPlaying = player.isPlaying
            return
        }
        player?.stop()
        do {
            let next = try AVAudioPlayer(contentsOf: url)
            next.delegate = self
            next.volume = volume
            next.prepareToPlay()
            player = next
            next.play()
            isPlaying = next.isPlaying
        } catch {
            isPlaying = false
            player = nil
        }
    }

    private func pause() {
        player?.pause()
        isPlaying = false
    }

    private func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    private func nextTrack() {
        guard !tracks.isEmpty else { return }
        if shuffle, tracks.count > 1 {
            var next = Int.random(in: 0..<tracks.count)
            if next == currentIndex { next = (currentIndex + 1) % tracks.count }
            currentIndex = next
        } else {
            currentIndex = (currentIndex + 1) % tracks.count
        }
        if isPlaying { playCurrent() }
    }

    private func prevTrack() {
        guard !tracks.isEmpty else { return }
        currentIndex = (currentIndex - 1 + tracks.count) % tracks.count
        if isPlaying { playCurrent() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.isPlaying, self.player === player else { return }
            self.nextTrack()
        }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func integer(_ value: Any) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.intValue
    }

    private static func flag(_ value: Any?) -> Bool? {
        guard let value = value as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }
}
