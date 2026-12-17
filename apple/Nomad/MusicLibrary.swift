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

/// Bibliothèque musicale du profil : playlists (partagées avec l'appli web), titres likés et
/// récemment écoutés. Les « Titres likés » sont une playlist comme les autres (`pl_liked`), pour
/// suivre le profil d'un appareil à l'autre sans rien changer au serveur.
@MainActor @Observable
final class MusicLibrary {
    static let shared = MusicLibrary()
    nonisolated static let likedId = "pl_liked"

    private(set) var playlists: [Playlist] = []
    private(set) var liked = Playlist(id: likedId, title: "Titres likés", tracks: [])
    private(set) var recents: [PlayContext] = []
    private(set) var loaded = false
    private(set) var error: String?
    /// Message bref après une action (« Ajouté à … »), affiché en bas de l'écran.
    var toast: String?
    /// Titres à ranger dans une playlist (feuille « Ajouter à une playlist »).
    var pendingAdd: [MediaItem]?

    private var likedIds = Set<String>()
    private var profileId: String? { UserDefaults.standard.string(forKey: "profileId") }
    var available: Bool { profileId != nil }

    private init() { loadRecents() }

    // MARK: Chargement

    func refresh() async {
        loadRecents()
        guard let profileId else { playlists = []; setLiked([]); loaded = true; return }
        do {
            let data: ProfileData = try await API.shared.get("/api/profiles/\(profileId)/data")
            playlists = data.playlists.filter { $0.id != Self.likedId }.sorted { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }
            if let l = data.playlists.first(where: { $0.id == Self.likedId }) { liked = l } else { liked.tracks = [] }
            likedIds = Set(liked.tracks.map(\.id))
            loaded = true
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func playlist(_ id: String) -> Playlist? {
        id == Self.likedId ? liked : playlists.first { $0.id == id }
    }

    // MARK: Titres likés

    func isLiked(_ track: MediaItem) -> Bool { likedIds.contains(track.id) }

    func toggleLike(_ track: MediaItem) {
        guard available else { return }
        if isLiked(track) {
            liked.tracks.removeAll { $0.id == track.id }
            toast = "Retiré des titres likés"
        } else {
            liked.tracks.insert(Self.clean(track), at: 0)
            toast = "Ajouté aux titres likés"
        }
        setLiked(liked.tracks)
        save(liked)
        NotificationCenter.default.post(name: MusicPlayer.didChange, object: nil)
    }

    private func setLiked(_ tracks: [MediaItem]) {
        liked.tracks = tracks
        likedIds = Set(tracks.map(\.id))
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
        update(id) { $0.tracks.append(contentsOf: tracks.map(Self.clean)) }
        let title = playlist(id)?.title ?? ""
        toast = tracks.count == 1 ? "Ajouté à « \(title) »" : "\(tracks.count) titres ajoutés à « \(title) »"
    }

    func remove(at offsets: IndexSet, from id: String) {
        update(id) { pl in
            for i in offsets.sorted(by: >) where pl.tracks.indices.contains(i) { pl.tracks.remove(at: i) }
        }
        if id == Self.likedId { likedIds = Set(liked.tracks.map(\.id)) }
    }

    func move(from source: IndexSet, to destination: Int, in id: String) {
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
        if id == Self.likedId {
            change(&liked)
            liked.updatedAt = Date().timeIntervalSince1970 * 1000
            save(liked)
        } else if let i = playlists.firstIndex(where: { $0.id == id }) {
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
        return c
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
