import Foundation

/// Élément du catalogue tel que le renvoie le serveur (`formatMediaItem`, `formatTrack`).
struct MediaItem: Codable, Identifiable, Hashable {
    let id: String
    var key: String? = nil
    var type: String? = nil
    var title: String? = nil
    var parentTitle: String? = nil
    var grandparentTitle: String? = nil
    var seasonNumber: Int? = nil
    var episodeNumber: Int? = nil
    var trackNumber: Int? = nil
    var summary: String? = nil
    var year: Int? = nil
    var duration: Int? = nil
    var durationMinutes: Int? = nil
    var viewOffset: Int? = nil
    var progressPercent: Int? = nil
    var rating: Double? = nil
    var thumb: String? = nil
    var art: String? = nil
    var parentThumb: String? = nil
    var grandparentThumb: String? = nil
    var genres: [String]? = nil
    var showId: String? = nil
    var partKey: String? = nil
    var partId: String? = nil
    var streamUrl: String? = nil
    /// Série animée (serveur ≥ PR #119 ; absent sur un serveur plus ancien).
    var anime: Bool? = nil
    /// Arc narratif d'un épisode (One Piece : rangé en ordre absolu, une seule saison).
    var arc: EpisodeArc? = nil
    /// Épisode vu en entier, et date du dernier visionnage (ms) : choix de l'épisode suivant.
    var watched: Bool? = nil
    var lastViewedAt: Double? = nil
    /// Titre d'une playlist importée de Spotify (absent : ajouté dans Nomad). Gardé tel quel
    /// quand la playlist est renvoyée au serveur.
    var spotifyId: String? = nil

    var displayTitle: String { title ?? "Sans titre" }
    var isShow: Bool { type == "show" }
    var isAnime: Bool { anime == true }
    var isEpisode: Bool { type == "episode" }
    var isMovie: Bool { type == "movie" }
    var isVideo: Bool { isMovie || isEpisode }
    var isTrack: Bool { type == "track" }
    var isAlbum: Bool { type == "album" }
    var isArtist: Bool { type == "artist" }

    /// Pour un épisode, la vignette de la série se lit mieux en affiche.
    var posterPath: String? { isEpisode ? (grandparentThumb ?? thumb) : thumb }

    /// Pochette d'une piste : celle de l'album.
    var coverPath: String? { isTrack ? (parentThumb ?? thumb) : thumb }

    var subtitle: String? {
        if isEpisode, let s = seasonNumber, let e = episodeNumber {
            return "\(grandparentTitle ?? "") · S\(s) É\(e)"
        }
        if isTrack { return grandparentTitle ?? parentTitle }
        if isAlbum { return parentTitle ?? year.map(String.init) }
        return year.map(String.init)
    }

    /// Album d'une piste, artiste d'une piste ou d'un album : le serveur ne renvoie pas leurs
    /// identifiants, mais les chemins d'images Plex les contiennent (/library/metadata/<id>/thumb/…).
    var albumId: String? { isTrack ? Self.metadataId(in: parentThumb) : nil }
    var artistId: String? { isTrack ? Self.metadataId(in: grandparentThumb) : isAlbum ? Self.metadataId(in: parentThumb) : nil }

    private static func metadataId(in imagePath: String?) -> String? {
        guard let imagePath, let decoded = imagePath.removingPercentEncoding,
              let range = decoded.range(of: #"/library/metadata/(\d+)/"#, options: .regularExpression) else { return nil }
        return decoded[range].split(separator: "/").dropFirst(2).first.map(String.init)
    }

    /// Flux audio direct d'une piste.
    var audioPath: String? {
        if let streamUrl { return streamUrl }
        guard let partKey, let enc = partKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return "/api/stream/audio?key=\(enc)"
    }

    // Les réponses peuvent contenir des champs d'un type inattendu (nombre au lieu de texte) :
    // chaque champ est lu sans faire échouer tout l'élément.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexString(.id) ?? ""
        key = try c.flexString(.key)
        type = try c.flexString(.type)
        title = try c.flexString(.title)
        parentTitle = try c.flexString(.parentTitle)
        grandparentTitle = try c.flexString(.grandparentTitle)
        seasonNumber = c.flexInt(.seasonNumber)
        episodeNumber = c.flexInt(.episodeNumber)
        trackNumber = c.flexInt(.trackNumber)
        summary = try c.flexString(.summary)
        year = c.flexInt(.year)
        duration = c.flexInt(.duration)
        durationMinutes = c.flexInt(.durationMinutes)
        viewOffset = c.flexInt(.viewOffset)
        progressPercent = c.flexInt(.progressPercent)
        rating = try? c.decodeIfPresent(Double.self, forKey: .rating)
        thumb = try c.flexString(.thumb)
        art = try c.flexString(.art)
        parentThumb = try c.flexString(.parentThumb)
        grandparentThumb = try c.flexString(.grandparentThumb)
        genres = try? c.decodeIfPresent([String].self, forKey: .genres)
        showId = try c.flexString(.showId)
        partKey = try c.flexString(.partKey)
        partId = try c.flexString(.partId)
        streamUrl = try c.flexString(.streamUrl)
        anime = try? c.decodeIfPresent(Bool.self, forKey: .anime)
        arc = try? c.decodeIfPresent(EpisodeArc.self, forKey: .arc)
        watched = try? c.decodeIfPresent(Bool.self, forKey: .watched)
        lastViewedAt = try? c.decodeIfPresent(Double.self, forKey: .lastViewedAt)
        spotifyId = try? c.decodeIfPresent(String.self, forKey: .spotifyId)
    }

    init(id: String, title: String?) {
        self.id = id
        self.title = title
    }
}

extension KeyedDecodingContainer {
    func flexString(_ key: Key) throws -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return String(i) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return String(d) }
        return nil
    }

    func flexInt(_ key: Key) -> Int? {
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Int(d) }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Int(s) }
        return nil
    }
}

struct StreamTrack: Decodable, Identifiable, Hashable {
    let id: Int
    let index: Int
    let language: String?
    let languageCode: String?
    let title: String?
    let codec: String?
    let channels: Int?
    let selected: Bool?
    let forced: Bool?

    var label: String { title ?? language ?? "Piste \(index)" }
}

/// Fiche complète d'un film ou d'un épisode (`/api/metadata/:id`).
struct MediaDetail: Decodable {
    let item: MediaItem
    let container: String?
    let videoCodec: String?
    let audioCodec: String?
    let bitrate: Int?
    let missing: Bool?
    let mediaIndex: Int?
    let creditsStart: Double?
    let audioStreams: [StreamTrack]
    let subtitleStreams: [StreamTrack]
    let directStreamUrl: String?
    // Textes de la fiche, comme sur le web (absents des listes)
    let tagline: String?
    let contentRating: String?
    let studio: String?
    let videoResolution: String?
    let directors: [String]
    let roles: [String]

    private enum Keys: String, CodingKey {
        case container, videoCodec, audioCodec, bitrate, missing, mediaIndex, creditsStart
        case audioStreams, subtitleStreams, directStreamUrl
        case tagline, contentRating, studio, videoResolution, directors, roles
    }

    init(from decoder: Decoder) throws {
        item = try MediaItem(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        container = try c.flexString(.container)
        videoCodec = try c.flexString(.videoCodec)
        audioCodec = try c.flexString(.audioCodec)
        bitrate = c.flexInt(.bitrate)
        missing = try? c.decodeIfPresent(Bool.self, forKey: .missing)
        mediaIndex = c.flexInt(.mediaIndex)
        creditsStart = try? c.decodeIfPresent(Double.self, forKey: .creditsStart)
        audioStreams = (try? c.decodeIfPresent([StreamTrack].self, forKey: .audioStreams)) ?? []
        subtitleStreams = (try? c.decodeIfPresent([StreamTrack].self, forKey: .subtitleStreams)) ?? []
        directStreamUrl = try c.flexString(.directStreamUrl)
        tagline = try? c.flexString(.tagline)
        contentRating = try? c.flexString(.contentRating)
        studio = try? c.flexString(.studio)
        videoResolution = try? c.flexString(.videoResolution)
        directors = (try? c.decodeIfPresent([String].self, forKey: .directors)) ?? []
        roles = (try? c.decodeIfPresent([String].self, forKey: .roles)) ?? []
    }

    /// Badge de définition : 4K, 1080p, 720p, SD.
    var resolutionLabel: String? {
        guard let r = videoResolution?.lowercased(), !r.isEmpty else { return nil }
        if r == "4k" { return "4K" }
        if r == "sd" { return "SD" }
        return Int(r).map { "\($0)p" } ?? r.uppercased()
    }

    var defaultAudio: StreamTrack? { audioStreams.first { $0.selected == true } ?? audioStreams.first }
    var defaultSubtitle: StreamTrack? { subtitleStreams.first { $0.selected == true } }
}

struct Hubs: Decodable {
    let onDeck: [MediaItem]?
    let recentMovies: [MediaItem]?
    /// Séries et animés mêlés (tous les serveurs).
    let recentShows: [MediaItem]?
    /// Séries seules et animés seuls (serveur ≥ PR #119).
    let recentSeries: [MediaItem]?
    let recentAnime: [MediaItem]?
    let recentMusic: [MediaItem]?
}

struct Page: Decodable {
    let items: [MediaItem]
    let offset: Int
    let limit: Int
    let totalSize: Int
}

struct Season: Decodable, Identifiable, Hashable {
    let id: String
    let title: String?
    let seasonNumber: Int?
    let episodeCount: Int?
    let thumb: String?

    private enum CodingKeys: String, CodingKey { case id, title, seasonNumber, episodeCount, thumb }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.flexString(.id) ?? ""
        title = try c.flexString(.title)
        seasonNumber = c.flexInt(.seasonNumber)
        episodeCount = c.flexInt(.episodeCount)
        thumb = try c.flexString(.thumb)
    }
}

struct ShowDetail: Decodable {
    let show: MediaItem
    let seasons: [Season]
    let episodes: [MediaItem]
    /// Arcs présents (seulement pour une série rangée par arcs, comme One Piece).
    let arcs: [ShowArc]?
    /// Textes de la fiche de la série (absents des listes).
    let extras: ShowExtras?

    private enum Keys: String, CodingKey { case show, seasons, episodes, arcs }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        show = try c.decode(MediaItem.self, forKey: .show)
        seasons = (try? c.decodeIfPresent([Season].self, forKey: .seasons)) ?? []
        episodes = (try? c.decodeIfPresent([MediaItem].self, forKey: .episodes)) ?? []
        arcs = try? c.decodeIfPresent([ShowArc].self, forKey: .arcs)
        extras = try? c.decodeIfPresent(ShowExtras.self, forKey: .show)
    }
}

struct ShowExtras: Decodable {
    let contentRating: String?
    let studio: String?
    let roles: [String]?

    private enum Keys: String, CodingKey { case contentRating, studio, roles }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        contentRating = try? c.decodeIfPresent(String.self, forKey: .contentRating)
        studio = try? c.decodeIfPresent(String.self, forKey: .studio)
        roles = try? c.decodeIfPresent([String].self, forKey: .roles)
    }
}

struct EpisodeArc: Codable, Hashable {
    let number: Int
    let title: String
}

/// Arc d'une série : épisodes absolus `from` à `to` (`to` absent pour l'arc en cours).
struct ShowArc: Decodable, Hashable, Identifiable {
    let number: Int
    let title: String
    let from: Int
    let to: Int?
    let episodeCount: Int

    var id: Int { number }
}

struct ArtistDetail: Decodable {
    let artist: MediaItem
    let albums: [MediaItem]
}

struct AlbumDetail: Decodable {
    let album: MediaItem
    let tracks: [MediaItem]
}

struct SearchResult: Decodable {
    let movies: [MediaItem]
    let shows: [MediaItem]
    let artists: [MediaItem]
    let albums: [MediaItem]
    let tracks: [MediaItem]
    /// Meilleur résultat, tous types confondus (absent sur un serveur ancien).
    let top: MediaItem?

    private enum CodingKeys: String, CodingKey { case movies, shows, artists, albums, tracks, top }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        movies = (try? c.decodeIfPresent([MediaItem].self, forKey: .movies)) ?? []
        shows = (try? c.decodeIfPresent([MediaItem].self, forKey: .shows)) ?? []
        artists = (try? c.decodeIfPresent([MediaItem].self, forKey: .artists)) ?? []
        albums = (try? c.decodeIfPresent([MediaItem].self, forKey: .albums)) ?? []
        tracks = (try? c.decodeIfPresent([MediaItem].self, forKey: .tracks)) ?? []
        top = try? c.decodeIfPresent(MediaItem.self, forKey: .top)
    }

    var isEmpty: Bool { movies.isEmpty && shows.isEmpty && artists.isEmpty && albums.isEmpty && tracks.isEmpty }
}

/// Playlist d'un profil, partagée avec l'appli web (`PUT /api/profiles/:pid/playlists/:plid`).
struct Playlist: Codable, Identifiable, Hashable {
    let id: String
    var title: String
    var description: String? = nil
    var createdAt: Double? = nil
    var updatedAt: Double? = nil
    var tracks: [MediaItem]
    var coverArt: String? = nil
    /// Playlist importée de Spotify (gérée par le serveur, renvoyée telle quelle).
    var spotify: SpotifyLink? = nil

    var isLiked: Bool { id == MusicLibrary.likedId }
    var totalDuration: Int { tracks.compactMap(\.duration).reduce(0, +) }

    /// Jusqu'à quatre pochettes d'albums différents, pour la mosaïque.
    var mosaic: [String] {
        var seen = Set<String>(), out: [String] = []
        for t in tracks {
            guard let c = t.coverPath, seen.insert(c).inserted else { continue }
            out.append(c)
            if out.count == 4 { break }
        }
        return out
    }
}

// MARK: Import de playlists Spotify (server/spotify-import.js)

/// Lien d'une playlist importée de Spotify : ses titres dans l'ordre Spotify, chacun avec son état
/// (ok, pending : en téléchargement, notfound, failed, missing : téléchargement non configuré).
struct SpotifyLink: Codable, Hashable {
    struct Track: Codable, Hashable {
        var sid: String
        var title: String
        var artists: [String]
        var durationMs: Int?
        var status: String
        var rev: Int?
        var source: String?  // « FLAC · Soulseek », « MP3 · YouTube »… pour un titre téléchargé
    }

    var id: String
    var name: String
    var owner: String?
    var cover: String?
    var total: Int?
    var truncated: Bool?
    var syncedAt: Double
    var rev: Int
    var tracks: [Track]

    var inLibrary: Int { tracks.filter { $0.status == "ok" }.count }
    var pending: Int { tracks.filter { $0.status == "pending" }.count }
    var lost: [Track] { tracks.filter { $0.status == "notfound" || $0.status == "failed" } }
    var missing: Int { tracks.filter { $0.status == "missing" }.count }
    /// Titres téléchargés, avec leur source et qualité
    var fetched: [Track] { tracks.filter { $0.status == "ok" && $0.source != nil } }
    /// « 8 en FLAC · Soulseek, 2 en MP3 · YouTube » ; un seul titre : « FLAC · Soulseek »
    var sourcesLabel: String? {
        var counts: [String: Int] = [:]
        for t in fetched { counts[t.source!, default: 0] += 1 }
        let sorted = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        if sorted.isEmpty { return nil }
        if sorted.count == 1, sorted[0].value == 1 { return sorted[0].key }
        return sorted.map { "\($0.value) en \($0.key)" }.joined(separator: ", ")
    }

    private enum CodingKeys: String, CodingKey { case id, name, owner, cover, total, truncated, syncedAt, rev, tracks }

    // Un champ inattendu ne fait pas perdre la playlist (ni le profil)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        owner = try? c.decodeIfPresent(String.self, forKey: .owner)
        cover = try? c.decodeIfPresent(String.self, forKey: .cover)
        total = try? c.decodeIfPresent(Int.self, forKey: .total)
        truncated = try? c.decodeIfPresent(Bool.self, forKey: .truncated)
        syncedAt = (try? c.decodeIfPresent(Double.self, forKey: .syncedAt)) ?? 0
        rev = (try? c.decodeIfPresent(Int.self, forKey: .rev)) ?? 0
        tracks = (try? c.decodeIfPresent([Track].self, forKey: .tracks)) ?? []
    }
}

struct SpotifyProgress: Decodable, Hashable {
    let total: Int
    let inLibrary: Int
    let pending: Int
    let notFound: Int
    let missing: Int
    let sources: [String: Int]?
}

/// Aperçu avant import (`GET /api/profiles/:pid/spotify/preview`).
struct SpotifyPreview: Decodable, Hashable {
    struct Existing: Decodable, Hashable { let id: String; let title: String }
    let id: String
    let url: String
    let name: String
    let owner: String?
    let cover: String?
    let readable: Int
    let total: Int?
    let truncated: Bool
    let inLibrary: Int
    let missing: Int
    let canDownload: Bool
    let existing: Existing?
}

struct SpotifyImportResult: Decodable {
    let playlist: Playlist
    let created: Bool
    let progress: SpotifyProgress
}

struct SpotifyStatus: Decodable {
    struct Job: Decodable { let status: String; let error: String? }
    let playlist: Playlist
    let progress: SpotifyProgress
    let job: Job?
}

struct ProfileData: Decodable {
    let playlists: [Playlist]
    let wishlist: [WishEntry]?
}

/// Élément de « Ma liste » (`savedAt` en millisecondes, comme sur le web).
struct WishEntry: Codable, Hashable {
    var item: MediaItem
    var savedAt: Double

    init(item: MediaItem, savedAt: Double) {
        self.item = item
        self.savedAt = savedAt
    }

    // Une entrée illisible ne fait pas échouer tout le profil
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        item = try c.decode(MediaItem.self, forKey: .item)
        savedAt = (try? c.decode(Double.self, forKey: .savedAt)) ?? 0
    }
}

struct MusicGenre: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let trackCount: Int?
    let artistCount: Int?
    let covers: [String]?
}

struct GenreList: Decodable { let items: [MusicGenre] }

struct GenreMix: Decodable {
    let items: [MediaItem]
}

struct TrackList: Decodable { let items: [MediaItem] }

struct NextEpisode: Decodable { let next: MediaItem? }

struct TxVariant: Decodable, Hashable {
    let index: Int
    let id: String
    let width: Int?
    let height: Int?
    let kbps: Int?
}

struct TxSession: Decodable {
    let job: String
    let master: String
    let variants: [TxVariant]
}

struct TxAvailability: Decodable {
    let available: Bool?
    let offline: Bool?
}

struct OfflineStatus: Decodable {
    let key: String
    let state: String // queued, encoding, ready, error
    let progress: Double?
    let size: Int?
    let error: String?
}

struct Profile: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let color: String?
    /// Progression du compte Plex demandée pour ce profil…
    var plex: Bool?
    /// …et effectivement suivie (un seul profil à la fois).
    var plexLinked: Bool?
    /// Annonces de nouveautés déjà vues, sur n'importe quel appareil.
    var seenNews: [String]?

    /// Couleurs proposées, les mêmes que sur le web.
    static let colors = ["#e5131d", "#f97316", "#eab308", "#22c55e", "#14b8a6", "#3b82f6", "#8b5cf6", "#ec4899"]
}

/// Champs envoyés pour créer ou modifier un profil (seuls ceux renseignés partent).
struct ProfileFields: Encodable {
    var name: String?
    var color: String?
    var plex: Bool?
    var seenNews: [String]?
}

struct ServerStatus: Decodable {
    let status: String?
    let serverName: String?
    let version: String?
}

// MARK: Demandes (Seerr et service de musique, côté serveur)

enum RequestStatus: String, Decodable {
    case none, pending, processing, partial, available, blocked, failed

    init(from decoder: Decoder) throws {
        self = RequestStatus(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .blocked
    }

    var label: String {
        switch self {
        case .none: "À demander"
        case .pending: "En attente"
        case .processing: "En cours"
        case .partial: "En partie"
        case .available: "Disponible"
        case .blocked: "Bloqué"
        case .failed: "Échec"
        }
    }
}

struct RequestResult: Decodable, Identifiable, Hashable {
    let type: String
    let tmdbId: Int
    let title: String
    let year: Int?
    let overview: String?
    let poster: String?
    var status: RequestStatus
    let plexId: String?

    var id: String { "\(type)-\(tmdbId)" }
    var isShow: Bool { type == "show" }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.status == b.status }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct RequestSearch: Decodable { let results: [RequestResult] }

struct RequestSeason: Decodable, Identifiable {
    let number: Int
    let name: String
    let episodes: Int?
    let year: Int?
    var status: RequestStatus
    var id: Int { number }
}

struct RequestShow: Decodable {
    var seasons: [RequestSeason]
    let plexId: String?
}

struct RequestBody: Encodable {
    let type: String
    let tmdbId: Int
    let seasons: [Int]?
}

struct RequestSent: Decodable {
    let status: RequestStatus
    let seasons: [Int]?
}

/// `/api/request/status` : films et séries (`enabled`), musique (`music`, absent sur un ancien serveur).
struct RequestsEnabled: Decodable {
    let enabled: Bool
    let music: Bool?
}

/// Résultat de `/api/request/music/search` (format de `server/music-requests.js`).
struct MusicRequestResult: Decodable, Identifiable, Hashable {
    enum Kind: String, Decodable {
        case artist, album, single, ep, song

        var label: String {
            switch self {
            case .artist: "Artiste"
            case .album: "Album"
            case .single: "Single"
            case .ep: "EP"
            case .song: "Titre"
            }
        }
    }

    struct Progress: Decodable, Hashable {
        let done: Int
        let total: Int
    }

    let kind: Kind
    /// Identifiant YouTube Music (artiste UC…, album MPREb_…, titre sur 11 caractères).
    let id: String
    let title: String
    let artist: String?
    let year: Int?
    /// Titre seul : son album.
    let album: String?
    let cover: String?
    var status: RequestStatus
    /// Album Nomad qui le contient déjà, artiste déjà dans Nomad.
    let plexAlbumId: String?
    let plexArtistId: String?
    /// En cours, ou terminée en partie (« 17 / 20 titres »).
    var progress: Progress?
    var error: String?
    /// « Déjà tous dans la bibliothèque »
    var note: String?

    var isArtist: Bool { kind == .artist }
    var inNomad: Bool { plexAlbumId != nil || plexArtistId != nil }
    var isActive: Bool { status == .pending || status == .processing }

    /// « 17 / 20 titres » : en cours, ou terminée en partie.
    var progressText: String? {
        guard status == .processing || status == .partial, let p = progress, p.total > 0 else { return nil }
        return "\(p.done) / \(p.total) titres"
    }

    /// « Artiste · dans la bibliothèque », « Single · 1996 », « Titre · album »
    var details: String {
        if isArtist { return [Kind.artist.label, plexArtistId != nil ? "dans la bibliothèque" : nil].compactMap { $0 }.joined(separator: " · ") }
        return [kind.label, kind == .song ? album : year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Ligne sous la vignette : les détails, précédés de l'artiste.
    var subtitle: String {
        if isArtist { return details }
        return [kind.label, artist, kind == .song ? album : year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct MusicRequestSearch: Decodable { let results: [MusicRequestResult] }

struct MusicRequestBody: Encodable {
    let kind: String
    let id: String
}

/// Réponse à `POST /api/request/music` : l'état de la demande qui vient de partir.
struct MusicRequestSent: Decodable {
    let status: RequestStatus
    let progress: MusicRequestResult.Progress?
}

struct ProfileList: Decodable { let profiles: [Profile] }

struct AuthCheck: Decodable {
    let enabled: Bool
    let authed: Bool
}
