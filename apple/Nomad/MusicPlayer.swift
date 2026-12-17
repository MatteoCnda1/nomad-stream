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

enum RepeatMode: String, Codable {
    case off, all, one

    var next: RepeatMode { self == .off ? .all : self == .all ? .one : .off }
    var symbol: String { self == .one ? "repeat.1" : "repeat" }
}

/// Lecteur de musique : file d'attente (titres ajoutés à la main, puis la suite de l'album ou de la
/// playlist), aléatoire, répétition, radio, minuterie, reprise au lancement ; commandes de l'écran de
/// verrouillage, du casque et de CarPlay.
@MainActor @Observable
final class MusicPlayer {
    static let shared = MusicPlayer()
    /// Changement de titre, d'état ou de file (CarPlay se met à jour).
    static let didChange = Notification.Name("MusicPlayer.didChange")

    private(set) var queue: [MediaItem] = []
    private(set) var index = 0
    /// Titres ajoutés à la main (« Ajouter à la file d'attente ») : ils passent juste après le titre en cours.
    private(set) var queuedCount = 0
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    /// File prolongée par la radio quand elle arrive au bout.
    private(set) var radio = false
    private(set) var context: PlayContext?
    private(set) var shuffle = UserDefaults.standard.bool(forKey: "music.shuffle")
    private(set) var repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: "music.repeat") ?? "") ?? .off
    private(set) var sleepAt: Date?
    private(set) var sleepAtTrackEnd = false
    /// Lecteur plein écran affiché (mini-lecteur, démo des captures).
    var showsFullPlayer = false

    var current: MediaItem? { queue.indices.contains(index) ? queue[index] : nil }
    var hasNext: Bool { index + 1 < queue.count || radio || repeatMode != .off }
    var queueTitle: String? { context?.title }
    var queuedTracks: [MediaItem] { Array(queue.dropFirst(index + 1).prefix(queuedCount)) }
    var upcoming: [MediaItem] { Array(queue.dropFirst(index + 1 + queuedCount)) }

    /// Ordre d'origine de l'album ou de la playlist, pour sortir du mode aléatoire.
    private var contextTracks: [MediaItem] = []
    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var artwork: MPMediaItemArtwork?
    private var lastReport = Date.distantPast
    private var lastSave = Date.distantPast
    private var sleepTask: Task<Void, Never>?
    /// Titres illisibles d'affilée (réseau coupé…).
    private var failures = 0

    private init() {
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.trackEnded()
            }
        }
        setupRemoteCommands()
        restore()
    }

    // MARK: Lancer la lecture

    /// Lit une liste de titres. `startAt` : titre choisi ; sans lui, le premier (ou un titre au hasard
    /// en mode aléatoire).
    func play(_ tracks: [MediaItem], startAt: Int? = nil, context: PlayContext? = nil, radio: Bool = false) {
        let playable = tracks.filter { $0.audioPath != nil }
        guard !playable.isEmpty else { return }
        if current != nil { report("stopped") }
        contextTracks = playable
        self.context = context
        self.radio = radio
        queuedCount = 0
        var start = 0
        if let startAt, tracks.indices.contains(startAt) { start = playable.firstIndex(of: tracks[startAt]) ?? 0 }
        if shuffle, !radio, playable.count > 1 {
            var rest = playable
            let first = rest.remove(at: startAt == nil ? Int.random(in: rest.indices) : start)
            queue = [first] + rest.shuffled()
            start = 0
        } else {
            queue = playable
        }
        if let context { MusicLibrary.shared.noteRecent(context) }
        index = start
        load(start)
    }

    /// Lecture aléatoire : active le mode aléatoire puis lance la liste.
    func shufflePlay(_ tracks: [MediaItem], context: PlayContext? = nil) {
        setShuffle(true)
        play(tracks, context: context)
    }

    /// Radio à partir d'un titre : titres du même artiste et d'artistes proches.
    func startRadio(from seed: MediaItem) {
        let ctx = PlayContext(kind: .radio, ref: seed.id, title: "Radio · \(seed.displayTitle)", subtitle: seed.grandparentTitle, image: seed.coverPath)
        play([seed], context: ctx, radio: true)
        Task { await extendRadio() }
    }

    /// « Lire ensuite » : en tête de la file d'attente.
    func playNext(_ tracks: [MediaItem]) {
        let t = tracks.filter { $0.audioPath != nil }
        guard !t.isEmpty else { return }
        if current == nil { return play(t) }
        queue.insert(contentsOf: t, at: index + 1)
        queuedCount += t.count
        changed()
    }

    /// « Ajouter à la file d'attente » : après les titres déjà ajoutés.
    func addToQueue(_ tracks: [MediaItem]) {
        let t = tracks.filter { $0.audioPath != nil }
        guard !t.isEmpty else { return }
        if current == nil { return play(t) }
        queue.insert(contentsOf: t, at: min(index + 1 + queuedCount, queue.count))
        queuedCount += t.count
        changed()
    }

    // MARK: Commandes

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
        report("paused")
        updateNowPlaying()
        save()
    }

    func resume() {
        guard current != nil else { return }
        // File reprise au lancement : le titre n'est chargé qu'à la première lecture
        if player.currentItem == nil { return load(index, at: position) }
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
        } else if repeatMode != .off, !contextTracks.isEmpty {
            // Répéter : on repart du début (remélangé en mode aléatoire)
            queue = shuffle ? contextTracks.shuffled() : contextTracks
            queuedCount = 0
            load(0)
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
        contextTracks = []
        index = 0
        queuedCount = 0
        context = nil
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        save()
        changed()
    }

    func toggleShuffle() { setShuffle(!shuffle) }

    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        UserDefaults.standard.set(on, forKey: "music.shuffle")
        // La suite de la file change ; le titre en cours et les titres ajoutés à la main restent
        if current != nil, !radio {
            let headEnd = min(index + queuedCount, queue.count - 1)
            let head = Array(queue[...headEnd])
            if on {
                queue = head + queue.dropFirst(headEnd + 1).shuffled()
            } else if let cur = current {
                let headIds = Set(head.map(\.id))
                let pos = contextTracks.firstIndex { $0.id == cur.id } ?? -1
                queue = head + contextTracks.dropFirst(pos + 1).filter { !headIds.contains($0.id) }
            }
        }
        changed()
    }

    func cycleRepeat() {
        repeatMode = repeatMode.next
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "music.repeat")
        changed()
    }

    // MARK: File d'attente

    /// Retire un titre à venir (indice dans `queue`).
    func remove(at i: Int) {
        guard i > index, queue.indices.contains(i) else { return }
        if i <= index + queuedCount { queuedCount -= 1 }
        queue.remove(at: i)
        changed()
    }

    /// Déplace des titres dans les titres ajoutés à la main (`queued`) ou dans la suite.
    func move(from source: IndexSet, to destination: Int, queued: Bool) {
        let start = queued ? index + 1 : index + 1 + queuedCount
        let end = queued ? index + 1 + queuedCount : queue.count
        guard start <= end else { return }
        var part = Array(queue[start..<end])
        let moving = source.sorted().compactMap { part.indices.contains($0) ? part[$0] : nil }
        for i in source.sorted(by: >) where part.indices.contains(i) { part.remove(at: i) }
        let target = destination - source.filter { $0 < destination }.count
        part.insert(contentsOf: moving, at: min(max(0, target), part.count))
        queue.replaceSubrange(start..<end, with: part)
        changed()
    }

    func clearQueued() {
        guard queuedCount > 0 else { return }
        queue.removeSubrange((index + 1)..<(index + 1 + queuedCount))
        queuedCount = 0
        changed()
    }

    // MARK: Minuterie

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepAtTrackEnd = false
        guard let minutes else { sleepAt = nil; return }
        let date = Date().addingTimeInterval(Double(minutes) * 60)
        sleepAt = date
        sleepTask = Task {
            try? await Task.sleep(for: .seconds(date.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            pause()
            sleepAt = nil
        }
    }

    func sleepAtEndOfTrack() {
        sleepTask?.cancel()
        sleepAt = nil
        sleepAtTrackEnd = true
    }

    var sleepActive: Bool { sleepAt != nil || sleepAtTrackEnd }

    // MARK: Lecture

    private func trackEnded() {
        report("stopped")
        if sleepAtTrackEnd {
            sleepAtTrackEnd = false
            stopAtEnd()
        } else if repeatMode == .one {
            seek(to: 0)
            player.play()
        } else {
            next()
        }
    }

    private func stopAtEnd() {
        player.pause()
        isPlaying = false
        seek(to: 0)
        save()
    }

    private func load(_ i: Int, at offset: Double = 0) {
        guard queue.indices.contains(i) else { return }
        if current != nil, i != index { report("stopped") }
        if i > index { queuedCount = max(0, queuedCount - (i - index)) }
        index = i
        let track = queue[i]
        let url = DownloadManager.shared.localTrack(track.id) ?? API.shared.url(track.audioPath ?? "")
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: API.shared.cookies])
        let item = AVPlayerItem(asset: asset)
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, item === self.player.currentItem else { return }
                if item.status == .readyToPlay { self.failures = 0 }
                guard item.status == .failed else { return }
                // Titre illisible : on passe au suivant, mais sans dévider toute la file si le serveur est injoignable
                self.failures += 1
                if self.failures >= 3 || !self.hasNext {
                    self.failures = 0
                    self.player.pause()
                    self.isPlaying = false
                    self.changed()
                    MusicLibrary.shared.toast = "Lecture impossible : serveur injoignable ?"
                } else {
                    self.next()
                }
            }
        }
        position = offset
        duration = Double(track.duration ?? 0) / 1000
        Audio.activate()
        player.replaceCurrentItem(with: item)
        if offset > 0 { player.seek(to: CMTime(seconds: offset, preferredTimescale: 600)) }
        player.play()
        isPlaying = true
        artwork = nil
        updateNowPlaying()
        loadArtwork(for: track)
        report("playing")
        save()
        if radio, queue.count - i < 3 { Task { await extendRadio() } }
    }

    private func extendRadio() async {
        guard let seed = queue.last ?? current else { return }
        let exclude = queue.suffix(200).map(\.id).joined(separator: ",")
        guard let more: TrackList = try? await API.shared.get("/api/music/radio", query: ["seed": seed.id, "exclude": exclude, "limit": "20"]) else { return }
        let known = Set(queue.map(\.id))
        queue.append(contentsOf: more.items.filter { !known.contains($0.id) && $0.audioPath != nil })
        changed()
    }

    private func tick(_ time: CMTime) {
        guard player.currentItem != nil else { return }
        if time.seconds.isFinite { position = time.seconds }
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        if isPlaying, Date().timeIntervalSince(lastReport) > 30 { report("playing") }
        if isPlaying, Date().timeIntervalSince(lastSave) > 15 { save() }
    }

    private func report(_ state: String) {
        guard let track = current else { return }
        lastReport = Date()
        let t = Timeline(ratingKey: track.id, key: track.key, state: state, time: Int(position * 1000), duration: Int(duration * 1000), type: "track")
        Task { await TimelineReporter.report(t) }
    }

    private func changed() {
        let c = MPRemoteCommandCenter.shared()
        c.changeShuffleModeCommand.currentShuffleType = shuffle ? .items : .off
        c.changeRepeatModeCommand.currentRepeatType = repeatMode == .one ? .one : repeatMode == .all ? .all : .off
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    // MARK: Reprise au lancement

    private struct Saved: Codable {
        var queue: [MediaItem]
        var contextTracks: [MediaItem]
        var index: Int
        var queuedCount: Int
        var position: Double
        var context: PlayContext?
        var radio: Bool
    }

    private static let stateFile: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Nomad", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("music-queue.json")
    }()

    private func save() {
        lastSave = Date()
        // File limitée autour du titre en cours (une radio peut s'allonger longtemps)
        let lower = max(0, index - 50)
        let saved = Saved(queue: Array(queue[lower..<min(queue.count, index + 450)]), contextTracks: Array(contextTracks.prefix(500)),
                          index: index - lower, queuedCount: queuedCount, position: position, context: context, radio: radio)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: Self.stateFile, options: .atomic)
    }

    private func restore() {
        guard let data = try? Data(contentsOf: Self.stateFile),
              let s = try? JSONDecoder().decode(Saved.self, from: data), s.queue.indices.contains(s.index) else { return }
        queue = s.queue
        contextTracks = s.contextTracks
        index = s.index
        queuedCount = min(s.queuedCount, max(0, queue.count - index - 1))
        position = s.position
        duration = Double(queue[index].duration ?? 0) / 1000
        context = s.context
        radio = s.radio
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
        c.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.setShuffle(e.shuffleType != .off) }
            return .success
        }
        c.changeRepeatModeCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.repeatMode = e.repeatType == .one ? .one : e.repeatType == .all ? .all : .off
                UserDefaults.standard.set(self.repeatMode.rawValue, forKey: "music.repeat")
                self.changed()
            }
            return .success
        }
        changed()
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
        changed()
    }

    private func loadArtwork(for track: MediaItem) {
        Task {
            guard let image = await Artwork.shared.image(track.coverPath), current?.id == track.id else { return }
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlaying()
        }
    }
}
