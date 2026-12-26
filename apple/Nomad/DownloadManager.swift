import Foundation
import Observation

/// Un titre téléchargé (ou en cours) : film, épisode ou titre de musique.
struct DownloadEntry: Codable, Identifiable, Hashable {
    enum State: String, Codable { case preparing, downloading, ready, failed }

    var id: String { key }
    let key: String
    var item: MediaItem
    var quality: String?
    var state: State
    var progress: Double = 0
    var message: String?
    var fileName: String?
    var size: Int64?
    var position: Double = 0
    var addedAt = Date()
    /// Titre venu d'une playlist téléchargée : effacé s'il n'est plus dans aucune.
    var viaPlaylist: Bool?

    var isTrack: Bool { item.isTrack }
}

/// Téléchargements hors connexion.
/// Vidéo : le serveur prépare une version MP4 compacte (`/api/offline/prepare`, iGPU), on attend
/// qu'elle soit prête, puis on la télécharge en arrière-plan. Musique : le fichier audio tel quel.
@MainActor @Observable
final class DownloadManager {
    static let shared = DownloadManager()

    private(set) var entries: [DownloadEntry] = []
    /// Playlists gardées sur l'appareil (comme sur le web) : leurs nouveaux titres se téléchargent,
    /// ceux retirés s'effacent. Rangées par playlist, avec son profil et ses derniers titres connus,
    /// pour ne rien effacer d'un autre profil.
    private(set) var synced: [String: SyncedPlaylist] = DownloadManager.loadSynced()
    private let transfer = TransferDelegate()
    private var polling: Set<String> = []

    private init() {
        if let data = try? Data(contentsOf: DownloadStore.indexURL),
           let saved = try? JSONDecoder().decode([DownloadEntry].self, from: data) {
            entries = saved
        }
        transfer.manager = self
        transfer.activate()
    }

    // MARK: Lecture des téléchargements

    func entry(itemId: String) -> DownloadEntry? {
        entries.first { $0.item.id == itemId && $0.state == .ready }
    }

    func fileURL(_ e: DownloadEntry) -> URL? {
        guard e.state == .ready, let name = e.fileName else { return nil }
        let url = DownloadStore.folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func localVideo(_ itemId: String) -> URL? { entry(itemId: itemId).flatMap(fileURL) }
    func localTrack(_ itemId: String) -> URL? { entry(itemId: itemId).flatMap(fileURL) }

    func status(of itemId: String) -> DownloadEntry? { entries.first { $0.item.id == itemId } }

    var videos: [DownloadEntry] { entries.filter { !$0.isTrack } }
    var tracks: [DownloadEntry] { entries.filter { $0.isTrack } }

    func savePosition(itemId: String, seconds: Double) {
        guard let i = entries.firstIndex(where: { $0.item.id == itemId }) else { return }
        entries[i].position = seconds
        persist()
    }

    var usedBytes: Int64 { entries.compactMap(\.size).reduce(0, +) }

    // MARK: Démarrage

    /// Film ou épisode : version préparée par le serveur.
    func download(video d: MediaDetail, audioIndex: Int?, quality: String) {
        guard status(of: d.item.id) == nil else { return }
        Task {
            struct Prepare: Encodable { let id: String; let audioIndex: Int?; let quality: String }
            do {
                let s: OfflineStatus = try await API.shared.post("/api/offline/prepare", json: Prepare(id: d.item.id, audioIndex: audioIndex, quality: quality))
                var e = DownloadEntry(key: s.key, item: d.item, quality: quality, state: .preparing)
                e.progress = s.progress ?? 0
                entries.insert(e, at: 0)
                persist()
                poll(s.key)
            } catch {
                var e = DownloadEntry(key: "err-\(d.item.id)", item: d.item, quality: quality, state: .failed)
                e.message = error.localizedDescription
                entries.insert(e, at: 0)
                persist()
            }
        }
    }

    /// Titres de musique : fichiers audio d'origine.
    func download(tracks: [MediaItem], viaPlaylist: Bool = false) {
        for t in tracks where status(of: t.id) == nil {
            guard let path = t.audioPath else { continue }
            var e = DownloadEntry(key: "track-\(t.id)", item: t, state: .downloading)
            if viaPlaylist { e.viaPlaylist = true }
            entries.append(e)
            transfer.start(key: e.key, url: API.shared.url(path))
        }
        persist()
    }

    // MARK: Playlists téléchargées

    struct SyncedPlaylist: Codable {
        let profileId: String
        var trackIds: [String]
    }

    /// Clé d'une playlist : « Titres likés » a le même identifiant dans chaque profil.
    private func syncKey(_ profileId: String, _ playlistId: String) -> String { "\(profileId)/\(playlistId)" }

    func isSynced(_ playlistId: String, profileId: String?) -> Bool {
        profileId.map { synced[syncKey($0, playlistId)] != nil } ?? false
    }

    /// Titres prêts sur le total téléchargeable de la playlist.
    func progress(of pl: Playlist) -> (done: Int, total: Int) {
        let tracks = pl.tracks.filter { $0.audioPath != nil }
        return (tracks.filter { status(of: $0.id)?.state == .ready }.count, tracks.count)
    }

    func enableSync(_ pl: Playlist, profileId: String) {
        synced[syncKey(profileId, pl.id)] = SyncedPlaylist(profileId: profileId, trackIds: pl.tracks.map(\.id))
        saveSynced()
        download(tracks: pl.tracks, viaPlaylist: true)
    }

    func disableSync(_ playlistId: String, profileId: String) {
        synced[syncKey(profileId, playlistId)] = nil
        saveSynced()
        prune()
    }

    /// Playlists du profil à jour (chargées du serveur ou modifiées ici) : titres ajoutés téléchargés,
    /// titres retirés effacés, playlist supprimée oubliée.
    func sync(profileId: String, playlists: [Playlist]) {
        var wanted: [MediaItem] = []
        for (key, sp) in synced where sp.profileId == profileId {
            let id = String(key.dropFirst(profileId.count + 1))
            if let pl = playlists.first(where: { $0.id == id }) {
                synced[key]?.trackIds = pl.tracks.map(\.id)
                wanted += pl.tracks
            } else {
                synced[key] = nil
            }
        }
        saveSynced()
        download(tracks: wanted, viaPlaylist: true)
        prune()
    }

    /// Efface les titres venus d'une playlist qui ne sont plus dans aucune playlist téléchargée.
    private func prune() {
        let keep = Set(synced.values.flatMap(\.trackIds))
        for e in entries where e.viaPlaylist == true && !keep.contains(e.item.id) { remove(e) }
    }

    private static let syncedKey = "download.playlists"

    private static func loadSynced() -> [String: SyncedPlaylist] {
        guard let data = UserDefaults.standard.data(forKey: syncedKey),
              let value = try? JSONDecoder().decode([String: SyncedPlaylist].self, from: data) else { return [:] }
        return value
    }

    private func saveSynced() {
        if let data = try? JSONEncoder().encode(synced) { UserDefaults.standard.set(data, forKey: Self.syncedKey) }
    }

    /// Place libre sur l'appareil (affichée sous les téléchargements).
    var freeBytes: Int64? {
        let values = try? DownloadStore.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    func remove(_ e: DownloadEntry) {
        transfer.cancel(key: e.key)
        if let name = e.fileName { try? FileManager.default.removeItem(at: DownloadStore.folder.appendingPathComponent(name)) }
        entries.removeAll { $0.key == e.key }
        persist()
    }

    func retry(_ e: DownloadEntry) {
        remove(e)
        if e.isTrack { download(tracks: [e.item]) }
        else {
            Task {
                guard let d: MediaDetail = try? await API.shared.get("/api/metadata/\(e.item.id)") else { return }
                download(video: d, audioIndex: nil, quality: e.quality ?? "720p")
            }
        }
    }

    /// Reprend le suivi au lancement : préparations côté serveur et téléchargements interrompus.
    func resume() {
        for e in entries where e.state == .preparing { poll(e.key) }
        transfer.pending { [weak self] running in
            guard let self else { return }
            for e in self.entries where e.state == .downloading && !running.contains(e.key) {
                let path = e.isTrack ? (e.item.audioPath ?? "") : "/api/offline/file/\(e.key).mp4"
                self.transfer.start(key: e.key, url: API.shared.url(path))
            }
        }
    }

    // MARK: Suivi

    private func poll(_ key: String) {
        guard !polling.contains(key) else { return }
        polling.insert(key)
        Task {
            defer { polling.remove(key) }
            while let i = entries.firstIndex(where: { $0.key == key }), entries[i].state == .preparing {
                do {
                    let s: OfflineStatus = try await API.shared.get("/api/offline/status/\(key)")
                    guard let j = entries.firstIndex(where: { $0.key == key }) else { return }
                    switch s.state {
                    case "ready":
                        entries[j].state = .downloading
                        entries[j].progress = 0
                        persist()
                        transfer.start(key: key, url: API.shared.url("/api/offline/file/\(key).mp4"))
                        return
                    case "error":
                        entries[j].state = .failed
                        entries[j].message = s.error ?? "Conversion impossible"
                        persist()
                        return
                    default:
                        entries[j].progress = s.progress ?? 0
                    }
                } catch let e as APIError where e.status == 404 {
                    // Le serveur a redémarré et oublié la préparation : on la relance
                    if let j = entries.firstIndex(where: { $0.key == key }) {
                        entries[j].state = .failed
                        entries[j].message = "Préparation perdue par le serveur, réessaie"
                        persist()
                    }
                    return
                } catch {
                    // Hors connexion : on réessaie plus tard
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    fileprivate func progressed(key: String, written: Int64, total: Int64) {
        guard let i = entries.firstIndex(where: { $0.key == key }) else { return }
        entries[i].state = .downloading
        entries[i].progress = total > 0 ? Double(written) / Double(total) : 0
    }

    /// Fichier déjà déplacé dans le dossier des téléchargements par le délégué.
    fileprivate func finished(key: String, fileName: String, size: Int64) {
        guard let i = entries.firstIndex(where: { $0.key == key }) else {
            try? FileManager.default.removeItem(at: DownloadStore.folder.appendingPathComponent(fileName))
            return
        }
        entries[i].state = .ready
        entries[i].progress = 1
        entries[i].fileName = fileName
        entries[i].size = size
        entries[i].message = nil
        persist()
    }

    fileprivate func failed(key: String, message: String) {
        guard let i = entries.firstIndex(where: { $0.key == key }) else { return }
        entries[i].state = .failed
        entries[i].message = message
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: DownloadStore.indexURL, options: .atomic) }
    }

}

/// Emplacement des fichiers téléchargés (exclus de la sauvegarde iCloud).
enum DownloadStore {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("Nomad/Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    static var indexURL: URL { folder.deletingLastPathComponent().appendingPathComponent("downloads.json") }

    static func destination(for key: String, suggested: String?) -> URL {
        let ext = (suggested as NSString?)?.pathExtension.lowercased() ?? ""
        let fallback = key.hasPrefix("track-") ? "m4a" : "mp4"
        let name = key.replacingOccurrences(of: "/", with: "_") + "." + (ext.isEmpty ? fallback : ext)
        return folder.appendingPathComponent(name)
    }
}

/// Transferts en arrière-plan (continuent quand l'appli est fermée).
final class TransferDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let identifier = "com.matteocnda.nomad.downloads"
    /// Appelé quand iOS relance l'appli pour terminer les transferts.
    nonisolated(unsafe) static var backgroundCompletion: (() -> Void)?

    weak var manager: DownloadManager?
    private var session: URLSession!
    private var lastProgress: [String: Date] = [:]
    private let lock = NSLock()

    func activate() {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.httpCookieStorage = .shared
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func start(key: String, url: URL) {
        var req = URLRequest(url: url)
        if let cookie = HTTPCookie.requestHeaderFields(with: API.shared.cookies)["Cookie"] {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        let task = session.downloadTask(with: req)
        task.taskDescription = key
        task.resume()
    }

    func cancel(key: String) {
        session.getAllTasks { tasks in tasks.filter { $0.taskDescription == key }.forEach { $0.cancel() } }
    }

    func pending(_ done: @escaping @MainActor (Set<String>) -> Void) {
        session.getAllTasks { tasks in
            let keys = Set(tasks.compactMap(\.taskDescription))
            Task { @MainActor in done(keys) }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let key = downloadTask.taskDescription else { return }
        lock.lock()
        let now = Date()
        let due = now.timeIntervalSince(lastProgress[key] ?? .distantPast) > 0.5
        if due { lastProgress[key] = now }
        lock.unlock()
        guard due else { return }
        Task { @MainActor [weak self] in self?.manager?.progressed(key: key, written: totalBytesWritten, total: totalBytesExpectedToWrite) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let key = downloadTask.taskDescription else { return }
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            Task { @MainActor [weak self] in self?.manager?.failed(key: key, message: "Téléchargement refusé (HTTP \(code))") }
            return
        }
        // Le fichier temporaire disparaît au retour de cette méthode : on le déplace tout de suite
        let dest = DownloadStore.destination(for: key, suggested: downloadTask.response?.suggestedFilename)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            let size = Int64((try? dest.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            let name = dest.lastPathComponent
            Task { @MainActor [weak self] in self?.manager?.finished(key: key, fileName: name, size: size) }
        } catch {
            let message = error.localizedDescription
            Task { @MainActor [weak self] in self?.manager?.failed(key: key, message: message) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let key = task.taskDescription else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        let message = error.localizedDescription
        Task { @MainActor [weak self] in self?.manager?.failed(key: key, message: message) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            Self.backgroundCompletion?()
            Self.backgroundCompletion = nil
        }
    }
}
