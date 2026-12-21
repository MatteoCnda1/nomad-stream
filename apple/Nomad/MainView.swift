import SwiftUI

/// Onglets de l'appli (comme la barre latérale de l'appli web : séries et animés à part).
enum MainTab: Hashable { case home, movies, shows, anime, music, search }

struct MainView: View {
    @Environment(Session.self) private var session
    @State private var tab: MainTab = .home
    @State private var musicPath = NavigationPath()
    @State private var animePath = NavigationPath()
    @State private var router = MusicRouter.shared

    var body: some View {
        tabs
            // Album, artiste… demandés depuis un menu ou le lecteur : ouverts dans l'onglet Musique
            .onChange(of: router.request) { _, route in
                guard let route else { return }
                tab = .music
                musicPath.append(route)
                router.request = nil
            }
            .task(id: session.profile?.id) { await MusicLibrary.shared.refresh() }
            #if DEBUG
            .task { await Demo.run(tab: $tab, musicPath: $musicPath, animePath: $animePath) }
            #endif
    }

    /// iOS 18 et plus : onglet Recherche à part (rôle « search », bouton séparé de la barre depuis
    /// iOS 26), ce qui laisse la place aux cinq autres sur iPhone. Avant : six onglets classiques.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18, macOS 15, *) {
            TabView(selection: $tab) {
                Tab("Accueil", systemImage: "house", value: MainTab.home) { home }
                Tab("Films", systemImage: "film", value: MainTab.movies) { library(.movies) }
                Tab("Séries", systemImage: "tv", value: MainTab.shows) { library(.shows) }
                Tab("Animés", systemImage: "sparkles", value: MainTab.anime) { anime }
                Tab("Musique", systemImage: "music.note", value: MainTab.music) { music }
                Tab("Recherche", systemImage: "magnifyingglass", value: MainTab.search, role: .search) { search }
            }
        } else {
            TabView(selection: $tab) {
                home.tabItem { Label("Accueil", systemImage: "house") }.tag(MainTab.home)
                library(.movies).tabItem { Label("Films", systemImage: "film") }.tag(MainTab.movies)
                library(.shows).tabItem { Label("Séries", systemImage: "tv") }.tag(MainTab.shows)
                anime.tabItem { Label("Animés", systemImage: "sparkles") }.tag(MainTab.anime)
                music.tabItem { Label("Musique", systemImage: "music.note") }.tag(MainTab.music)
                search.tabItem { Label("Recherche", systemImage: "magnifyingglass") }.tag(MainTab.search)
            }
        }
    }

    private var home: some View {
        NavigationStack { HomeView().musicDestinations() }.withMiniPlayer()
    }

    private func library(_ kind: LibraryView.Kind) -> some View {
        NavigationStack { LibraryView(kind: kind).musicDestinations() }.withMiniPlayer()
    }

    private var anime: some View {
        NavigationStack(path: $animePath) { LibraryView(kind: .anime).musicDestinations() }.withMiniPlayer()
    }

    private var music: some View {
        NavigationStack(path: $musicPath) { MusicHomeView().musicDestinations() }.withMiniPlayer()
    }

    private var search: some View {
        NavigationStack { SearchView().musicDestinations() }.withMiniPlayer()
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

struct ProfileMenu: View {
    @Environment(Session.self) private var session

    var body: some View {
        Menu {
            Button("Changer de profil", systemImage: "person.2") { session.switchProfile() }
            Button("Se déconnecter", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                Task { await session.logout() }
            }
        } label: {
            Label(session.profile?.name ?? "Profil", systemImage: "person.crop.circle")
        }
    }
}

#if DEBUG
/// Écrans des captures d'écran de la CI (`-demoScreen album`, avec le faux serveur `apple/ci/mock_server.py`).
@MainActor
enum Demo {
    static var screen: String? { UserDefaults.standard.string(forKey: "demoScreen") }

    static func run(tab: Binding<MainTab>, musicPath: Binding<NavigationPath>, animePath: Binding<NavigationPath>) async {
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
        try? await Task.sleep(for: .seconds(1))
        if !["nowplaying", "queue"].contains(screen) { player.pause() }
        switch screen {
        case "home": tab.wrappedValue = .home
        case "search": tab.wrappedValue = .search
        case "anime": tab.wrappedValue = .anime
        case "arcs":
            tab.wrappedValue = .anime
            animePath.wrappedValue.append(ShowRoute(id: "6101"))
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
