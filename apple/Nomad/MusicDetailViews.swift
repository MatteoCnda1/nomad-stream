import SwiftUI

// MARK: Album

struct AlbumView: View {
    let albumId: String
    @State private var detail: AlbumDetail?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let detail {
                let album = detail.album
                let context = PlayContext(kind: .album, ref: album.id, title: album.displayTitle, subtitle: album.parentTitle, image: album.thumb)
                VStack(alignment: .leading, spacing: 18) {
                    CollectionHeader(title: album.displayTitle, subtitle: album.parentTitle, subtitleImage: album.parentThumb,
                                     subtitleRoute: album.artistId.map { .artist(id: $0, name: album.parentTitle ?? "") },
                                     meta: ["Album", album.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")) {
                        Cover(path: album.thumb, placeholder: "square.stack", corner: 2)
                    }
                    CollectionActions(tracks: detail.tracks, context: context) {
                        AlbumSaveButton(album: album)
                        DownloadTracksButton(tracks: detail.tracks)
                        Menu {
                            TrackMenuItems(tracks: detail.tracks, showNavigation: false)
                        } label: {
                            Image(systemName: "ellipsis").font(.title2).frame(height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(Array(detail.tracks.enumerated()), id: \.element.id) { i, t in
                            TrackRow(track: t, number: t.trackNumber ?? i + 1) {
                                MusicPlayer.shared.play(detail.tracks, startAt: i, context: context)
                            }
                        }
                    }
                    Text("\(detail.tracks.count) titres · \(formatLongDuration(ms: detail.tracks.compactMap(\.duration).reduce(0, +)))")
                        .font(.subheadline).foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 16)
                }
                .padding(.vertical, 16)
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView().padding(.top, 120).frame(maxWidth: .infinity)
            }
        }
        .background { CoverGradient(path: detail?.album.thumb) }
        .scrollTitle(detail?.album.displayTitle ?? "")
        .task { if detail == nil { await load() } }
    }

    private func load() async {
        do { detail = try await API.shared.get("/api/music/albums/\(albumId)"); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

// MARK: Playlist

struct PlaylistView: View {
    let playlistId: String
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var library = MusicLibrary.shared
    @State private var editing = false
    @State private var renaming = false
    @State private var confirmDelete = false
    @State private var newTitle = ""

    var body: some View {
        ScrollView {
            if let pl = library.playlist(playlistId) {
                let context = PlayContext(kind: .playlist, ref: pl.id, title: pl.title, subtitle: "Playlist", image: pl.mosaic.first)
                VStack(alignment: .leading, spacing: 18) {
                    CollectionHeader(title: pl.title, subtitle: session.profile?.name,
                                     meta: "\(pl.tracks.count) titres · \(formatLongDuration(ms: pl.totalDuration))") {
                        PlaylistArt(playlist: pl, corner: 2)
                    }
                    CollectionActions(tracks: pl.tracks, context: context) {
                        PlaylistDownloadButton(playlist: pl)
                        Menu {
                            if !pl.isLiked {
                                Button("Renommer", systemImage: "pencil") { newTitle = pl.title; renaming = true }
                            }
                            Button(pl.isLiked ? "Retirer des titres" : "Modifier l'ordre et les titres", systemImage: "list.bullet") { editing = true }
                            Divider()
                            TrackMenuItems(tracks: pl.tracks, showNavigation: false)
                            if !pl.isLiked {
                                Divider()
                                Button("Supprimer la playlist", systemImage: "trash", role: .destructive) { confirmDelete = true }
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(.title2).frame(height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    // Playlist importée de Spotify : avancement et mise à jour
                    if pl.spotify != nil { SpotifySyncSection(playlist: pl) }
                    if pl.tracks.isEmpty && pl.spotify == nil {
                        ContentUnavailableView("Playlist vide", systemImage: "music.note.list",
                                               description: Text("Menu « … » d'un titre → Ajouter à une playlist."))
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(Array(pl.tracks.enumerated()), id: \.offset) { i, t in
                            TrackRow(track: t, playlistId: pl.id, playlistIndex: i) {
                                MusicPlayer.shared.play(pl.tracks, startAt: i, context: context)
                            }
                        }
                    }
                }
                .padding(.vertical, 16)
                .sheet(isPresented: $editing) { EditPlaylistView(playlistId: pl.id) }
                .alert("Renommer la playlist", isPresented: $renaming) {
                    TextField("Nom", text: $newTitle)
                    Button("Enregistrer") { library.rename(pl.id, to: newTitle) }
                    Button("Annuler", role: .cancel) {}
                }
                .confirmationDialog("Supprimer « \(pl.title) » ?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Supprimer", role: .destructive) {
                        library.delete(pl.id)
                        dismiss()
                    }
                } message: {
                    Text("Elle disparaît aussi de l'appli web.")
                }
            } else if library.loaded {
                ContentUnavailableView("Playlist introuvable", systemImage: "music.note.list")
            } else {
                ProgressView().padding(.top, 120).frame(maxWidth: .infinity)
            }
        }
        .background {
            if playlistId == MusicLibrary.likedId {
                VStack(spacing: 0) {
                    LinearGradient(colors: [Color(red: 0.27, green: 0.13, blue: 0.75), Theme.background], startPoint: .top, endPoint: .bottom).frame(height: 420)
                    Theme.background
                }
                .ignoresSafeArea()
            } else {
                CoverGradient(path: library.playlist(playlistId)?.mosaic.first)
            }
        }
        .scrollTitle(library.playlist(playlistId)?.title ?? "")
        .task { if !library.loaded { await library.refresh() } }
    }
}

/// Réordonner, retirer des titres (liste en mode édition).
struct EditPlaylistView: View {
    let playlistId: String
    @Environment(\.dismiss) private var dismiss
    @State private var library = MusicLibrary.shared

    var body: some View {
        NavigationStack {
            List {
                if let pl = library.playlist(playlistId) {
                    ForEach(Array(pl.tracks.enumerated()), id: \.offset) { _, t in
                        HStack(spacing: 12) {
                            Cover(path: t.coverPath).frame(width: 40, height: 40)
                            VStack(alignment: .leading) {
                                Text(t.displayTitle).lineLimit(1)
                                Text(t.grandparentTitle ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .onDelete { library.remove(at: $0, from: playlistId) }
                    .onMove(perform: pl.isLiked ? nil : { library.move(from: $0, to: $1, in: playlistId) })
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle(library.playlist(playlistId)?.title ?? "Playlist")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
    }
}

// MARK: Artiste

struct ArtistView: View {
    let artistId: String
    let name: String
    @State private var detail: ArtistDetail?
    @State private var tracks: [MediaItem] = []
    @State private var error: String?
    @State private var showAllTracks = false

    private var context: PlayContext {
        PlayContext(kind: .artist, ref: artistId, title: detail?.artist.displayTitle ?? name, image: detail?.artist.thumb)
    }

    private var albums: [MediaItem] { (detail?.albums ?? []).sorted { ($0.year ?? 0) > ($1.year ?? 0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ZStack(alignment: .bottomLeading) {
                    RemoteImage(path: detail?.artist.art ?? detail?.artist.thumb)
                        .frame(height: 340)
                        .overlay {
                            LinearGradient(colors: [.black.opacity(0.1), .clear, Theme.background.opacity(0.85), Theme.background],
                                           startPoint: .top, endPoint: .bottom)
                        }
                    Text(detail?.artist.displayTitle ?? name)
                        .font(.system(size: 42, weight: .black))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                }
                if detail != nil {
                    CollectionActions(tracks: tracks, context: context) {
                        Button { radio() } label: {
                            Label("Radio", systemImage: "dot.radiowaves.left.and.right")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .overlay(Capsule().stroke(Theme.secondaryText, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                    }
                }
                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Titres").font(.title3.bold()).padding(.horizontal, 16)
                        LazyVStack(spacing: 0) {
                            ForEach(Array(tracks.prefix(showAllTracks ? 50 : 5).enumerated()), id: \.element.id) { i, t in
                                TrackRow(track: t) { MusicPlayer.shared.play(tracks, startAt: i, context: context) }
                            }
                        }
                        if tracks.count > 5 {
                            Button(showAllTracks ? "Afficher moins" : "Afficher plus") { withAnimation { showAllTracks.toggle() } }
                                .font(.subheadline.bold())
                                .padding(.horizontal, 16)
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                if !albums.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Discographie").font(.title3.bold()).padding(.horizontal, 16)
                        ForEach(albums) { album in
                            NavigationLink(value: MusicRoute.album(album.id)) {
                                HStack(spacing: 14) {
                                    Cover(path: album.thumb, placeholder: "square.stack").frame(width: 76, height: 76)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(album.displayTitle).font(.body.bold()).lineLimit(2)
                                        Text(["Album", album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                            .font(.subheadline).foregroundStyle(Theme.secondaryText)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let summary = detail?.artist.summary, !summary.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("À propos").font(.title3.bold())
                        Text(summary).font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(6)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 16)
                }
                if let error { ErrorRetry(message: error) { Task { await load() } } }
            }
            .padding(.bottom, 24)
        }
        .background { Theme.background.ignoresSafeArea() }
        .ignoresSafeArea(edges: .top)
        .scrollTitle(detail?.artist.displayTitle ?? name, threshold: 280)
        .task { if detail == nil { await load() } }
    }

    private func load() async {
        do {
            let d: ArtistDetail = try await API.shared.get("/api/music/artists/\(artistId)")
            detail = d
            error = nil
            await loadTracks(d.albums.sorted { ($0.year ?? 0) > ($1.year ?? 0) })
        } catch { self.error = error.localizedDescription }
    }

    /// Titres des albums (les 12 plus récents), dans l'ordre de la discographie.
    private func loadTracks(_ albums: [MediaItem]) async {
        let ids = albums.prefix(12).map(\.id)
        let loaded = await withTaskGroup(of: (Int, [MediaItem]).self) { group in
            for (i, id) in ids.enumerated() {
                group.addTask {
                    let a: AlbumDetail? = try? await API.shared.get("/api/music/albums/\(id)")
                    return (i, a?.tracks ?? [])
                }
            }
            var out: [(Int, [MediaItem])] = []
            for await r in group { out.append(r) }
            return out
        }
        tracks = loaded.sorted { $0.0 < $1.0 }.flatMap(\.1)
    }

    private func radio() {
        guard let seed = tracks.randomElement() else { return }
        MusicPlayer.shared.startRadio(from: seed)
    }
}

// MARK: Mix d'un genre

struct GenreMixView: View {
    let genre: MusicGenre
    @State private var tracks: [MediaItem]?
    @State private var error: String?

    private var context: PlayContext {
        PlayContext(kind: .genre, ref: genre.id, title: genre.name, subtitle: "Mix", image: genre.covers?.first)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CollectionHeader(title: "Mix \(genre.name)",
                                 meta: tracks.map { "\($0.count) titres · \(formatLongDuration(ms: $0.compactMap(\.duration).reduce(0, +)))" }) {
                    GenreMixArt(genre: genre)
                }
                if let tracks {
                    CollectionActions(tracks: tracks, context: context) {
                        DownloadTracksButton(tracks: tracks)
                        Button {
                            Task { await load() }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath").font(.title2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Nouveau mix")
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in
                            TrackRow(track: t) { MusicPlayer.shared.play(tracks, startAt: i, context: context) }
                        }
                    }
                } else if let error {
                    ErrorRetry(message: error) { Task { await load() } }
                } else {
                    ProgressView().padding(.top, 40).frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 16)
        }
        .background { CoverGradient(path: genre.covers?.first) }
        .scrollTitle("Mix \(genre.name)")
        .task { if tracks == nil { await load() } }
    }

    private func load() async {
        do {
            let enc = genre.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? genre.id
            let mix: GenreMix = try await API.shared.get("/api/music/genres/\(enc)/mix", query: ["limit": "100"])
            tracks = mix.items
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

/// Cœur d'un album : « Ma liste », comme sur l'appli web.
struct AlbumSaveButton: View {
    let album: MediaItem
    @State private var library = MusicLibrary.shared

    var body: some View {
        if library.available {
            let saved = library.isSaved(album.id)
            Button { library.toggleSaved(album) } label: {
                Image(systemName: saved ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(saved ? Color.accentColor : .secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(saved ? "Retirer de Ma liste" : "Ajouter à Ma liste")
        }
    }
}
