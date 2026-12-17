import AVKit
import SwiftUI

// MARK: Onglet Musique

struct MusicView: View {
    enum Section: String, CaseIterable, Identifiable {
        case artists = "Artistes", playlists = "Playlists", genres = "Genres"
        var id: String { rawValue }
    }

    @Environment(Session.self) private var session
    @State private var section: Section = .artists

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $section) {
                ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding([.horizontal, .top])
            switch section {
            case .artists: ArtistsGrid()
            case .playlists: PlaylistsList(profileId: session.profile?.id)
            case .genres: GenresList()
            }
        }
        .navigationTitle("Musique")
    }
}

struct ArtistsGrid: View {
    @State private var items: [MediaItem] = []
    @State private var total = Int.max
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 14)], spacing: 18) {
                ForEach(items) { artist in
                    NavigationLink { ArtistView(artistId: artist.id, name: artist.displayTitle) } label: {
                        VStack {
                            Poster(path: artist.thumb, aspect: 1, placeholder: "music.mic").clipShape(Circle())
                            Text(artist.displayTitle).font(.caption.bold()).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .onAppear { if artist.id == items.last?.id { Task { await loadMore() } } }
                }
            }
            .padding()
            if loading { ProgressView().padding() }
            if let error { ErrorRetry(message: error) { Task { await loadMore() } } }
        }
        .task { if items.isEmpty { await loadMore() } }
    }

    private func loadMore() async {
        guard !loading, items.count < total else { return }
        loading = true; defer { loading = false }
        do {
            let page: Page = try await API.shared.get("/api/music/artists", query: ["offset": "\(items.count)", "limit": "120"])
            items += page.items.filter { new in !items.contains { $0.id == new.id } }
            total = page.items.isEmpty ? items.count : page.totalSize
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct PlaylistsList: View {
    let profileId: String?
    @State private var playlists: [Playlist]?
    @State private var error: String?

    var body: some View {
        List {
            if profileId == nil {
                ContentUnavailableView("Pas de profil", systemImage: "person.crop.circle.badge.questionmark", description: Text("Les playlists sont rangées dans les profils."))
            } else if let playlists, playlists.isEmpty {
                ContentUnavailableView("Aucune playlist", systemImage: "music.note.list", description: Text("Crée des playlists depuis l'appli web, elles apparaîtront ici."))
            } else if let playlists {
                ForEach(playlists) { pl in
                    NavigationLink { PlaylistView(playlist: pl) } label: {
                        HStack {
                            Poster(path: pl.coverArt ?? pl.tracks.first?.coverPath, aspect: 1, placeholder: "music.note.list").frame(width: 56)
                            VStack(alignment: .leading) {
                                Text(pl.title).bold()
                                Text("\(pl.tracks.count) titres").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        .listStyle(.plain)
        .refreshable { await load() }
        .task { if playlists == nil { await load() } }
    }

    private func load() async {
        guard let profileId else { return }
        do {
            let data: ProfileData = try await API.shared.get("/api/profiles/\(profileId)/data")
            playlists = data.playlists
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct GenresList: View {
    @State private var genres: [MusicGenre]?
    @State private var error: String?

    var body: some View {
        List {
            if let genres {
                ForEach(genres) { g in
                    NavigationLink { GenreMixView(genre: g) } label: {
                        HStack {
                            Poster(path: g.covers?.first, aspect: 1, placeholder: "guitars").frame(width: 56)
                            VStack(alignment: .leading) {
                                Text(g.name).bold()
                                Text("\(g.trackCount ?? 0) titres · \(g.artistCount ?? 0) artistes").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        .listStyle(.plain)
        .task { if genres == nil { await load() } }
    }

    private func load() async {
        do {
            let list: GenreList = try await API.shared.get("/api/music/genres")
            genres = list.items
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: Détails

struct ArtistView: View {
    let artistId: String
    let name: String
    @State private var detail: ArtistDetail?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let detail {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Button { radio() } label: { Label("Radio", systemImage: "dot.radiowaves.left.and.right") }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.horizontal)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], spacing: 18) {
                        ForEach(detail.albums) { album in
                            NavigationLink { AlbumView(albumId: album.id) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Poster(path: album.thumb, aspect: 1, placeholder: "square.stack")
                                    Text(album.displayTitle).font(.caption.bold()).lineLimit(1)
                                    if let y = album.year { Text(String(y)).font(.caption2).foregroundStyle(.secondary) }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.vertical)
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .navigationTitle(name)
        .task { if detail == nil { await load() } }
    }

    private func load() async {
        do { detail = try await API.shared.get("/api/music/artists/\(artistId)"); error = nil }
        catch { self.error = error.localizedDescription }
    }

    /// Radio de l'artiste : à partir d'un titre de son premier album.
    private func radio() {
        guard let album = detail?.albums.first else { return }
        Task {
            guard let a: AlbumDetail = try? await API.shared.get("/api/music/albums/\(album.id)"), let seed = a.tracks.randomElement() else { return }
            MusicPlayer.shared.startRadio(from: seed)
        }
    }
}

struct AlbumView: View {
    let albumId: String
    @State private var detail: AlbumDetail?
    @State private var error: String?

    var body: some View {
        List {
            if let detail {
                Section {
                    VStack(spacing: 10) {
                        Poster(path: detail.album.thumb, aspect: 1, placeholder: "square.stack").frame(maxWidth: 260)
                        Text(detail.album.displayTitle).font(.title2.bold()).multilineTextAlignment(.center)
                        if let artist = detail.album.parentTitle { Text(artist).foregroundStyle(.secondary) }
                        PlayButtons(tracks: detail.tracks, title: detail.album.displayTitle)
                    }
                    .frame(maxWidth: .infinity)
                }
                Section {
                    ForEach(Array(detail.tracks.enumerated()), id: \.element.id) { i, t in
                        TrackRow(track: t, number: t.trackNumber) {
                            MusicPlayer.shared.play(detail.tracks, startAt: i, title: detail.album.displayTitle)
                        }
                    }
                }
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(detail?.album.displayTitle ?? "")
        .toolbar {
            if let tracks = detail?.tracks {
                ToolbarItem { DownloadTracksButton(tracks: tracks) }
            }
        }
        .task { if detail == nil { await load() } }
    }

    private func load() async {
        do { detail = try await API.shared.get("/api/music/albums/\(albumId)"); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

struct PlaylistView: View {
    let playlist: Playlist

    var body: some View {
        List {
            Section { PlayButtons(tracks: playlist.tracks, title: playlist.title).frame(maxWidth: .infinity) }
            Section {
                ForEach(Array(playlist.tracks.enumerated()), id: \.offset) { i, t in
                    TrackRow(track: t, showArtist: true) {
                        MusicPlayer.shared.play(playlist.tracks, startAt: i, title: playlist.title)
                    }
                }
            }
        }
        .navigationTitle(playlist.title)
        .toolbar { ToolbarItem { DownloadTracksButton(tracks: playlist.tracks) } }
    }
}

struct GenreMixView: View {
    let genre: MusicGenre
    @State private var tracks: [MediaItem]?
    @State private var error: String?

    var body: some View {
        List {
            if let tracks {
                Section { PlayButtons(tracks: tracks, title: genre.name).frame(maxWidth: .infinity) }
                Section {
                    ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in
                        TrackRow(track: t, showArtist: true) { MusicPlayer.shared.play(tracks, startAt: i, title: genre.name) }
                    }
                }
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(genre.name)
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

// MARK: Composants

struct PlayButtons: View {
    let tracks: [MediaItem]
    let title: String

    var body: some View {
        HStack {
            Button { MusicPlayer.shared.play(tracks, title: title) } label: { Label("Lecture", systemImage: "play.fill").frame(minWidth: 110) }
                .buttonStyle(.borderedProminent)
            Button { MusicPlayer.shared.shuffle(tracks, title: title) } label: { Label("Aléatoire", systemImage: "shuffle").frame(minWidth: 110) }
                .buttonStyle(.bordered)
        }
        .disabled(tracks.isEmpty)
    }
}

struct TrackRow: View {
    let track: MediaItem
    var number: Int? = nil
    var showArtist = false
    let action: () -> Void
    @State private var player = MusicPlayer.shared
    @State private var downloads = DownloadManager.shared

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let number {
                    Text("\(number)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 24)
                } else {
                    Poster(path: track.coverPath, aspect: 1, placeholder: "music.note").frame(width: 44)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.displayTitle)
                        .foregroundStyle(player.current?.id == track.id ? Color.accentColor : .primary)
                        .lineLimit(1)
                    if showArtist, let artist = track.grandparentTitle {
                        Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if downloads.localTrack(track.id) != nil {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.secondary).font(.caption)
                }
                if let d = track.duration { Text(formatDuration(Double(d) / 1000)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") { MusicPlayer.shared.enqueue([track]) }
            Button("Radio à partir de ce titre", systemImage: "dot.radiowaves.left.and.right") { MusicPlayer.shared.startRadio(from: track) }
            Button("Télécharger", systemImage: "arrow.down.circle") { DownloadManager.shared.download(tracks: [track]) }
        }
    }
}

struct DownloadTracksButton: View {
    let tracks: [MediaItem]
    @State private var downloads = DownloadManager.shared

    var body: some View {
        let done = tracks.allSatisfy { downloads.status(of: $0.id) != nil }
        Button {
            downloads.download(tracks: tracks)
        } label: {
            Label(done ? "Téléchargé" : "Télécharger", systemImage: done ? "checkmark.circle" : "arrow.down.circle")
        }
        .disabled(done || tracks.isEmpty)
    }
}

func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: Mini-lecteur et écran « En cours »

struct MiniPlayer: View {
    @State private var player = MusicPlayer.shared
    @State private var showNowPlaying = false

    var body: some View {
        if let track = player.current {
            HStack(spacing: 12) {
                Poster(path: track.coverPath, aspect: 1, placeholder: "music.note").frame(width: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.displayTitle).font(.subheadline.bold()).lineLimit(1)
                    Text(track.grandparentTitle ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 36, height: 36)
                }
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.title3).frame(width: 36, height: 36)
                }
                .disabled(!player.hasNext)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    Capsule().fill(Color.accentColor)
                        .frame(width: geo.size.width * (player.duration > 0 ? min(1, player.position / player.duration) : 0), height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
            .onTapGesture { showNowPlaying = true }
            .sheet(isPresented: $showNowPlaying) { NowPlayingView() }
        }
    }
}

struct NowPlayingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player = MusicPlayer.shared
    @State private var scrubbing: Double?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let track = player.current {
                    VStack(spacing: 20) {
                        Poster(path: track.coverPath, aspect: 1, placeholder: "music.note")
                            .frame(maxWidth: 340)
                            .shadow(radius: 12)
                        VStack(spacing: 4) {
                            Text(track.displayTitle).font(.title2.bold()).multilineTextAlignment(.center)
                            Text([track.grandparentTitle, track.parentTitle].compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        VStack {
                            Slider(value: Binding(get: { scrubbing ?? player.position }, set: { scrubbing = $0 }),
                                   in: 0...max(player.duration, 1)) { editing in
                                if !editing, let s = scrubbing { player.seek(to: s); scrubbing = nil }
                            }
                            HStack {
                                Text(formatDuration(scrubbing ?? player.position))
                                Spacer()
                                Text("-" + formatDuration(max(0, player.duration - (scrubbing ?? player.position))))
                            }
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 40) {
                            Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title) }
                            Button { player.toggle() } label: { Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64)) }
                            Button { player.next() } label: { Image(systemName: "forward.fill").font(.title) }.disabled(!player.hasNext)
                        }
                        .buttonStyle(.plain)
                        #if os(iOS)
                        AirPlayButton().frame(width: 44, height: 44)
                        #endif
                        if player.queue.count > 1 {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(player.queueTitle ?? "File d'attente").font(.headline)
                                ForEach(Array(player.queue.enumerated()), id: \.offset) { i, t in
                                    Button { player.jump(to: i) } label: {
                                        HStack {
                                            Text(t.displayTitle).foregroundStyle(i == player.index ? Color.accentColor : .primary).lineLimit(1)
                                            Spacer()
                                            Text(t.grandparentTitle ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding()
                } else {
                    ContentUnavailableView("Rien en lecture", systemImage: "music.note")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            }
        }
    }
}

#if os(iOS)
/// Bouton AirPlay (enceintes, Apple TV, voiture).
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
