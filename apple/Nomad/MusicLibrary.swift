import Foundation
import Observation

/// D'où vient la musique en cours : album, playlist, artiste, mix… (« Lecture en cours depuis »,
/// « Récemment écoutés »).
struct PlayContext: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case album, artist, playlist, genre, radio, search, downloads }

    var kind: Kind
    /// Identifiant de l'album, de la playlist, de l'artiste, du genre, ou du titre à l'origine de la radio.
    var ref: String
    var title: String
    var subtitle: String? = nil
    var image: String? = nil

    var id: String { "\(kind.rawValue):\(ref)" }

    static let downloads = PlayContext(kind: .downloads, ref: "all", title: "Titres téléchargés")

    var label: String {
        switch kind {
        case .album: "Album"
        case .artist: "Artiste"
        case .playlist: "Playlist"
        case .genre: "Mix"
        case .radio: "Radio"
        case .search: "Recherche"
        case .downloads: "Téléchargements"
        }
    }
}

/// Bibliothèque du profil : playlists et « Ma liste » (partagées avec l'appli web), récemment
/// écoutés. Comme sur le web, le cœur d'un titre le met dans « Ma liste » : les « Titres likés »
/// sont les titres de « Ma liste », présentés comme une playlist (`likedId`, jamais envoyée au serveur).
@MainActor @Observable
final class MusicLibrary {
    static let shared = MusicLibrary()
    nonisolated static let likedId = "pl_liked"

    private(set) var playlists: [Playlist] = [] { didSet { syncDownloads() } }
    /// « Ma liste » : films, séries, albums, titres… du plus récent au plus ancien.
    private(set) var wishlist: [WishEntry] = []
    private(set) var recents: [PlayContext] = []
    private(set) var loaded = false
    private(set) var error: String?
    /// Message bref après une action (« Ajouté à … »), affiché en bas de l'écran.
    var toast: String?
    /// Titres à ranger dans une playlist (feuille « Ajouter à une playlist »).
    var pendingAdd: [MediaItem]?

    private var savedIds = Set<String>()
    private var profileId: String? { UserDefaults.standard.string(forKey: "profileId") }
    var available: Bool { profileId != nil }

    private init() { loadRecents() }

    // MARK: Chargement

    func refresh() async {
        loadRecents()
        guard let profileId else { playlists = []; setWishlist([]); loaded = true; return }
        do {
            let data: ProfileData = try await API.shared.get("/api/profiles/\(profileId)/data")
            // Playlists et liste arrivent ensemble : pas de synchronisation des téléchargements entre les deux
            applying = true
            defer { applying = false }
            playlists = data.playlists.filter { $0.id != Self.likedId }.sorted { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }
            setWishlist((data.wishlist ?? []).sorted { $0.savedAt > $1.savedAt })
            loaded = true
            error = nil
            applying = false
            syncDownloads()
            if let old = data.playlists.first(where: { $0.id == Self.likedId }) { migrate(old, profileId: profileId) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Playlists téléchargées tenues à jour (titres likés compris), une fois les données du profil arrivées.
    @ObservationIgnored private var applying = false

    private func syncDownloads() {
        guard loaded, !applying, let profileId else { return }
        DownloadManager.shared.sync(profileId: profileId, playlists: playlists + [liked])
    }

    func playlist(_ id: String) -> Playlist? {
        id == Self.likedId ? liked : playlists.first { $0.id == id }
    }

    // MARK: Ma liste et titres likés

    /// Titres de « Ma liste », présentés comme une playlist.
    var liked: Playlist {
        Playlist(id: Self.likedId, title: "Titres likés", tracks: wishlist.map(\.item).filter(\.isTrack))
    }

    func isSaved(_ id: String) -> Bool { savedIds.contains(id) }
    func isLiked(_ track: MediaItem) -> Bool { isSaved(track.id) }
    func toggleLike(_ track: MediaItem) { toggleSaved(track) }

    /// Ajoute à « Ma liste » ou en retire (film, série, album, titre…), comme le cœur de l'appli web.
    func toggleSaved(_ item: MediaItem) {
        guard available else { return }
        if isSaved(item.id) {
            unsave([item.id])
            toast = item.isTrack ? "Retiré des titres likés" : "Retiré de Ma liste"
        } else {
            let entry = WishEntry(item: Self.wishItem(item), savedAt: Date().timeIntervalSince1970 * 1000)
            setWishlist([entry] + wishlist)
            send(entry)
            toast = item.isTrack ? "Ajouté aux titres likés" : "Ajouté à Ma liste"
        }
    }

    private func unsave(_ ids: [String]) {
        guard let profileId else { return }
        setWishlist(wishlist.filter { !ids.contains($0.item.id) })
        Task {
            for id in ids {
                let status = await API.shared.fire("/api/profiles/\(profileId)/wishlist/\(id)", method: "DELETE")
                if (status ?? 500) >= 300 {
                    toast = "Modification non enregistrée"
                    await refresh()
                    return
                }
            }
        }
    }

    private func send(_ entry: WishEntry) {
        guard let profileId else { return }
        Task {
            do {
                let _: Empty = try await API.shared.put("/api/profiles/\(profileId)/wishlist/\(entry.item.id)", json: entry)
            } catch {
                toast = "Modification non enregistrée : \(error.localizedDescription)"
                await refresh()
            }
        }
    }

    private func setWishlist(_ entries: [WishEntry]) {
        wishlist = entries
        savedIds = Set(entries.map(\.item.id))
        syncDownloads()
        NotificationCenter.default.post(name: MusicPlayer.didChange, object: nil)
    }

    /// Les premiers builds de l'appli Apple rangeaient les titres likés dans une playlist `pl_liked` :
    /// ils passent dans « Ma liste » (visible aussi sur le web), puis cette playlist est supprimée.
    private func migrate(_ old: Playlist, profileId: String) {
        let now = Date().timeIntervalSince1970 * 1000
        let entries = old.tracks.enumerated()
            .filter { !isSaved($0.element.id) }
            .map { WishEntry(item: Self.clean($0.element), savedAt: now - Double($0.offset)) }
        setWishlist((wishlist + entries).sorted { $0.savedAt > $1.savedAt })
        Task {
            for entry in entries {
                do { let _: Empty = try await API.shared.put("/api/profiles/\(profileId)/wishlist/\(entry.item.id)", json: entry) }
                catch { return } // nouvel essai au prochain chargement, playlist gardée
            }
            _ = await API.shared.fire("/api/profiles/\(profileId)/playlists/\(Self.likedId)", method: "DELETE")
        }
    }

    /// Ce que « Ma liste » garde d'un élément : ses métadonnées, sans les adresses de flux.
    static func wishItem(_ item: MediaItem) -> MediaItem {
        if item.isTrack { return clean(item) }
        var c = item
        c.streamUrl = nil
        c.arc = nil
        return c
    }

    // MARK: Playlists

    @discardableResult
    func create(title: String, tracks: [MediaItem] = []) -> Playlist? {
        guard available else { return nil }
        let now = Date().timeIntervalSince1970 * 1000
        let suffix = String(UUID().uuidString.lowercased().prefix(6)).replacingOccurrences(of: "-", with: "")
        let pl = Playlist(id: "pl_\(Int(now))_\(suffix)", title: title.trimmingCharacters(in: .whitespaces).isEmpty ? "Ma playlist" : title,
                          description: "", createdAt: now, updatedAt: now, tracks: tracks.map(Self.clean))
        playlists.insert(pl, at: 0)
        save(pl)
        toast = "Playlist « \(pl.title) » créée"
        return pl
    }

    func add(_ tracks: [MediaItem], to id: String) {
        if id == Self.likedId {
            for t in tracks where !isSaved(t.id) { toggleSaved(t) }
            return
        }
        update(id) { $0.tracks.append(contentsOf: tracks.map(Self.clean)) }
        let title = playlist(id)?.title ?? ""
        toast = tracks.count == 1 ? "Ajouté à « \(title) »" : "\(tracks.count) titres ajoutés à « \(title) »"
    }

    func remove(at offsets: IndexSet, from id: String) {
        if id == Self.likedId {
            let tracks = liked.tracks
            unsave(offsets.filter { tracks.indices.contains($0) }.map { tracks[$0].id })
            return
        }
        update(id) { pl in
            for i in offsets.sorted(by: >) where pl.tracks.indices.contains(i) { pl.tracks.remove(at: i) }
        }
    }

    /// Ordre libre pour les playlists ; les titres likés restent du plus récent au plus ancien.
    func move(from source: IndexSet, to destination: Int, in id: String) {
        guard id != Self.likedId else { return }
        update(id) { pl in
            let moving = source.sorted().map { pl.tracks[$0] }
            for i in source.sorted(by: >) { pl.tracks.remove(at: i) }
            let target = destination - source.filter { $0 < destination }.count
            pl.tracks.insert(contentsOf: moving, at: min(max(0, target), pl.tracks.count))
        }
    }

    func rename(_ id: String, to title: String) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, id != Self.likedId else { return }
        update(id) { $0.title = t }
    }

    func delete(_ id: String) {
        guard let profileId, id != Self.likedId, let pl = playlist(id) else { return }
        playlists.removeAll { $0.id == id }
        toast = "Playlist « \(pl.title) » supprimée"
        Task {
            let status = await API.shared.fire("/api/profiles/\(profileId)/playlists/\(id)", method: "DELETE")
            if (status ?? 500) >= 300 { await refresh() }
        }
    }

    private func update(_ id: String, _ change: (inout Playlist) -> Void) {
        if let i = playlists.firstIndex(where: { $0.id == id }) {
            change(&playlists[i])
            playlists[i].updatedAt = Date().timeIntervalSince1970 * 1000
            save(playlists[i])
        }
    }

    /// Envoi de la playlist entière ; en cas d'échec, on recharge l'état du serveur.
    private func save(_ playlist: Playlist) {
        guard let profileId else { return }
        Task {
            do {
                let _: Empty = try await API.shared.put("/api/profiles/\(profileId)/playlists/\(playlist.id)", json: playlist)
            } catch {
                toast = "Modification non enregistrée : \(error.localizedDescription)"
                await refresh()
            }
        }
    }

    /// Ce qu'une playlist garde d'une piste (comme l'appli web) : pas de résumé ni de position.
    static func clean(_ t: MediaItem) -> MediaItem {
        var c = MediaItem(id: t.id, title: t.title)
        c.key = t.key ?? ""
        c.type = "track"
        c.parentTitle = t.parentTitle
        c.grandparentTitle = t.grandparentTitle
        c.thumb = t.thumb
        c.parentThumb = t.parentThumb
        c.grandparentThumb = t.grandparentThumb
        c.duration = t.duration
        c.durationMinutes = t.durationMinutes ?? (t.duration ?? 0) / 60000
        c.partKey = t.partKey
        c.partId = t.partId
        c.trackNumber = t.trackNumber
        c.genres = t.genres ?? []
        c.spotifyId = t.spotifyId
        return c
    }

    // MARK: Import de playlists Spotify (comme l'appli web : server/spotify-import.js)

    /// Aperçu d'une playlist Spotify : nom, pochette, nombre de titres, combien déjà dans Nomad.
    func previewSpotify(_ link: String) async throws -> SpotifyPreview {
        guard let profileId else { throw APIError.server(404, "Choisissez d'abord un profil") }
        return try await API.shared.get("/api/profiles/\(profileId)/spotify/preview", query: ["url": link])
    }

    /// Import, ou mise à jour de la playlist déjà importée depuis ce lien ; le profil est relu ensuite.
    @discardableResult
    func importSpotify(_ link: String) async throws -> SpotifyImportResult {
        guard let profileId else { throw APIError.server(404, "Choisissez d'abord un profil") }
        let result: SpotifyImportResult = try await API.shared.post("/api/profiles/\(profileId)/spotify/import", json: ["url": link])
        await refresh()
        let p = result.progress
        toast = "\(result.created ? "Playlist importée" : "Playlist mise à jour") : \(p.inLibrary) / \(p.total) titres"
            + (p.pending > 0 ? ", \(p.pending) en téléchargement" : "")
        return result
    }

    /// Avancement d'une playlist importée : le serveur range les titres arrivés ; le profil est relu
    /// s'il a changé la playlist. Renvoie l'erreur du téléchargement, s'il est arrêté.
    func spotifyProgress(_ playlistId: String) async -> String? {
        guard let profileId, let local = playlist(playlistId)?.spotify else { return nil }
        guard let status: SpotifyStatus = try? await API.shared.get("/api/profiles/\(profileId)/playlists/\(playlistId)/spotify") else { return nil }
        if let remote = status.playlist.spotify, remote.rev != local.rev { await refresh() }
        return status.job?.status == "failed" ? status.job?.error : nil
    }

    // MARK: Récemment écoutés (sur l'appareil, par profil)

    private var recentsKey: String { "recentContexts.\(profileId ?? "none")" }

    func noteRecent(_ context: PlayContext) {
        recents.removeAll { $0.id == context.id }
        recents.insert(context, at: 0)
        if recents.count > 30 { recents.removeLast(recents.count - 30) }
        if let data = try? JSONEncoder().encode(recents) { UserDefaults.standard.set(data, forKey: recentsKey) }
    }

    private func loadRecents() {
        recents = UserDefaults.standard.data(forKey: recentsKey)
            .flatMap { try? JSONDecoder().decode([PlayContext].self, from: $0) } ?? []
    }
}
