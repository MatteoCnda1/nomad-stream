import Foundation

struct MediaItem: Decodable, Identifiable, Hashable {
    let id: String
    let type: String?
    let title: String?
    let parentTitle: String?
    let grandparentTitle: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let summary: String?
    let year: Int?
    let durationMinutes: Int?
    let progressPercent: Int?
    let rating: Double?
    let thumb: String?
    let art: String?
    let grandparentThumb: String?
    let genres: [String]?
    let showId: String?

    var displayTitle: String { title ?? "Sans titre" }
    var isShow: Bool { type == "show" }
    var isEpisode: Bool { type == "episode" }

    /// Pour un épisode, la vignette de la série se lit mieux en affiche.
    var posterPath: String? { isEpisode ? (grandparentThumb ?? thumb) : thumb }

    var subtitle: String? {
        if isEpisode, let s = seasonNumber, let e = episodeNumber {
            return "\(grandparentTitle ?? "") · S\(s) É\(e)"
        }
        return year.map(String.init)
    }
}

struct Hubs: Decodable {
    let onDeck: [MediaItem]?
    let recentMovies: [MediaItem]?
    let recentShows: [MediaItem]?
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
}

struct ShowDetail: Decodable {
    let show: MediaItem
    let seasons: [Season]
    let episodes: [MediaItem]
}

struct SearchResult: Decodable {
    let movies: [MediaItem]
    let shows: [MediaItem]
}

struct Profile: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let color: String?
}

struct ProfileList: Decodable { let profiles: [Profile] }

struct AuthCheck: Decodable {
    let enabled: Bool
    let authed: Bool
}
