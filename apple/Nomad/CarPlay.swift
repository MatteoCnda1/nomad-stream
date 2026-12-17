#if os(iOS)
import CarPlay
import UIKit

/// CarPlay (musique seulement : Apple n'autorise pas la vidéo dans CarPlay).
/// Onglets Playlists, Artistes (→ albums → titres), Genres ; « En cours » sur l'écran de lecture.
/// Ne s'affiche dans la voiture qu'une fois l'autorisation CarPlay audio accordée par Apple
/// (entitlement com.apple.developer.carplay-audio à ajouter alors).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interface: CPInterfaceController?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        let playlists = list(title: "Playlists", image: "music.note.list")
        let artists = list(title: "Artistes", image: "music.mic")
        let genres = list(title: "Genres", image: "guitars")
        let tabs = CPTabBarTemplate(templates: [playlists, artists, genres])
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)
        Task { @MainActor in
            await self.fillPlaylists(playlists)
            await self.fillArtists(artists)
            await self.fillGenres(genres)
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        interface = nil
    }

    // MARK: Listes

    private func list(title: String, image: String) -> CPListTemplate {
        let t = CPListTemplate(title: title, sections: [CPListSection(items: [CPListItem(text: "Chargement…", detailText: nil)])])
        t.tabTitle = title
        t.tabImage = UIImage(systemName: image)
        return t
    }

    private var maxItems: Int { CPListTemplate.maximumItemCount }

    @MainActor private func fillPlaylists(_ template: CPListTemplate) async {
        guard let pid = UserDefaults.standard.string(forKey: "profileId"),
              let data: ProfileData = try? await API.shared.get("/api/profiles/\(pid)/data") else {
            return show(template, message: "Aucune playlist")
        }
        let items = data.playlists.prefix(maxItems).map { pl in
            item(text: pl.title, detail: "\(pl.tracks.count) titres", image: pl.coverArt ?? pl.tracks.first?.coverPath) { [weak self] in
                self?.pushTracks(pl.tracks, title: pl.title)
            }
        }
        template.updateSections([CPListSection(items: Array(items))])
        if items.isEmpty { show(template, message: "Aucune playlist") }
    }

    @MainActor private func fillArtists(_ template: CPListTemplate) async {
        guard let page: Page = try? await API.shared.get("/api/music/artists", query: ["offset": "0", "limit": "\(min(maxItems, 500))"]) else {
            return show(template, message: "Serveur injoignable")
        }
        let items = page.items.map { artist in
            item(text: artist.displayTitle, detail: nil, image: artist.thumb) { [weak self] in
                Task { @MainActor in await self?.pushAlbums(of: artist) }
            }
        }
        template.updateSections([CPListSection(items: items)])
    }

    @MainActor private func fillGenres(_ template: CPListTemplate) async {
        guard let list: GenreList = try? await API.shared.get("/api/music/genres") else {
            return show(template, message: "Serveur injoignable")
        }
        let items = list.items.prefix(maxItems).map { g in
            item(text: g.name, detail: "\(g.trackCount ?? 0) titres", image: g.covers?.first) {
                Task { @MainActor in
                    let enc = g.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? g.id
                    guard let mix: GenreMix = try? await API.shared.get("/api/music/genres/\(enc)/mix", query: ["limit": "100"]) else { return }
                    MusicPlayer.shared.play(mix.items, title: g.name)
                    self.showNowPlaying()
                }
            }
        }
        template.updateSections([CPListSection(items: Array(items))])
    }

    @MainActor private func pushAlbums(of artist: MediaItem) async {
        guard let detail: ArtistDetail = try? await API.shared.get("/api/music/artists/\(artist.id)") else { return }
        let items = detail.albums.prefix(maxItems).map { album in
            item(text: album.displayTitle, detail: album.year.map(String.init), image: album.thumb) { [weak self] in
                Task { @MainActor in
                    guard let a: AlbumDetail = try? await API.shared.get("/api/music/albums/\(album.id)") else { return }
                    self?.pushTracks(a.tracks, title: album.displayTitle)
                }
            }
        }
        let t = CPListTemplate(title: artist.displayTitle, sections: [CPListSection(items: Array(items))])
        interface?.pushTemplate(t, animated: true, completion: nil)
    }

    @MainActor private func pushTracks(_ tracks: [MediaItem], title: String) {
        let shuffle = CPListItem(text: "Lecture aléatoire", detailText: "\(tracks.count) titres", image: UIImage(systemName: "shuffle"))
        shuffle.handler = { [weak self] _, done in
            MusicPlayer.shared.shuffle(tracks, title: title)
            self?.showNowPlaying()
            done()
        }
        let rows = tracks.prefix(maxItems - 1).enumerated().map { i, t in
            item(text: t.displayTitle, detail: t.grandparentTitle, image: nil) { [weak self] in
                MusicPlayer.shared.play(tracks, startAt: i, title: title)
                self?.showNowPlaying()
            }
        }
        let t = CPListTemplate(title: title, sections: [CPListSection(items: [shuffle]), CPListSection(items: Array(rows))])
        interface?.pushTemplate(t, animated: true, completion: nil)
    }

    @MainActor private func showNowPlaying() {
        guard let interface, interface.topTemplate !== CPNowPlayingTemplate.shared else { return }
        interface.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
    }

    // MARK: Éléments

    @MainActor private func item(text: String, detail: String?, image: String?, action: @escaping @MainActor () -> Void) -> CPListItem {
        let li = CPListItem(text: text, detailText: detail, image: UIImage(systemName: "music.note"))
        li.handler = { _, done in
            action()
            done()
        }
        if let image { loadImage(image, into: li) }
        return li
    }

    @MainActor private func loadImage(_ path: String, into item: CPListItem) {
        Task {
            var req = URLRequest(url: API.shared.url(path))
            req.setValue(HTTPCookie.requestHeaderFields(with: API.shared.cookies)["Cookie"], forHTTPHeaderField: "Cookie")
            guard let (data, _) = try? await URLSession.shared.data(for: req), let img = UIImage(data: data) else { return }
            item.setImage(img)
        }
    }

    @MainActor private func show(_ template: CPListTemplate, message: String) {
        template.updateSections([CPListSection(items: [CPListItem(text: message, detailText: nil)])])
    }
}
#endif
