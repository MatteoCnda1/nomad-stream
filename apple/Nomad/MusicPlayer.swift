import AVFoundation
import Foundation
import MediaPlayer
import Observation
#if os(iOS)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

/// Session audio : lecture en arrière-plan, écran de verrouillage, CarPlay, AirPlay.
enum Audio {
    static func activate() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? session.setActive(true)
        #endif
    }
}

/// Lecteur de musique : file d'attente, radio, commandes de l'écran de verrouillage et de CarPlay.
@MainActor @Observable
final class MusicPlayer {
    static let shared = MusicPlayer()

    private(set) var queue: [MediaItem] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    /// File prolongée par la radio quand elle arrive au bout.
    private(set) var radio = false
    private(set) var queueTitle: String?

    var current: MediaItem? { queue.indices.contains(index) ? queue[index] : nil }
    var hasNext: Bool { index + 1 < queue.count || radio }

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var artwork: MPMediaItemArtwork?
    private var lastReport = Date.distantPast

    private init() {
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.report("stopped")
                self.next()
            }
        }
        setupRemoteCommands()
    }

    // MARK: Commandes

    func play(_ tracks: [MediaItem], startAt: Int = 0, title: String? = nil, radio: Bool = false) {
        let playable = tracks.filter { $0.audioPath != nil }
        guard !playable.isEmpty else { return }
        if current != nil { report("stopped") }
        queue = playable
        queueTitle = title
        self.radio = radio
        let start = tracks.indices.contains(startAt) ? playable.firstIndex(of: tracks[startAt]) ?? 0 : 0
        load(start)
    }

    func shuffle(_ tracks: [MediaItem], title: String? = nil) {
        play(tracks.shuffled(), title: title)
    }

    /// Radio à partir d'un titre : titres du même artiste et d'artistes proches.
    func startRadio(from seed: MediaItem) {
        play([seed], title: "Radio · \(seed.displayTitle)", radio: true)
        Task { await extendRadio() }
    }

    func enqueue(_ tracks: [MediaItem]) {
        if queue.isEmpty { play(tracks) } else { queue.append(contentsOf: tracks.filter { $0.audioPath != nil }) }
    }

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
        report("paused")
        updateNowPlaying()
    }

    func resume() {
        guard current != nil else { return }
        Audio.activate()
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func next() {
        if index + 1 < queue.count {
            load(index + 1)
        } else if radio {
            Task {
                await extendRadio()
                if index + 1 < queue.count { load(index + 1) } else { stopAtEnd() }
            }
        } else {
            stopAtEnd()
        }
    }

    func previous() {
        if position > 3 || index == 0 { seek(to: 0) } else { load(index - 1) }
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        load(i)
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        position = seconds
        updateNowPlaying()
    }

    func stop() {
        report("stopped")
        player.replaceCurrentItem(with: nil)
        queue = []
        index = 0
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func stopAtEnd() {
        player.pause()
        isPlaying = false
        seek(to: 0)
    }

    // MARK: Lecture

    private func load(_ i: Int) {
        guard queue.indices.contains(i) else { return }
        if current != nil, i != index { report("stopped") }
        index = i
        let track = queue[i]
        let url = DownloadManager.shared.localTrack(track.id) ?? API.shared.url(track.audioPath ?? "")
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: API.shared.cookies])
        let item = AVPlayerItem(asset: asset)
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, item === self.player.currentItem, item.status == .failed else { return }
                // Titre illisible : on passe au suivant plutôt que de bloquer la file
                self.next()
            }
        }
        position = 0
        duration = Double(track.duration ?? 0) / 1000
        Audio.activate()
        player.replaceCurrentItem(with: item)
        player.play()
        isPlaying = true
        artwork = nil
        updateNowPlaying()
        loadArtwork(for: track)
        report("playing")
        if radio, queue.count - i < 3 { Task { await extendRadio() } }
    }

    private func extendRadio() async {
        guard let seed = queue.last ?? current else { return }
        let exclude = queue.suffix(200).map(\.id).joined(separator: ",")
        guard let more: TrackList = try? await API.shared.get("/api/music/radio", query: ["seed": seed.id, "exclude": exclude, "limit": "20"]) else { return }
        let known = Set(queue.map(\.id))
        queue.append(contentsOf: more.items.filter { !known.contains($0.id) && $0.audioPath != nil })
    }

    private func tick(_ time: CMTime) {
        if time.seconds.isFinite { position = time.seconds }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        if isPlaying, Date().timeIntervalSince(lastReport) > 30 { report("playing") }
    }

    private func report(_ state: String) {
        guard let track = current else { return }
        lastReport = Date()
        let t = Timeline(ratingKey: track.id, key: track.key, state: state, time: Int(position * 1000), duration: Int(duration * 1000), type: "track")
        Task { await TimelineReporter.report(t) }
    }

    // MARK: Écran de verrouillage, CarPlay, commandes du casque

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.resume() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.toggle() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.seek(to: e.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.displayTitle,
            MPMediaItemPropertyArtist: track.grandparentTitle ?? "",
            MPMediaItemPropertyAlbumTitle: track.parentTitle ?? "",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        #endif
    }

    private func loadArtwork(for track: MediaItem) {
        guard let path = track.coverPath else { return }
        Task {
            var req = URLRequest(url: API.shared.url(path))
            req.setValue(HTTPCookie.requestHeaderFields(with: API.shared.cookies)["Cookie"], forHTTPHeaderField: "Cookie")
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let image = PlatformImage(data: data), current?.id == track.id else { return }
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlaying()
        }
    }
}
