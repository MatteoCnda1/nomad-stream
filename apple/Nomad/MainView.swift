import SwiftUI

struct MainView: View {
    enum Tab: Hashable { case home, movies, shows, music, search }

    @Environment(Session.self) private var session
    @State private var tab: Tab = .home
    @State private var musicPath = NavigationPath()
    @State private var router = MusicRouter.shared

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { HomeView().musicDestinations() }
                .withMiniPlayer()
                .tabItem { Label("Accueil", systemImage: "house") }
                .tag(Tab.home)
            NavigationStack { LibraryView(kind: .movies).musicDestinations() }
                .withMiniPlayer()
                .tabItem { Label("Films", systemImage: "film") }
                .tag(Tab.movies)
            NavigationStack { LibraryView(kind: .shows).musicDestinations() }
                .withMiniPlayer()
                .tabItem { Label("Séries", systemImage: "tv") }
                .tag(Tab.shows)
            NavigationStack(path: $musicPath) { MusicHomeView().musicDestinations() }
                .withMiniPlayer()
                .tabItem { Label("Musique", systemImage: "music.note") }
                .tag(Tab.music)
            NavigationStack { SearchView().musicDestinations() }
                .withMiniPlayer()
                .tabItem { Label("Recherche", systemImage: "magnifyingglass") }
                .tag(Tab.search)
        }
        // Album, artiste… demandés depuis un menu ou le lecteur : ouverts dans l'onglet Musique
        .onChange(of: router.request) { _, route in
            guard let route else { return }
            tab = .music
            musicPath.append(route)
            router.request = nil
        }
        .task(id: session.profile?.id) { await MusicLibrary.shared.refresh() }
        #if DEBUG
        .task { await Demo.run(tab: $tab, musicPath: $musicPath) }
        #endif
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

    static func run(tab: Binding<MainView.Tab>, musicPath: Binding<NavigationPath>) async {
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
