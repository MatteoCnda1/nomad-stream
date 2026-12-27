import AVFoundation
import Foundation
import Observation

/// Qualité choisie pour la vidéo (mêmes paliers que la PWA et le serveur).
enum VideoQuality: String, CaseIterable, Identifiable {
    case auto, original, q1080 = "1080p", q720 = "720p", q480 = "480p", q360 = "360p"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "Auto"
        case .original: "Originale"
        default: rawValue
        }
    }

    static var saved: VideoQuality {
        get { VideoQuality(rawValue: UserDefaults.standard.string(forKey: "videoQuality") ?? "") ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "videoQuality") }
    }
}

/// Ce qu'on demande au lecteur : un titre du serveur, ou un téléchargement.
struct PlayRequest: Identifiable {
    let id = UUID()
    let itemId: String
    var localFile: URL? = nil
    var fallbackTitle: String? = nil
    var startAt: Double? = nil
}

/// Une lecture vidéo : choix du flux (fichier direct, conversion iGPU de la passerelle, conversion
/// Plex), reprise, rapports de position, pistes, épisode suivant. Même logique que le lecteur web.
@MainActor @Observable
final class VideoSession {
    enum Mode: String { case local = "Téléchargement", direct = "Lecture directe", tx = "Conversion iGPU", plex = "Conversion Plex" }

    let player = AVPlayer()
    private(set) var detail: MediaDetail?
    private(set) var title: String
    private(set) var status: String? = "Chargement…"
    private(set) var error: String?
    private(set) var mode: Mode?
    private(set) var nextEpisode: MediaItem?
    /// Compte à rebours avant l'épisode suivant (fin d'épisode).
    private(set) var countdown: Int?
    var audioId: Int?
    var subtitleId: Int?
    var quality: VideoQuality = .saved
    /// Mesures de la lecture (panneau Statistiques, bilan envoyé au serveur à la fermeture).
    private(set) var tracker: PlaybackTracker

    private let request: PlayRequest
    private var itemId: String
    private var localFile: URL?
    private var tracksChanged = false
    private var plexSession: String?
    private var txJob: String?
    private var txRefused = false
    private var position: Double = 0
    private var loadId = 0
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var timers: [Timer] = []
    private var controlObservation: NSKeyValueObservation?
    private var countdownTask: Task<Void, Never>?
    private var closed = false
    /// Passer à l'épisode suivant (fourni par la vue : nouvelle requête).
    var onNext: ((MediaItem) -> Void)?

    init(request: PlayRequest) {
        self.request = request
        itemId = request.itemId
        localFile = request.localFile
        title = request.fallbackTitle ?? ""
        tracker = PlaybackTracker(itemId: request.itemId)
        tracker.summary.title = request.fallbackTitle
        #if os(iOS)
        player.allowsExternalPlayback = true
        #endif
        player.preventsDisplaySleepDuringVideoPlayback = true
    }

    // MARK: Démarrage

    func start() async {
        MusicPlayer.shared.pause()
        Audio.activate()
        installObservers()
        if let localFile {
            mode = .local
            if let saved = DownloadManager.shared.entry(itemId: itemId) {
                title = saved.item.displayTitle
                position = request.startAt ?? saved.position
            }
            tracker.summary.title = title
            tracker.loading(mode: "local", quality: nil)
            play(url: localFile, at: position)
            detail = try? await API.shared.get("/api/metadata/\(itemId)")
            return
        }
        do {
            let d: MediaDetail = try await API.shared.get("/api/metadata/\(itemId)")
            detail = d
            title = d.item.isEpisode ? "\(d.item.grandparentTitle ?? "") · \(d.item.displayTitle)" : d.item.displayTitle
            tracker.summary.title = title
            audioId = d.defaultAudio?.id
            subtitleId = d.defaultSubtitle?.id
            if d.missing == true { return fail("Le fichier de ce titre n'est plus sur le disque du serveur.") }
            let offset = Double(d.item.viewOffset ?? 0) / 1000
            position = request.startAt ?? (offset > 5 ? offset : 0)
            await load(at: position)
            if d.item.isEpisode { nextEpisode = try? await (API.shared.get("/api/metadata/\(d.item.id)/next") as NextEpisode).next }
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Changement de piste ou de qualité : nouveau flux au même endroit.
    func reload() {
        tracksChanged = true
        VideoQuality.saved = quality
        Task { await load(at: currentTime) }
    }

    /// Requête du panneau Statistiques pour l'état du transcodeur.
    var statsQuery: String? {
        if let txJob { return "job=\(txJob)" }
        if let plexSession { return "session=\(plexSession)" }
        return nil
    }

    func retry() {
        error = nil
        Task { if detail == nil { await start() } else { await load(at: position) } }
    }

    private func load(at start: Double) async {
        guard let d = detail else { return }
        loadId += 1
        let id = loadId
        await stopRemote()
        error = nil
        let audio = d.audioStreams.first { $0.id == audioId }
        let defaultAudio = audioId == d.defaultAudio?.id
        let subtitles = subtitleId != nil

        // 1. Lecture directe : AVPlayer lit le fichier par plages HTTP, sans conversion
        let wantsOriginal = quality == .auto || quality == .original
        if wantsOriginal, !directRefused, defaultAudio, !subtitles, canDirectPlay(d), let path = d.directStreamUrl {
            mode = .direct
            status = "Lecture directe…"
            tracker.loading(mode: "direct", quality: "original")
            play(url: API.shared.url(path), at: start)
            return
        }

        // 2. Conversion iGPU de la passerelle, plusieurs qualités à la fois (ABR natif d'AVPlayer)
        if !subtitles, quality != .original, !txRefused, await txAvailable() {
            guard id == loadId else { return }
            status = "Préparation du flux…"
            struct Start: Encodable { let id: String; let audioIndex: Int?; let start: Double }
            do {
                let tx: TxSession = try await API.shared.post("/api/tx/start", json: Start(id: d.item.id, audioIndex: audio?.index, start: start))
                guard id == loadId, !closed else { await API.shared.fire("/api/tx/\(tx.job)/stop"); return }
                txJob = tx.job
                mode = .tx
                var path = tx.master
                if let locked = tx.variants.first(where: { $0.id == quality.rawValue }) {
                    path = "/api/tx/\(tx.job)/v\(locked.index)/index.m3u8"
                }
                tracker.loading(mode: "abr", quality: quality == .auto ? nil : quality.rawValue)
                play(url: API.shared.url(path), at: start)
                return
            } catch let e as APIError where e.status == 503 {
                return fail(e.localizedDescription.isEmpty ? "Le serveur est occupé. Réessaie dans quelques minutes." : e.localizedDescription)
            } catch let e as APIError where e.status == 404 {
                return fail("Le fichier de ce titre n'est plus sur le disque du serveur.")
            } catch {
                txRefused = true // source non prise en charge : conversion par Plex
            }
        }

        // 3. Conversion Plex : sous-titres incrustés, original d'un MKV, ou repli
        var q = quality == .auto ? (canCopyVideo(d) && !subtitles ? "original" : "720p") : quality.rawValue
        if subtitles && q == "original" { q = "1080p" }
        let session = "nomad-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        plexSession = session
        mode = .plex
        status = "Préparation du flux \(q)…"
        tracker.loading(mode: "hls", quality: q)
        var comps = URLComponents(url: API.shared.url("/api/stream/hls/start.m3u8"), resolvingAgainstBaseURL: false)!
        var query = [
            URLQueryItem(name: "id", value: d.item.id),
            URLQueryItem(name: "session", value: session),
            URLQueryItem(name: "client", value: API.deviceId),
            URLQueryItem(name: "quality", value: q),
            URLQueryItem(name: "offset", value: String(Int(start))),
        ]
        if let mi = d.mediaIndex, mi > 0 { query.append(URLQueryItem(name: "mediaIndex", value: String(mi))) }
        if tracksChanged, let partId = d.item.partId {
            query.append(URLQueryItem(name: "partId", value: partId))
            if let audioId { query.append(URLQueryItem(name: "audioStreamID", value: String(audioId))) }
            query.append(URLQueryItem(name: "subtitleStreamID", value: String(subtitleId ?? 0)))
        }
        comps.queryItems = query
        play(url: comps.url!, at: start)
    }

    private func canDirectPlay(_ d: MediaDetail) -> Bool {
        ["mp4", "m4v", "mov"].contains(d.container ?? "")
            && ["h264", "hevc"].contains(d.videoCodec ?? "")
            && ["aac", "mp3", "ac3", "eac3", "alac"].contains(d.audioCodec ?? "")
    }

    private func canCopyVideo(_ d: MediaDetail) -> Bool { d.videoCodec == "h264" }

    private func txAvailable() async -> Bool {
        let caps: TxAvailability? = try? await API.shared.get("/api/tx/available")
        return caps?.available == true
    }

    private func play(url: URL, at start: Double) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: API.shared.cookies])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in self?.itemStatusChanged(item, start: start) }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private var seekedItem: AVPlayerItem?

    private func itemStatusChanged(_ item: AVPlayerItem, start: Double) {
        guard item == player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            status = nil
            if seekedItem !== item, start > 1 {
                seekedItem = item
                player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 2, preferredTimescale: 600))
            }
            player.play()
        case .failed:
            let message = item.error?.localizedDescription ?? "Lecture impossible"
            tracker.event("erreur : \(message)")
            if mode == .direct || mode == .tx {
                // Le fichier ne passe pas tel quel : flux suivant (iGPU, puis Plex)
                if mode == .tx { txRefused = true } else { directRefused = true }
                Task { await load(at: position) }
            } else {
                fail(message)
            }
        default: break
        }
    }

    private var directRefused = false

    private func fail(_ message: String) {
        status = nil
        error = message
        tracker.summary.error = message
    }

    // MARK: Suivi

    var currentTime: Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : position
    }

    private func installObservers() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                if time.seconds.isFinite, time.seconds > 0 { self.position = time.seconds }
                self.checkCredits()
                if self.player.timeControlStatus == .playing {
                    self.tracker.summary.watchedS += 1
                    if self.tracker.summary.watchedS % 15 == 0 { self.tracker.absorb(self.player.currentItem) }
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.finished()
            }
        }
        controlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self else { return }
                self.tracker.controlStatus(player.timeControlStatus, waitingReason: player.reasonForWaitingToPlay)
                // iPhone et Mac : la barre du haut du lecteur suit la lecture (en attente de données, on ne change rien)
                if player.timeControlStatus != .waitingToPlayAtSpecifiedRate { self.isPlaying = player.timeControlStatus == .playing }
            }
        }
        let report = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.player.timeControlStatus == .playing else { return }
                self.sendTimeline("playing")
            }
        }
        let ping = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let session = self?.plexSession else { return }
                Task { await API.shared.fire("/api/stream/hls/ping?session=\(session)") }
            }
        }
        timers = [report, ping]
    }

    private var durationMs: Int {
        let d = player.currentItem?.duration.seconds ?? .nan
        return d.isFinite ? Int(d * 1000) : (detail?.item.duration ?? 0)
    }

    private func sendTimeline(_ state: String) {
        let t = Timeline(ratingKey: itemId, key: detail?.item.key, state: state, time: Int(position * 1000), duration: durationMs)
        if localFile != nil { DownloadManager.shared.savePosition(itemId: itemId, seconds: position) }
        Task { await TimelineReporter.report(t) }
    }

    /// En lecture (pas en pause ni en chargement) : la barre du haut du lecteur se cache alors.
    private(set) var isPlaying = false

    func playStateChanged(playing: Bool) {
        isPlaying = playing
        sendTimeline(playing ? "playing" : "paused")
    }

    // MARK: Épisode suivant

    private func checkCredits() {
        guard countdown == nil, nextEpisode != nil, let credits = detail?.creditsStart, credits > 0 else { return }
        if position * 1000 >= credits { startCountdown() }
    }

    private func finished() {
        sendTimeline("stopped")
        if nextEpisode != nil { startCountdown() }
    }

    private func startCountdown() {
        guard countdownTask == nil, UserDefaults.standard.object(forKey: "autoNext") as? Bool ?? true else {
            if countdown == nil { countdown = 0 }
            return
        }
        countdown = 10
        countdownTask = Task { [weak self] in
            while let self, let c = self.countdown, c > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.countdown = (self.countdown ?? 1) - 1
            }
            guard let self, !Task.isCancelled else { return }
            self.playNext()
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
        nextEpisode = nil
    }

    func playNext() {
        guard let next = nextEpisode else { return }
        countdownTask?.cancel()
        onNext?(next)
    }

    // MARK: Fin

    private func stopRemote() async {
        if let s = plexSession { plexSession = nil; await API.shared.fire("/api/stream/hls/stop?session=\(s)") }
        if let j = txJob { txJob = nil; await API.shared.fire("/api/tx/\(j)/stop") }
    }

    func close() {
        guard !closed else { return }
        closed = true
        loadId += 1
        sendTimeline("stopped")
        tracker.absorb(player.currentItem)
        tracker.send(endReason: error != nil ? "error" : "closed")
        player.pause()
        player.replaceCurrentItem(with: nil)
        timers.forEach { $0.invalidate() }
        countdownTask?.cancel()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        statusObservation = nil
        controlObservation = nil
        Task { await stopRemote() }
    }
}
