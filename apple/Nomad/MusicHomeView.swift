import SwiftUI

// MARK: Onglet Musique : accueil façon Spotify

struct MusicHomeView: View {
    @Environment(Session.self) private var session
    @State private var library = MusicLibrary.shared
    @State private var hubs: Hubs?
    @State private var genres: [MusicGenre] = []
    @State private var artists: [MediaItem] = []
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                ShortcutGrid(items: shortcuts)
                    .padding(.horizontal, 16)
                if let error, hubs == nil {
                    ErrorRetry(message: error) { Task { await load() } }
                }
                if library.recents.count > 0 {
                    MusicShelf(title: "Récemment écoutés") {
                        ForEach(library.recents.prefix(15)) { ctx in
                            ContextLink(context: ctx) {
                                MediaCard(title: ctx.title, subtitle: [ctx.label, ctx.subtitle].compactMap { $0 }.joined(separator: " · "),
                                          width: 132, centered: ctx.kind == .artist) {
                                    ContextArt(context: ctx)
                                }
                            }
                        }
                    }
                }
                if !library.playlists.isEmpty {
                    MusicShelf(title: "Vos playlists") {
                        ForEach(library.playlists) { pl in
                            NavigationLink(value: MusicRoute.playlist(pl.id)) {
                                MediaCard(title: pl.title, subtitle: "\(pl.tracks.count) titres") { PlaylistArt(playlist: pl) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !genres.isEmpty {
                    MusicShelf(title: "Vos mix") {
                        ForEach(genres.prefix(12)) { g in
                            NavigationLink(value: MusicRoute.genre(g)) {
                                MediaCard(title: "Mix \(g.name)", subtitle: "\(g.artistCount ?? 0) artistes") { GenreMixArt(genre: g) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let albums = hubs?.recentMusic, !albums.isEmpty {
                    MusicShelf(title: "Ajoutés récemment") {
                        ForEach(albums) { album in
                            NavigationLink(value: MusicRoute.album(album.id)) {
                                MediaCard(title: album.displayTitle, subtitle: album.parentTitle) { Cover(path: album.thumb, placeholder: "square.stack") }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !artists.isEmpty {
                    MusicShelf(title: "Artistes") {
                        ForEach(artists) { artist in
                            NavigationLink(value: MusicRoute.artist(id: artist.id, name: artist.displayTitle)) {
                                MediaCard(title: artist.displayTitle, subtitle: "Artiste", width: 132, centered: true) {
                                    Cover(path: artist.thumb, placeholder: "music.mic", circle: true)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle(greeting)
        .toolbar {
            ToolbarItem {
                NavigationLink(value: MusicRoute.library) { Label("Bibliothèque", systemImage: "books.vertical") }
            }
            ToolbarItem {
                NavigationLink(value: MusicRoute.downloads) { Label("Téléchargés", systemImage: "arrow.down.circle") }
            }
        }
        .refreshable { await load() }
        .task { if hubs == nil { await load() } }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 5 || h >= 18 ? "Bonsoir" : h < 12 ? "Bonjour" : "Bon après-midi"
    }

    /// Raccourcis du haut : titres likés, puis ce qui a été écouté récemment, puis les playlists.
    private var shortcuts: [Shortcut] {
        var out: [Shortcut] = []
        if library.available { out.append(.playlist(library.liked)) }
        out += library.recents.prefix(7).map(Shortcut.context)
        for pl in library.playlists where out.count < 8 && !out.contains(where: { $0.id == "playlist:\(pl.id)" }) {
            out.append(.playlist(pl))
        }
        return Array(out.prefix(8))
    }

    private func load() async {
        async let lib: Void = library.refresh()
        async let h: Hubs? = try? API.shared.get("/api/hubs")
        async let g: GenreList? = try? API.shared.get("/api/music/genres")
        async let a: Page? = try? API.shared.get("/api/music/artists", query: ["offset": "0", "limit": "30"])
        let (hubs, genres, artists) = await (h, g, a)
        await lib
        if let hubs { self.hubs = hubs; error = nil } else { error = "Serveur injoignable" }
        if let genres { self.genres = genres.items.sorted { ($0.trackCount ?? 0) > ($1.trackCount ?? 0) } }
        if let artists { self.artists = artists.items }
    }
}

/// Raccourci de la grille d'accueil.
enum Shortcut: Identifiable {
    case playlist(Playlist)
    case context(PlayContext)

    var id: String {
        switch self {
        case .playlist(let p): "playlist:\(p.id)"
        case .context(let c): c.id
        }
    }
}

struct ShortcutGrid: View {
    let items: [Shortcut]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(items) { item in
                switch item {
                case .playlist(let pl):
                    NavigationLink(value: MusicRoute.playlist(pl.id)) { tile(pl.title) { PlaylistArt(playlist: pl, corner: 0) } }
                        .buttonStyle(.plain)
                case .context(let ctx):
                    ContextLink(context: ctx) { tile(ctx.title) { ContextArt(context: ctx, corner: 0) } }
                }
            }
        }
    }

    private func tile<Art: View>(_ title: String, @ViewBuilder art: () -> Art) -> some View {
        HStack(spacing: 0) {
            art().frame(width: 56, height: 56)
            Text(title)
                .font(.caption.bold())
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 8)
            Spacer(minLength: 0)
        }
        .frame(height: 56)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }
}

/// Ouvre ce qu'un contexte de lecture désigne (album, playlist…) ; une radio se relance.
struct ContextLink<Label: View>: View {
    let context: PlayContext
    @ViewBuilder let label: () -> Label

    var body: some View {
        if let route {
            NavigationLink(value: route) { label() }.buttonStyle(.plain)
        } else {
            Button {
                Task {
                    guard let items: TrackList = try? await API.shared.get("/api/music/radio", query: ["seed": context.ref, "limit": "1"]),
                          let seed = items.items.first else { return }
                    MusicPlayer.shared.startRadio(from: seed)
                }
            } label: { label() }
            .buttonStyle(.plain)
        }
    }

    private var route: MusicRoute? {
        switch context.kind {
        case .album: .album(context.ref)
        case .artist: .artist(id: context.ref, name: context.title)
        case .playlist: .playlist(context.ref)
        case .genre: .genre(MusicGenre(id: context.ref, name: context.title, trackCount: nil, artistCount: nil, covers: context.image.map { [$0] }))
        case .downloads: .downloads
        case .radio, .search: nil
        }
    }
}

struct ContextArt: View {
    let context: PlayContext
    var corner: CGFloat = 4
    @State private var library = MusicLibrary.shared

    var body: some View {
        switch context.kind {
        case .playlist:
            if let pl = library.playlist(context.ref) { PlaylistArt(playlist: pl, corner: corner) }
            else { Cover(path: context.image, placeholder: "music.note.list", corner: corner) }
        case .artist:
            Cover(path: context.image, placeholder: "music.mic", circle: true)
        case .genre:
            GenreMixArt(genre: MusicGenre(id: context.ref, name: context.title, trackCount: nil, artistCount: nil, covers: context.image.map { [$0] }))
        case .downloads:
            Color.accentColor.overlay(Image(systemName: "arrow.down").font(.title).foregroundStyle(.black)).aspectRatio(1, contentMode: .fit)
        case .radio:
            Cover(path: context.image, placeholder: "dot.radiowaves.left.and.right", corner: corner)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.caption.bold()).padding(5)
                        .background(.black.opacity(0.6), in: Circle()).padding(4)
                }
        default:
            Cover(path: context.image, placeholder: "square.stack", corner: corner)
        }
    }
}

// MARK: Bibliothèque

struct MusicLibraryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case playlists = "Playlists", artists = "Artistes", genres = "Mix", downloads = "Téléchargés"
        var id: String { rawValue }
    }

    @State private var library = MusicLibrary.shared
    @State private var filter: Filter?
    @State private var artists: [MediaItem] = []
    @State private var artistsTotal = Int.max
    @State private var genres: [MusicGenre] = []
    @State private var creating = false
    @State private var importingSpotify = false
    @State private var newTitle = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if filter != nil {
                            Button { filter = nil } label: { Image(systemName: "xmark").font(.caption.bold()).padding(9).background(Theme.card, in: Circle()) }
                                .buttonStyle(.plain)
                        }
                        ForEach(Filter.allCases.filter { filter == nil || filter == $0 }) { f in
                            Button { filter = filter == f ? nil : f } label: {
                                Text(f.rawValue).font(.subheadline)
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(filter == f ? Color.accentColor : Theme.card, in: Capsule())
                                    .foregroundStyle(filter == f ? .black : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 10)

                if show(.playlists), library.available {
                    row(title: library.liked.title, subtitle: "Playlist · \(library.liked.tracks.count) titres", route: .playlist(library.liked.id)) {
                        LikedArt()
                    }
                    ForEach(library.playlists) { pl in
                        row(title: pl.title, subtitle: "Playlist · \(pl.tracks.count) titres", route: .playlist(pl.id)) { PlaylistArt(playlist: pl) }
                    }
                }
                if show(.downloads) {
                    row(title: "Titres téléchargés", subtitle: "Écoute sans connexion", route: .downloads) {
                        Color.accentColor.overlay(Image(systemName: "arrow.down").font(.title2.bold()).foregroundStyle(.black))
                    }
                }
                if show(.genres) {
                    ForEach(genres) { g in
                        row(title: "Mix \(g.name)", subtitle: "Mix · \(g.trackCount ?? 0) titres", route: .genre(g)) { GenreMixArt(genre: g) }
                    }
                }
                if show(.artists) {
                    ForEach(artists) { a in
                        row(title: a.displayTitle, subtitle: "Artiste", route: .artist(id: a.id, name: a.displayTitle), circle: true) {
                            Cover(path: a.thumb, placeholder: "music.mic", circle: true)
                        }
                        .onAppear { if a.id == artists.last?.id { Task { await loadArtists() } } }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Bibliothèque")
        .toolbar {
            if library.available {
                ToolbarItem {
                    Menu {
                        Button("Nouvelle playlist", systemImage: "plus") { creating = true }
                        Button("Importer depuis Spotify", systemImage: "square.and.arrow.down") { importingSpotify = true }
                    } label: {
                        Label("Nouvelle playlist", systemImage: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $importingSpotify) { SpotifyImportSheet() }
        .alert("Nouvelle playlist", isPresented: $creating) {
            TextField("Nom", text: $newTitle)
            Button("Créer") { library.create(title: newTitle); newTitle = "" }
            Button("Annuler", role: .cancel) {}
        }
        .refreshable { await library.refresh() }
        .task {
            if artists.isEmpty { await loadArtists() }
            if genres.isEmpty, let g: GenreList = try? await API.shared.get("/api/music/genres") { genres = g.items }
        }
    }

    private func show(_ f: Filter) -> Bool { filter == nil ? f != .genres : filter == f }

    private func row<Art: View>(title: String, subtitle: String, route: MusicRoute, circle: Bool = false, @ViewBuilder art: () -> Art) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                art().frame(width: 64, height: 64).clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body).lineLimit(1)
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadArtists() async {
        guard artists.count < artistsTotal else { return }
        guard let page: Page = try? await API.shared.get("/api/music/artists", query: ["offset": "\(artists.count)", "limit": "120"]) else { return }
        artists += page.items.filter { new in !artists.contains { $0.id == new.id } }
        artistsTotal = page.items.isEmpty ? artists.count : page.totalSize
    }
}

// MARK: Titres téléchargés

struct DownloadedTracksView: View {
    @State private var downloads = DownloadManager.shared

    private var tracks: [MediaItem] { downloads.tracks.filter { $0.state == .ready }.map(\.item) }
    private let context = PlayContext.downloads

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CollectionHeader(title: "Titres téléchargés", meta: "\(tracks.count) titres · écoute sans connexion") {
                    Color.accentColor.overlay(Image(systemName: "arrow.down").font(.system(size: 64, weight: .bold)).foregroundStyle(.black))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                CollectionActions(tracks: tracks, context: context) { EmptyView() }
                if tracks.isEmpty {
                    ContentUnavailableView("Aucun titre téléchargé", systemImage: "arrow.down.circle",
                                           description: Text("Menu « … » d'un titre, d'un album ou d'une playlist → Télécharger."))
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                        TrackRow(track: t) { MusicPlayer.shared.play(tracks, startAt: i, context: context) }
                    }
                }
            }
            .padding(.vertical, 16)
        }
        .background { CoverGradient(path: nil, height: 360) }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
