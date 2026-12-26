import SwiftUI

/// Onglets de l'appli. Sur iPhone (4 onglets + Recherche, sinon iOS range le reste dans « Autre »),
/// films, séries et animés sont réunis dans « Vidéos », comme le dock mobile de l'appli web ;
/// sur iPad et Mac, chacun a son onglet, comme la barre latérale du web.
enum MainTab: Hashable { case home, videos, movies, shows, anime, music, wishlist, request, search }

struct MainView: View {
    @Environment(Session.self) private var session
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var tab: MainTab = .home
    @State private var videoKind: LibraryView.Kind = .movies
    @State private var homePath = NavigationPath()
    @State private var videosPath = NavigationPath()
    @State private var musicPath = NavigationPath()
    @State private var router = MusicRouter.shared
    @Environment(PlayerPresenter.self) private var presenter
    /// Annonce de la page « Demander », ouverte un peu après l'arrivée (comme sur le web).
    @State private var showNews = false
    /// Recherche et onglet de « Demander » ouverts par un lien (`nomad://demander?type=musique`).
    @State private var requestSeed = RequestSeed()

    private var compact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        tabs
            // Album, artiste… demandés depuis un menu ou le lecteur : ouverts dans l'onglet Musique
            .onChange(of: router.request) { _, route in
                guard let route else { return }
                tab = .music
                musicPath.append(route)
                router.request = nil
            }
            // iPad redimensionné : l'onglet choisi existe dans les deux dispositions
            .onChange(of: compact) { _, compact in
                if compact, tab == .request {
                    tab = .home
                    homePath.append(AppRoute.request())
                } else if compact, [.movies, .shows, .anime].contains(tab) {
                    videoKind = tab == .movies ? .movies : tab == .shows ? .shows : .anime
                    tab = .videos
                } else if !compact, tab == .videos {
                    tab = videoKind == .movies ? .movies : videoKind == .shows ? .shows : .anime
                }
            }
            .task(id: session.profile?.id) { await MusicLibrary.shared.refresh() }
            // nomad://films/123 et autres adresses de l'appli web
            .onOpenURL { url in if let link = DeepLink(url: url) { open(link) } }
            .task(id: session.showsRequestNews) {
                guard session.showsRequestNews else { showNews = false; return }
                #if DEBUG
                if Demo.screen != nil { return }
                #endif
                try? await Task.sleep(for: .seconds(1.2))
                // Pas pendant une vidéo
                if session.showsRequestNews, presenter.request == nil { showNews = true }
            }
            .sheet(isPresented: $showNews) {
                RequestNewsSheet { openRequests() }
            }
            #if DEBUG
            .task { await Demo.run(tab: $tab, videoKind: $videoKind, homePath: $homePath, videosPath: $videosPath, musicPath: $musicPath, showNews: $showNews, session: session) }
            #endif
    }

    /// iOS 18 et plus : onglet Recherche en rôle « search » (bouton à part depuis iOS 26).
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18, macOS 15, *) {
            TabView(selection: $tab) {
                Tab("Accueil", systemImage: "house", value: MainTab.home) { home }
                if compact {
                    Tab("Vidéos", systemImage: "play.rectangle.on.rectangle", value: MainTab.videos) { videos }
                } else {
                    Tab("Films", systemImage: "film", value: MainTab.movies) { library(.movies) }
                    Tab("Séries", systemImage: "tv", value: MainTab.shows) { library(.shows) }
                    Tab("Animés", systemImage: "sparkles", value: MainTab.anime) { library(.anime) }
                }
                Tab("Musique", systemImage: "music.note", value: MainTab.music) { music }
                Tab("Ma liste", systemImage: "heart", value: MainTab.wishlist) { wishlist }
                if !compact, session.requestsEnabled {
                    Tab("Demander", systemImage: "plus.circle", value: MainTab.request) { requests }
                }
                Tab("Recherche", systemImage: "magnifyingglass", value: MainTab.search, role: .search) { search }
            }
        } else {
            TabView(selection: $tab) {
                home.tabItem { Label("Accueil", systemImage: "house") }.tag(MainTab.home)
                if compact {
                    videos.tabItem { Label("Vidéos", systemImage: "play.rectangle.on.rectangle") }.tag(MainTab.videos)
                } else {
                    library(.movies).tabItem { Label("Films", systemImage: "film") }.tag(MainTab.movies)
                    library(.shows).tabItem { Label("Séries", systemImage: "tv") }.tag(MainTab.shows)
                    library(.anime).tabItem { Label("Animés", systemImage: "sparkles") }.tag(MainTab.anime)
                }
                music.tabItem { Label("Musique", systemImage: "music.note") }.tag(MainTab.music)
                wishlist.tabItem { Label("Ma liste", systemImage: "heart") }.tag(MainTab.wishlist)
                if !compact, session.requestsEnabled {
                    requests.tabItem { Label("Demander", systemImage: "plus.circle") }.tag(MainTab.request)
                }
                search.tabItem { Label("Recherche", systemImage: "magnifyingglass") }.tag(MainTab.search)
            }
        }
    }

    private var home: some View {
        NavigationStack(path: $homePath) { HomeView(path: $homePath).musicDestinations() }.withMiniPlayer()
    }

    /// Films, séries et animés dans un seul onglet, avec un sélecteur en haut (iPhone).
    private var videos: some View {
        NavigationStack(path: $videosPath) {
            LibraryView(kind: videoKind, kindPicker: $videoKind).id(videoKind).musicDestinations()
        }
        .withMiniPlayer()
    }

    private func library(_ kind: LibraryView.Kind) -> some View {
        NavigationStack { LibraryView(kind: kind).musicDestinations() }.withMiniPlayer()
    }

    private var music: some View {
        NavigationStack(path: $musicPath) { MusicHomeView().musicDestinations() }.withMiniPlayer()
    }

    private var wishlist: some View {
        NavigationStack { WishlistView().musicDestinations() }.withMiniPlayer()
    }

    private var search: some View {
        NavigationStack { SearchView().musicDestinations() }.withMiniPlayer()
    }

    private var requests: some View {
        NavigationStack {
            RequestView(initialQuery: requestSeed.query, initialKind: requestSeed.music ? .music : nil)
                .id(requestSeed)
                .musicDestinations()
        }
        .withMiniPlayer()
    }

    /// Lien ouvert de l'extérieur : l'onglet de la rubrique, puis la fiche demandée.
    private func open(_ link: DeepLink) {
        func push(_ route: any Hashable) {
            tab = .home
            homePath = NavigationPath()
            homePath.append(route)
        }
        func catalog(_ kind: LibraryView.Kind, _ regular: MainTab) {
            if compact { videoKind = kind; tab = .videos } else { tab = regular }
        }
        switch link {
        case .home: tab = .home
        case .movies(let id): if let id { push(AppRoute.movie(id)) } else { catalog(.movies, .movies) }
        case .shows(let id): if let id { push(AppRoute.show(id)) } else { catalog(.shows, .shows) }
        case .anime(let id): if let id { push(AppRoute.show(id)) } else { catalog(.anime, .anime) }
        case .album(let id): tab = .music; musicPath = NavigationPath(); musicPath.append(MusicRoute.album(id))
        case .artist(let id): tab = .music; musicPath = NavigationPath(); musicPath.append(MusicRoute.artist(id: id, name: ""))
        case .playlist(let id): tab = .music; musicPath = NavigationPath(); musicPath.append(MusicRoute.playlist(id))
        case .music: tab = .music
        case .search: tab = .search
        case .request(let query, let music):
            if !compact, session.requestsEnabled {
                requestSeed = RequestSeed(query: query, music: music)
                tab = .request
            } else {
                push(AppRoute.request(query: query, music: music))
            }
        case .wishlist: tab = .wishlist
        case .account: push(AppRoute.account)
        case .downloads: push(AppRoute.downloads)
        }
    }

    /// « Essayer » de l'annonce : onglet Demander (iPad, Mac), sinon la page ouverte depuis l'accueil.
    private func openRequests() {
        if compact {
            tab = .home
            homePath.append(AppRoute.request())
        } else {
            tab = .request
        }
    }
}

/// Destination commune : série, artiste et album ouvrent leur fiche, le reste la fiche du titre.
struct ItemLink<Label: View>: View {
    let item: MediaItem
    @ViewBuilder let label: () -> Label

    var body: some View {
        if item.isArtist {
            NavigationLink(value: MusicRoute.artist(id: item.id, name: item.displayTitle)) { label() }.buttonStyle(.plain)
        } else if item.isAlbum {
            NavigationLink(value: MusicRoute.album(item.id)) { label() }.buttonStyle(.plain)
        } else {
            NavigationLink {
                if item.isShow { ShowView(showId: item.id) } else { DetailView(itemId: item.id) }
            } label: { label() }
            .buttonStyle(.plain)
        }
    }
}

#if DEBUG
/// Écrans des captures d'écran de la CI (`-demoScreen album`, avec le faux serveur `apple/ci/mock_server.py`).
@MainActor
enum Demo {
    static var screen: String? { UserDefaults.standard.string(forKey: "demoScreen") }

    static func run(tab: Binding<MainTab>, videoKind: Binding<LibraryView.Kind>, homePath: Binding<NavigationPath>,
                    videosPath: Binding<NavigationPath>, musicPath: Binding<NavigationPath>,
                    showNews: Binding<Bool>, session: Session) async {
        guard let screen else { return }
        let library = MusicLibrary.shared
        let player = MusicPlayer.shared
        await library.refresh()
        let genres: GenreList? = try? await API.shared.get("/api/music/genres")
        let album: AlbumDetail? = try? await API.shared.get("/api/music/albums/2001")
        let other: AlbumDetail? = try? await API.shared.get("/api/music/albums/2031")
        // Historique d'écoute plausible
        if let g = genres?.items.first {
            library.noteRecent(PlayContext(kind: .genre, ref: g.id, title: g.name, subtitle: "Mix", image: g.covers?.first))
        }
        if let pl = library.playlists.first {
            library.noteRecent(PlayContext(kind: .playlist, ref: pl.id, title: pl.title, subtitle: "Playlist", image: pl.mosaic.first))
        }
        if let a = other?.album {
            library.noteRecent(PlayContext(kind: .artist, ref: a.artistId ?? "1004", title: a.parentTitle ?? "", image: a.parentThumb))
            library.noteRecent(PlayContext(kind: .album, ref: a.id, title: a.displayTitle, subtitle: a.parentTitle, image: a.thumb))
        }
        if let album {
            let ctx = PlayContext(kind: .album, ref: album.album.id, title: album.album.displayTitle, subtitle: album.album.parentTitle, image: album.album.thumb)
            player.play(album.tracks, startAt: 2, context: ctx)
            if let other { player.addToQueue(Array(other.tracks.prefix(2))) }
        }
        // Playlist téléchargée (bouton et page Téléchargements)
        if ["playlist", "downloads"].contains(screen), let pl = library.playlists.first, let pid = session.profile?.id {
            DownloadManager.shared.enableSync(pl, profileId: pid)
        }
        try? await Task.sleep(for: .seconds(1))
        if !["nowplaying", "queue"].contains(screen) { player.pause() }
        switch screen {
        case "home": tab.wrappedValue = .home
        case "search", "searchresults": tab.wrappedValue = .search
        case "anime":
            videoKind.wrappedValue = .anime
            tab.wrappedValue = .videos
        case "arcs":
            videoKind.wrappedValue = .anime
            tab.wrappedValue = .videos
            try? await Task.sleep(for: .milliseconds(300))
            videosPath.wrappedValue.append(AppRoute.show("6101"))
        case "wishlist": tab.wrappedValue = .wishlist
        case "series":
            tab.wrappedValue = .home
            homePath.wrappedValue.append(AppRoute.show("6001"))
        case "downloads":
            tab.wrappedValue = .home
            homePath.wrappedValue.append(AppRoute.downloads)
        case "movie":
            tab.wrappedValue = .home
            homePath.wrappedValue.append(AppRoute.movie("5001"))
        case "account":
            tab.wrappedValue = .home
            homePath.wrappedValue.append(AppRoute.account)
        case "request", "requestshow":
            tab.wrappedValue = .home
            homePath.wrappedValue.append(AppRoute.request())
        case "musicrequest", "musicrequestprogress", "musicrequestfailed":
            tab.wrappedValue = .home
            homePath.wrappedValue.append(AppRoute.request(music: true))
        case "news":
            tab.wrappedValue = .home
            showNews.wrappedValue = true
        case "profiles", "profileedit":
            session.switchProfile()
        case "nowplaying", "queue":
            tab.wrappedValue = .music
            player.showsFullPlayer = true
        default:
            tab.wrappedValue = .music
            let route: MusicRoute? = switch screen {
            case "library": .library
            case "album": .album("2031")
            case "artist": .artist(id: "1003", name: "Orage Bleu")
            case "playlist": .playlist(library.playlists.first?.id ?? MusicLibrary.likedId)
            case "genre": genres?.items.first.map { MusicRoute.genre($0) }
            default: nil
            }
            if let route { musicPath.wrappedValue.append(route) }
        }
    }
}
#endif

/// Page « Demander » ouverte par un lien : recherche et onglet de départ.
struct RequestSeed: Hashable {
    var query = ""
    var music = false
    var opened = Date()
}
