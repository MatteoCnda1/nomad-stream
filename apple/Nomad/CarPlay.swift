#if os(iOS)
import CarPlay
import UIKit

/// CarPlay (musique seulement : Apple n'autorise pas la vidéo dans CarPlay).
/// Onglets : Accueil (reprendre, récemment écoutés, titres likés, mix, ajouts récents), Playlists,
/// Artistes (A-Z), Téléchargés (sans réseau). Lecteur : aléatoire, j'aime, répétition, « À suivre »,
/// album en cours.
/// Autorisation CarPlay audio accordée par Apple le 17/12/2026 (Nomad-iOS.entitlements + profil).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPNowPlayingTemplateObserver, CPTabBarTemplateDelegate {
    private var interface: CPInterfaceController?
    private let home = CarPlaySceneDelegate.tab("Accueil", image: "house.fill")
    private let playlists = CarPlaySceneDelegate.tab("Playlists", image: "music.note.list")
    private let artists = CarPlaySceneDelegate.tab("Artistes", image: "music.mic")
    private let downloads = CarPlaySceneDelegate.tab("Téléchargés", image: "arrow.down.circle.fill")
    /// Lignes de titres affichées, pour l'indicateur de lecture.
    private var trackRows: [(item: CPListItem, id: String)] = []
    private var playerObserver: NSObjectProtocol?
    private var lastHomeLoad = Date.distantPast
    private var lastTrackId: String?
    private var lastLiked: Bool?

    private var player: MusicPlayer { .shared }
    private var library: MusicLibrary { .shared }
    private var maxItems: Int { max(CPListTemplate.maximumItemCount, 12) }
    /// Pochettes d'une rangée d'images (CarPlay en affiche 8 au plus).
    private static let rowImageCount = 8

    // MARK: Connexion

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        let tabBar = CPTabBarTemplate(templates: [home, playlists, artists, downloads])
        tabBar.delegate = self
        interfaceController.setRootTemplate(tabBar, animated: false, completion: nil)

        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.isUpNextButtonEnabled = true
        nowPlaying.upNextTitle = "À suivre"
        nowPlaying.isAlbumArtistButtonEnabled = true
        nowPlaying.add(self)
        updateNowPlayingButtons()

        playerObserver = NotificationCenter.default.addObserver(forName: MusicPlayer.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playerChanged() }
        }
        Task {
            await library.refresh()
            await fillHome()
            fillPlaylists()
            fillDownloads()
            await fillArtists()
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        CPNowPlayingTemplate.shared.remove(self)
        if let playerObserver { NotificationCenter.default.removeObserver(playerObserver) }
        playerObserver = nil
        interface = nil
        trackRows = []
    }

    func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        // Données fraîches au retour sur un onglet (playlists modifiées sur le téléphone…)
        if selectedTemplate === home, Date().timeIntervalSince(lastHomeLoad) > 60 {
            Task { await library.refresh(); await fillHome(); fillPlaylists() }
        } else if selectedTemplate === playlists {
            Task { await library.refresh(); fillPlaylists() }
        } else if selectedTemplate === downloads {
            fillDownloads()
        }
    }

    // MARK: Accueil

    private func fillHome() async {
        lastHomeLoad = Date()
        async let hubsReq: Hubs? = try? API.shared.get("/api/hubs")
        async let genresReq: GenreList? = try? API.shared.get("/api/music/genres")
        let (hubs, genres) = await (hubsReq, genresReq)
        if hubs == nil && genres == nil && !library.loaded {
            return showRetry(home, message: "Serveur injoignable") { [weak self] in Task { await self?.fillHome() } }
        }
        var sections: [CPListSection] = []

        // Reprendre là où l'on s'était arrêté (file restaurée au lancement)
        if let current = player.current, !player.isPlaying {
            let resume = CPListItem(text: "Reprendre", detailText: [current.displayTitle, current.grandparentTitle].compactMap { $0 }.joined(separator: " · "),
                                    image: UIImage(systemName: "play.circle.fill"))
            resume.handler = { [weak self] _, done in
                self?.player.resume()
                self?.showNowPlaying()
                done()
            }
            loadImage(current.coverPath, into: resume)
            sections.append(CPListSection(items: [resume]))
        }

        let recents = Array(library.recents.prefix(Self.rowImageCount))
        if !recents.isEmpty {
            let row = CPListImageRowItem(text: "Récemment écoutés", images: recents.map { _ in Self.placeholder })
            row.listImageRowHandler = { [weak self] _, index, done in
                if recents.indices.contains(index) { self?.open(recents[index]) }
                done()
            }
            row.handler = { [weak self] _, done in self?.pushRecents(); done() }
            loadImages(recents.map(\.image), into: row)
            sections.append(CPListSection(items: [row]))
        }

        if library.available {
            let liked = CPListItem(text: "Titres likés", detailText: "\(library.liked.tracks.count) titres", image: Self.likedImage)
            liked.accessoryType = .disclosureIndicator
            liked.handler = { [weak self] _, done in
                guard let self else { return done() }
                self.pushPlaylist(self.library.liked)
                done()
            }
            sections.append(CPListSection(items: [liked]))
        }

        let mixes = (genres?.items ?? []).sorted { ($0.trackCount ?? 0) > ($1.trackCount ?? 0) }.prefix(8)
        if !mixes.isEmpty {
            let items = mixes.map { g in
                item("Mix \(g.name)", detail: "\(g.artistCount ?? 0) artistes · lecture directe", image: g.covers?.first) { [weak self] in
                    self?.playMix(g)
                }
            }
            sections.append(CPListSection(items: Array(items), header: "Vos mix", sectionIndexTitle: nil))
        }

        if let albums = hubs?.recentMusic, !albums.isEmpty {
            let shown = Array(albums.prefix(Self.rowImageCount))
            let row = CPListImageRowItem(text: "Ajoutés récemment", images: shown.map { _ in Self.placeholder })
            row.listImageRowHandler = { [weak self] _, index, done in
                if shown.indices.contains(index) { self?.pushAlbum(shown[index]) }
                done()
            }
            row.handler = { [weak self] _, done in self?.pushAlbumList(albums, title: "Ajoutés récemment"); done() }
            loadImages(shown.map(\.thumb), into: row)
            sections.append(CPListSection(items: [row]))
        }

        if sections.isEmpty { return show(home, message: "Lance un titre sur le téléphone pour commencer") }
        home.updateSections(sections)
    }

    private func pushRecents() {
        let items = library.recents.prefix(maxItems).map { ctx in
            item(ctx.title, detail: [ctx.label, ctx.subtitle].compactMap { $0 }.joined(separator: " · "), image: ctx.image) { [weak self] in
                self?.open(ctx)
            }
        }
        push(CPListTemplate(title: "Récemment écoutés", sections: [CPListSection(items: Array(items))]))
    }

    /// Ouvre un élément « Récemment écoutés ».
    private func open(_ ctx: PlayContext) {
        switch ctx.kind {
        case .album:
            pushAlbum(MediaItem(id: ctx.ref, title: ctx.title))
        case .artist:
            Task { await pushArtist(id: ctx.ref, name: ctx.title) }
        case .playlist:
            if let pl = library.playlist(ctx.ref) { pushPlaylist(pl) }
        case .genre:
            playMix(MusicGenre(id: ctx.ref, name: ctx.title, trackCount: nil, artistCount: nil, covers: ctx.image.map { [$0] }))
        case .radio:
            Task {
                guard let list: TrackList = try? await API.shared.get("/api/music/radio", query: ["seed": ctx.ref, "limit": "25"]) else { return }
                player.play(list.items, context: ctx, radio: true)
                showNowPlaying()
            }
        case .downloads:
            pushTracks(readyDownloads, title: "Téléchargés", context: .downloads, covers: true)
        case .search:
            break
        }
    }

    // MARK: Playlists

    private func fillPlaylists() {
        guard library.available else { return show(playlists, message: "Choisis un profil sur le téléphone") }
        if !library.loaded, let error = library.error {
            return showRetry(playlists, message: error) { [weak self] in Task { await self?.library.refresh(); self?.fillPlaylists() } }
        }
        let liked = CPListItem(text: "Titres likés", detailText: "\(library.liked.tracks.count) titres", image: Self.likedImage)
        liked.accessoryType = .disclosureIndicator
        liked.handler = { [weak self] _, done in
            guard let self else { return done() }
            self.pushPlaylist(self.library.liked)
            done()
        }
        let others = library.playlists.prefix(maxItems - 1).map { pl in
            item(pl.title, detail: "\(pl.tracks.count) titres", image: pl.coverArt ?? pl.mosaic.first, disclosure: true) { [weak self] in
                self?.pushPlaylist(pl)
            }
        }
        playlists.updateSections([CPListSection(items: [liked] + others)])
    }

    private func pushPlaylist(_ pl: Playlist) {
        // Données à jour : la playlist a pu changer depuis l'affichage de la liste
        let current = library.playlist(pl.id) ?? pl
        let ctx = PlayContext(kind: .playlist, ref: current.id, title: current.title, subtitle: "Playlist", image: current.mosaic.first)
        pushTracks(current.tracks, title: current.title, context: ctx, covers: true)
    }

    // MARK: Artistes

    private func fillArtists() async {
        guard let page: Page = try? await API.shared.get("/api/music/artists", query: ["offset": "0", "limit": "\(min(maxItems, 500))"]) else {
            return showRetry(artists, message: "Serveur injoignable") { [weak self] in Task { await self?.fillArtists() } }
        }
        // Une section par initiale, avec l'index A-Z sur le côté
        var groups: [(letter: String, artists: [MediaItem])] = []
        for artist in page.items {
            let letter = Self.initial(artist.displayTitle)
            if groups.last?.letter == letter { groups[groups.count - 1].artists.append(artist) } else { groups.append((letter, [artist])) }
        }
        let sections = groups.prefix(CPListTemplate.maximumSectionCount).map { group in
            CPListSection(items: group.artists.map { a in
                item(a.displayTitle, detail: nil, image: a.thumb, disclosure: true) { [weak self] in
                    Task { await self?.pushArtist(id: a.id, name: a.displayTitle) }
                }
            }, header: group.letter, sectionIndexTitle: group.letter)
        }
        artists.updateSections(Array(sections))
    }

    private static func initial(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        guard let c = folded.first, c.isLetter else { return "#" }
        return String(c).uppercased()
    }

    private func pushArtist(id: String, name: String) async {
        guard let detail: ArtistDetail = try? await API.shared.get("/api/music/artists/\(id)") else { return }
        let albums = detail.albums.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        let shuffleAll = CPListItem(text: "Lecture aléatoire", detailText: "Tous les titres de \(name)", image: UIImage(systemName: "shuffle"))
        shuffleAll.handler = { [weak self] _, done in
            Task {
                await self?.playArtist(id: id, name: name, image: detail.artist.thumb, albums: albums)
                done()
            }
        }
        let radio = CPListItem(text: "Radio de l'artiste", detailText: "\(name) et artistes proches", image: UIImage(systemName: "dot.radiowaves.left.and.right"))
        radio.handler = { [weak self] _, done in
            Task {
                if let first = albums.first, let a: AlbumDetail = try? await API.shared.get("/api/music/albums/\(first.id)"),
                   let seed = a.tracks.randomElement() {
                    self?.player.startRadio(from: seed)
                    self?.showNowPlaying()
                }
                done()
            }
        }
        let albumItems = albums.prefix(maxItems - 2).map { album in
            item(album.displayTitle, detail: album.year.map(String.init), image: album.thumb, disclosure: true) { [weak self] in
                self?.pushAlbum(album)
            }
        }
        push(CPListTemplate(title: name, sections: [
            CPListSection(items: [shuffleAll, radio]),
            CPListSection(items: Array(albumItems), header: "Discographie", sectionIndexTitle: nil),
        ]))
    }

    private func playArtist(id: String, name: String, image: String?, albums: [MediaItem]) async {
        var tracks: [MediaItem] = []
        for album in albums.prefix(10) {
            if let a: AlbumDetail = try? await API.shared.get("/api/music/albums/\(album.id)") { tracks += a.tracks }
        }
        player.shufflePlay(tracks, context: PlayContext(kind: .artist, ref: id, title: name, image: image))
        showNowPlaying()
    }

    // MARK: Albums et titres

    private func pushAlbum(_ album: MediaItem) {
        Task {
            guard let a: AlbumDetail = try? await API.shared.get("/api/music/albums/\(album.id)") else { return }
            let ctx = PlayContext(kind: .album, ref: a.album.id, title: a.album.displayTitle, subtitle: a.album.parentTitle, image: a.album.thumb)
            pushTracks(a.tracks, title: a.album.displayTitle, context: ctx, covers: false)
        }
    }

    private func pushAlbumList(_ albums: [MediaItem], title: String) {
        let items = albums.prefix(maxItems).map { album in
            item(album.displayTitle, detail: album.parentTitle, image: album.thumb, disclosure: true) { [weak self] in self?.pushAlbum(album) }
        }
        push(CPListTemplate(title: title, sections: [CPListSection(items: Array(items))]))
    }

    /// Liste de titres : « Lecture » et « Aléatoire » en tête, indicateur sur le titre en cours.
    private func pushTracks(_ tracks: [MediaItem], title: String, context: PlayContext, covers: Bool) {
        guard !tracks.isEmpty else {
            return push(CPListTemplate(title: title, sections: [CPListSection(items: [CPListItem(text: "Aucun titre", detailText: nil)])]))
        }
        let play = CPListItem(text: "Lecture", detailText: "\(tracks.count) titres", image: UIImage(systemName: "play.fill"))
        play.handler = { [weak self] _, done in
            self?.player.setShuffle(false)
            self?.player.play(tracks, context: context)
            self?.showNowPlaying()
            done()
        }
        let shuffle = CPListItem(text: "Aléatoire", detailText: nil, image: UIImage(systemName: "shuffle"))
        shuffle.handler = { [weak self] _, done in
            self?.player.shufflePlay(tracks, context: context)
            self?.showNowPlaying()
            done()
        }
        let rows = trackItems(Array(tracks.prefix(maxItems - 2)), covers: covers) { [weak self] i in
            self?.player.play(tracks, startAt: i, context: context)
            self?.showNowPlaying()
        }
        push(CPListTemplate(title: title, sections: [CPListSection(items: [play, shuffle]), CPListSection(items: rows)]))
    }

    /// Lignes de titres, suivies pour l'indicateur « en cours de lecture ».
    private func trackItems(_ tracks: [MediaItem], covers: Bool, play: @escaping (Int) -> Void) -> [CPListItem] {
        let rows = tracks.enumerated().map { i, t in
            let li = item(t.displayTitle, detail: covers ? t.grandparentTitle : formatDuration(Double(t.duration ?? 0) / 1000),
                          image: covers ? t.coverPath : nil) { play(i) }
            if !covers { li.setImage(Self.numberImage(t.trackNumber ?? i + 1)) }
            li.playingIndicatorLocation = .trailing
            li.isPlaying = player.current?.id == t.id
            return li
        }
        trackRows += zip(rows, tracks).map { ($0, $1.id) }
        if trackRows.count > 1500 { trackRows.removeFirst(trackRows.count - 1500) }
        return rows
    }

    private func playMix(_ genre: MusicGenre) {
        Task {
            let enc = genre.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? genre.id
            guard let mix: GenreMix = try? await API.shared.get("/api/music/genres/\(enc)/mix", query: ["limit": "100"]) else { return }
            player.play(mix.items, context: PlayContext(kind: .genre, ref: genre.id, title: genre.name, subtitle: "Mix", image: genre.covers?.first))
            showNowPlaying()
        }
    }

    // MARK: Téléchargés

    private var readyDownloads: [MediaItem] {
        DownloadManager.shared.tracks.filter { $0.state == .ready }.map(\.item)
    }

    private func fillDownloads() {
        let tracks = readyDownloads
        guard !tracks.isEmpty else { return show(downloads, message: "Aucun titre téléchargé") }
        let shuffle = CPListItem(text: "Aléatoire", detailText: "\(tracks.count) titres, sans réseau", image: UIImage(systemName: "shuffle"))
        shuffle.handler = { [weak self] _, done in
            self?.player.shufflePlay(tracks, context: .downloads)
            self?.showNowPlaying()
            done()
        }
        let rows = trackItems(Array(tracks.prefix(maxItems - 1)), covers: true) { [weak self] i in
            self?.player.play(tracks, startAt: i, context: .downloads)
            self?.showNowPlaying()
        }
        downloads.updateSections([CPListSection(items: [shuffle]), CPListSection(items: rows)])
    }

    // MARK: Lecteur

    private func showNowPlaying() {
        guard let interface, interface.topTemplate !== CPNowPlayingTemplate.shared else { return }
        interface.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
    }

    private func updateNowPlayingButtons() {
        var buttons: [CPNowPlayingButton] = [CPNowPlayingShuffleButton { [weak self] _ in self?.player.toggleShuffle() }]
        if library.available, let track = player.current {
            let heart = UIImage(systemName: library.isLiked(track) ? "heart.fill" : "heart") ?? UIImage()
            buttons.append(CPNowPlayingImageButton(image: heart) { [weak self] _ in
                guard let self, let t = self.player.current else { return }
                self.library.toggleLike(t)
                self.updateNowPlayingButtons()
            })
        }
        buttons.append(CPNowPlayingRepeatButton { [weak self] _ in self?.player.cycleRepeat() })
        CPNowPlayingTemplate.shared.updateNowPlayingButtons(buttons)
    }

    private func playerChanged() {
        let id = player.current?.id
        for row in trackRows { row.item.isPlaying = row.id == id }
        let liked = player.current.map(library.isLiked)
        if id != lastTrackId || liked != lastLiked {
            lastTrackId = id
            lastLiked = liked
            updateNowPlayingButtons()
        }
    }

    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        let queued = player.queuedTracks
        let upcoming = player.upcoming
        let base = player.index + 1
        let rows: ([MediaItem], Int) -> [CPListItem] = { [weak self] tracks, offset in
            guard let self else { return [] }
            return tracks.enumerated().map { i, t in
                self.item(t.displayTitle, detail: t.grandparentTitle, image: t.coverPath) { [weak self] in
                    self?.player.jump(to: base + offset + i)
                    self?.interface?.popTemplate(animated: true, completion: nil)
                }
            }
        }
        var sections: [CPListSection] = []
        if !queued.isEmpty {
            sections.append(CPListSection(items: rows(Array(queued.prefix(maxItems / 2)), 0), header: "Dans la file d'attente", sectionIndexTitle: nil))
        }
        if !upcoming.isEmpty {
            sections.append(CPListSection(items: rows(Array(upcoming.prefix(maxItems / 2)), queued.count),
                                          header: player.context.map { "À suivre depuis : \($0.title)" } ?? "À suivre", sectionIndexTitle: nil))
        }
        if sections.isEmpty { sections = [CPListSection(items: [CPListItem(text: "Rien à suivre", detailText: nil)])] }
        push(CPListTemplate(title: "À suivre", sections: sections))
    }

    func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        guard let track = player.current, let albumId = track.albumId else { return }
        pushAlbum(MediaItem(id: albumId, title: track.parentTitle))
    }

    // MARK: Éléments

    private static func tab(_ title: String, image: String) -> CPListTemplate {
        let t = CPListTemplate(title: title, sections: [CPListSection(items: [CPListItem(text: "Chargement…", detailText: nil)])])
        t.tabTitle = title
        t.tabImage = UIImage(systemName: image)
        return t
    }

    private func push(_ template: CPTemplate) {
        interface?.pushTemplate(template, animated: true, completion: nil)
    }

    private func item(_ text: String, detail: String?, image: String?, disclosure: Bool = false, action: @escaping () -> Void) -> CPListItem {
        let li = CPListItem(text: text, detailText: detail, image: image == nil ? nil : Self.placeholder)
        if disclosure { li.accessoryType = .disclosureIndicator }
        li.handler = { _, done in
            action()
            done()
        }
        loadImage(image, into: li)
        return li
    }

    private func loadImage(_ path: String?, into item: CPListItem) {
        guard let path else { return }
        Task {
            guard let image = await Artwork.shared.image(path) else { return }
            item.setImage(Self.resized(image, to: CPListItem.maximumImageSize))
        }
    }

    private func loadImages(_ paths: [String?], into row: CPListImageRowItem) {
        Task {
            var images: [UIImage] = []
            for path in paths {
                let img = await Artwork.shared.image(path)
                images.append(img.map { Self.resized($0, to: CPListImageRowItem.maximumImageSize) } ?? Self.placeholder)
            }
            row.update(images)
        }
    }

    private func show(_ template: CPListTemplate, message: String) {
        template.updateSections([CPListSection(items: [CPListItem(text: message, detailText: nil)])])
    }

    private func showRetry(_ template: CPListTemplate, message: String, retry: @escaping () -> Void) {
        let li = CPListItem(text: message, detailText: "Toucher pour réessayer", image: UIImage(systemName: "arrow.clockwise"))
        li.handler = { _, done in retry(); done() }
        template.updateSections([CPListSection(items: [li])])
    }

    // MARK: Images

    private static func resized(_ image: UIImage, to size: CGSize) -> UIImage {
        guard size.width > 0, size.height > 0 else { return image }
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    private static let placeholder: UIImage = {
        let size = CGSize(width: 88, height: 88)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(white: 0.2, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let note = UIImage(systemName: "music.note", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30))?
                .withTintColor(.lightGray, renderingMode: .alwaysOriginal)
            note?.draw(at: CGPoint(x: (size.width - (note?.size.width ?? 0)) / 2, y: (size.height - (note?.size.height ?? 0)) / 2))
        }
    }()

    /// Cœur blanc sur dégradé violet, comme dans l'appli.
    private static let likedImage: UIImage = {
        let size = CGSize(width: 88, height: 88)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(red: 0.27, green: 0.13, blue: 0.85, alpha: 1).cgColor, UIColor(red: 0.55, green: 0.80, blue: 0.85, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let heart = UIImage(systemName: "heart.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 34))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            heart?.draw(at: CGPoint(x: (size.width - (heart?.size.width ?? 0)) / 2, y: (size.height - (heart?.size.height ?? 0)) / 2))
        }
    }()

    /// Numéro de piste dessiné (liste d'un album, où toutes les pochettes seraient identiques).
    private static func numberImage(_ n: Int) -> UIImage {
        let size = CGSize(width: 60, height: 60)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let text = "\(n)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 26, weight: .semibold), .foregroundColor: UIColor.lightGray]
            let s = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2), withAttributes: attrs)
        }
    }
}
#endif
