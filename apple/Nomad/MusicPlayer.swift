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
    /// Lecture voulue (bouton Pause affiché), même pendant un chargement.
    private(set) var isPlaying = false
    /// Lecture voulue mais à l'arrêt, faute de données (réseau lent ou coupé) : roue d'attente.
    private(set) var isBuffering = false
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
    @ObservationIgnored private var failedItem: AVPlayerItem?
    @ObservationIgnored private var controlObservation: NSKeyValueObservation?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Saut en cours : le temps du lecteur n'est pas encore le bon.
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var seekId = 0
    /// Surveillance d'un flux figé, comme l'appli web : position et date de la dernière avancée.
    @ObservationIgnored private var stall = (time: -1.0, since: Date(), retries: 0, retryAt: 0.0)
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    /// Pause imposée par iOS (appel, Siri…) : reprise à la fin de l'interruption si iOS le propose.
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var externalPauseAt = Date.distantPast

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
        // État réel du lecteur : en lecture, en attente de données, ou arrêté hors de l'appli
        controlObservation = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.controlStatusChanged() }
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { if let item { self?.itemFailed(item) } }
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated { self?.interrupted(began: type == .began, shouldResume: options.contains(.shouldResume)) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            // Casque débranché, voiture déconnectée : iOS coupe le son, l'appli se met en pause
            guard reason == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { self?.pause() }
        })
        // L'appli peut être fermée par iOS en arrière-plan : la position est gardée
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        })
        #endif
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self?.watch()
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
        isBuffering = false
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
        seeking = true
        seekId += 1
        let id = seekId
        position = seconds
        stall.since = Date()
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in
                // Un saut remplacé par un autre se termine aussitôt : seul le dernier compte
                guard let self, id == self.seekId else { return }
                self.seeking = false
                self.updateNowPlaying()
            }
        }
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
            isPlaying = true
        } else {
            next()
        }
    }

    private func stopAtEnd() {
        player.pause()
        isPlaying = false
        isBuffering = false
        seek(to: 0)
        save()
    }

    private func load(_ i: Int, at offset: Double = 0) {
        guard queue.indices.contains(i) else { return }
        // Relance du même titre (flux coupé) : il garde ses essais et sa pochette
        let reload = i == index && player.currentItem != nil
        stall = (time: -1, since: Date(), retries: reload ? stall.retries : 0, retryAt: reload ? stall.retryAt : 0)
        if current != nil, i != index { report("stopped") }
        if i > index { queuedCount = max(0, queuedCount - (i - index)) }
        index = i
        let track = queue[i]
        let local = DownloadManager.shared.localTrack(track.id)
        let url = local ?? API.shared.url(track.audioPath ?? "")
        var options: [String: Any] = [AVURLAssetHTTPCookiesKey: API.shared.cookies]
        // Fichier sur l'appareil : minutage exact (un MP3 à débit variable sinon se place mal après un saut)
        if local != nil { options[AVURLAssetPreferPreciseDurationAndTimingKey] = true }
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, item === self.player.currentItem else { return }
                if item.status == .readyToPlay { self.failures = 0 }
                if item.status == .failed { self.itemFailed(item) }
            }
        }
        position = offset
        duration = Double(track.duration ?? 0) / 1000
        Audio.activate()
        player.replaceCurrentItem(with: item)
        if offset > 0 { seek(to: offset) }
        player.play()
        isPlaying = true
        if !reload {
            artwork = nil
            loadArtwork(for: track)
        }
        updateNowPlaying()
        report("playing")
        save()
        if radio, queue.count - i < 3 { Task { await extendRadio() } }
    }

    /// Titre illisible ou flux coupé. En cours de titre, on reprend d'abord au même endroit (coupure
    /// passagère) ; sinon titre suivant, sans dévider toute la file si le serveur est injoignable.
    private func itemFailed(_ item: AVPlayerItem) {
        guard item === player.currentItem, item !== failedItem else { return }
        failedItem = item
        failures += 1
        if failures == 1, position > 5 {
            load(index, at: position)
        } else if failures >= 3 || !hasNext {
            failures = 0
            player.pause()
            isPlaying = false
            isBuffering = false
            updateNowPlaying()
            MusicLibrary.shared.toast = "Lecture impossible : serveur injoignable ?"
        } else {
            next()
        }
    }

    /// Suit l'état réel d'AVPlayer : l'écran de verrouillage et CarPlay n'avancent que si le son
    /// avance vraiment (sinon le temps y défilait seul pendant un blocage, puis revenait en arrière).
    private func controlStatusChanged() {
        guard let item = player.currentItem else { return }
        switch player.timeControlStatus {
        case .playing:
            isBuffering = false
            if !isPlaying { isPlaying = true }
        case .waitingToPlayAtSpecifiedRate:
            isBuffering = isPlaying
        case .paused:
            isBuffering = false
            // Fin du titre : trackEnded s'en charge
            let end = item.duration.seconds
            let atEnd = end.isFinite && item.currentTime().seconds >= end - 1
            if isPlaying, !atEnd {
                // Arrêté hors de l'appli (appel, Siri, autre appli audio…)
                isPlaying = false
                externalPauseAt = Date()
                report("paused")
                save()
            }
        @unknown default:
            break
        }
        updateNowPlaying()
    }

    private func interrupted(began: Bool, shouldResume: Bool) {
        if began {
            resumeAfterInterruption = isPlaying || Date().timeIntervalSince(externalPauseAt) < 2
            if isPlaying {
                isPlaying = false
                isBuffering = false
                updateNowPlaying()
                save()
            }
        } else if shouldResume, resumeAfterInterruption {
            resumeAfterInterruption = false
            resume()
        }
    }

    /// Flux figé sans erreur (VPN ou réseau mobile qui ne transmet plus rien) : AVPlayer attendrait
    /// indéfiniment. Comme l'appli web : une lecture voulue qui n'avance plus depuis 10 s repart du
    /// même endroit sur une nouvelle connexion ; après 3 relances, titre suivant.
    private func watch() {
        guard isPlaying, !seeking, let item = player.currentItem else {
            stall.since = Date()
            return
        }
        let t = item.currentTime().seconds
        guard t.isFinite else { return }
        if t != stall.time {
            if t > stall.retryAt + 5 { stall.retries = 0 } // le titre est vraiment reparti
            stall.time = t
            stall.since = Date()
            return
        }
        guard Date().timeIntervalSince(stall.since) >= 10 else { return }
        stall.since = Date()
        if stall.retries >= 3 {
            stall.retries = 0
            MusicLibrary.shared.toast = "Titre bloqué : titre suivant"
            if hasNext { next() } else { pause() }
            return
        }
        stall.retries += 1
        stall.retryAt = t
        load(index, at: t)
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
        if !seeking, time.seconds.isFinite { position = time.seconds }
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
        if !seeking, player.currentItem != nil {
            let t = player.currentTime().seconds
            if t.isFinite { position = t }
        }
        // Le temps n'avance sur l'écran de verrouillage que si le son avance vraiment
        let advancing = isPlaying && player.timeControlStatus == .playing
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.displayTitle,
            MPMediaItemPropertyArtist: track.grandparentTitle ?? "",
            MPMediaItemPropertyAlbumTitle: track.parentTitle ?? "",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: advancing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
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
