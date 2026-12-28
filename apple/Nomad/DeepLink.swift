import Foundation

/// Adresses de l'appli web (`client/src/router.ts`), ouvertes dans l'appli : `nomad://films/123`,
/// ou l'adresse web elle-même (`https://<serveur>/animes/456`) si iOS la confie à l'appli.
/// Les liens universels demanderaient qu'Apple lise un fichier sur le serveur, qui n'est joignable
/// que par Tailscale : d'où le schéma `nomad://`, avec les mêmes chemins que le web.
enum DeepLink: Equatable {
    case home
    case movies(id: String?)
    case shows(id: String?)
    case anime(id: String?)
    case album(String)
    case artist(String)
    case playlist(String)
    case music
    case search(String)
    case request(String, music: Bool)
    case wishlist
    case account
    case downloads

    init?(url: URL) {
        var parts: [String]
        if url.scheme == "nomad" {
            parts = ([url.host()].compactMap { $0 } + url.pathComponents).filter { $0 != "/" }
        } else if url.scheme == "https", url.host() == Config.serverURL.host() {
            parts = url.pathComponents.filter { $0 != "/" }
        } else {
            return nil
        }
        parts = parts.map { $0.removingPercentEncoding ?? $0 }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? ""
        let valid = { (s: String?) -> String? in
            guard let s, s.range(of: #"^[\w-]{1,64}$"#, options: .regularExpression) != nil else { return nil }
            return s
        }
        let sub = parts.count > 1 ? parts[1] : nil
        let arg = parts.count > 2 ? parts[2] : nil
        switch parts.first ?? "" {
        case "films": self = .movies(id: valid(sub))
        case "series": self = .shows(id: valid(sub))
        case "animes": self = .anime(id: valid(sub))
        case "musique":
            switch sub {
            case "album": if let id = valid(arg) { self = .album(id) } else { self = .music }
            case "artiste": if let id = valid(arg) { self = .artist(id) } else { self = .music }
            case "playlist": if let id = valid(arg) { self = .playlist(id) } else { self = .music }
            default: self = .music
            }
        case "recherche": self = .search(query)
        case "demander":
            let type = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "type" }?.value
            self = .request(query, music: type == "musique")
        case "ma-liste": self = .wishlist
        case "compte": self = .account
        case "telechargements": self = .downloads
        default: self = .home
        }
    }

    /// Adresse web d'une fiche, pour « Partager » (ouverte dans le navigateur, ou ici avec l'appli).
    static func webURL(for item: MediaItem) -> URL? {
        let path: String
        if item.isMovie { path = "films/\(item.id)" }
        else if item.isShow { path = item.isAnime ? "animes/\(item.id)" : "series/\(item.id)" }
        else if item.isAlbum { path = "musique/album/\(item.id)" }
        else if item.isArtist { path = "musique/artiste/\(item.id)" }
        else if item.isEpisode, let show = item.showId { path = item.isAnime ? "animes/\(show)" : "series/\(show)" }
        else { return nil }
        return Config.serverURL.appending(path: path)
    }
}
