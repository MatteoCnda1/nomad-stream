import SwiftUI

// MARK: Navigation de la musique

/// Écrans de musique ouverts par valeur : depuis un lien, un menu ou le lecteur plein écran.
enum MusicRoute: Hashable {
    case album(String)
    case artist(id: String, name: String)
    case playlist(String)
    case genre(MusicGenre)
    case downloads
    case library
}

/// Ouverture d'un écran de musique depuis un menu ou le lecteur : l'onglet Musique s'en charge.
@MainActor @Observable
final class MusicRouter {
    static let shared = MusicRouter()
    var request: MusicRoute?

    func open(_ route: MusicRoute) {
        MusicPlayer.shared.showsFullPlayer = false
        request = route
    }
}

extension View {
    /// Destinations des écrans de musique, à poser sur chaque pile de navigation.
    func musicDestinations() -> some View {
        navigationDestination(for: MusicRoute.self) { route in
            switch route {
            case .album(let id): AlbumView(albumId: id)
            case .artist(let id, let name): ArtistView(artistId: id, name: name)
            case .playlist(let id): PlaylistView(playlistId: id)
            case .genre(let g): GenreMixView(genre: g)
            case .downloads: DownloadedTracksView()
            case .library: MusicLibraryView()
            }
        }
        .navigationDestination(for: AppRoute.self) { route in
            switch route {
            case .show(let id): ShowView(showId: id)
            case .wishlist: WishlistView()
            case .request(let query, let music): RequestView(initialQuery: query, initialKind: music ? .music : nil)
            case .account: AccountView()
            case .movie(let id): DetailView(itemId: id)
            case .downloads: DownloadsView()
            }
        }
    }
}

/// Écrans hors musique ouverts par chemin de navigation (fiche de série ou d'animé, « Ma liste »).
enum AppRoute: Hashable {
    case show(String)
    case wishlist
    /// Page « Demander » ; `music` : onglet Musique (comme `/demander?type=musique` sur le web).
    case request(query: String = "", music: Bool = false)
    case account
    case movie(String)
    case downloads
}

// MARK: Ligne de titre

struct TrackRow: View {
    let track: MediaItem
    /// Numéro de piste (album) à la place de la pochette.
    var number: Int? = nil
    var showCover = true
    /// Playlist d'où l'on peut retirer ce titre, et sa position.
    var playlistId: String? = nil
    var playlistIndex: Int? = nil
    let action: () -> Void

    @State private var player = MusicPlayer.shared
    @State private var library = MusicLibrary.shared
    @State private var downloads = DownloadManager.shared

    private var isCurrent: Bool { player.current?.id == track.id }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    if let number {
                        Group {
                            if isCurrent { PlayingBars(active: player.isPlaying) } else { Text("\(number)") }
                        }
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 26)
                    } else if showCover {
                        Cover(path: track.coverPath).frame(width: 48, height: 48)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            if isCurrent, number == nil { PlayingBars(active: player.isPlaying) }
                            Text(track.displayTitle)
                                .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 4) {
                            if downloads.localTrack(track.id) != nil {
                                Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(Color.accentColor)
                            }
                            Text(track.grandparentTitle ?? track.parentTitle ?? "")
                                .font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if library.isLiked(track) {
                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(Color.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                TrackMenuItems(tracks: [track], playlistId: playlistId, playlistIndex: playlistIndex)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .contextMenu { TrackMenuItems(tracks: [track], playlistId: playlistId, playlistIndex: playlistIndex) }
    }
}

/// Actions sur un ou plusieurs titres (menu « … », appui long, lecteur plein écran).
struct TrackMenuItems: View {
    let tracks: [MediaItem]
    var playlistId: String? = nil
    var playlistIndex: Int? = nil
    var showNavigation = true

    @State private var library = MusicLibrary.shared

    var body: some View {
        if let track = tracks.first, tracks.count == 1, library.available {
            Button(library.isLiked(track) ? "Retirer des titres likés" : "Ajouter aux titres likés",
                   systemImage: library.isLiked(track) ? "heart.slash" : "heart") { library.toggleLike(track) }
        }
        if library.available {
            Button("Ajouter à une playlist…", systemImage: "text.badge.plus") { library.pendingAdd = tracks }
        }
        if let playlistId, let playlistIndex {
            Button("Retirer de cette playlist", systemImage: "minus.circle", role: .destructive) {
                library.remove(at: IndexSet(integer: playlistIndex), from: playlistId)
            }
        }
        Divider()
        Button("Lire ensuite", systemImage: "text.line.first.and.arrowtriangle.forward") { MusicPlayer.shared.playNext(tracks) }
        Button("Ajouter à la file d'attente", systemImage: "text.line.last.and.arrowtriangle.forward") { MusicPlayer.shared.addToQueue(tracks) }
        if let track = tracks.first, tracks.count == 1 {
            Button("Radio à partir de ce titre", systemImage: "dot.radiowaves.left.and.right") { MusicPlayer.shared.startRadio(from: track) }
            if showNavigation {
                if let album = track.albumId {
                    Button("Voir l'album", systemImage: "square.stack") { MusicRouter.shared.open(.album(album)) }
                }
                if let artist = track.artistId {
                    Button("Voir l'artiste", systemImage: "music.mic") {
                        MusicRouter.shared.open(.artist(id: artist, name: track.grandparentTitle ?? ""))
                    }
                }
            }
        }
        Button(tracks.count == 1 ? "Télécharger" : "Tout télécharger", systemImage: "arrow.down.circle") {
            DownloadManager.shared.download(tracks: tracks)
        }
    }
}

/// Barres animées du titre en cours de lecture.
struct PlayingBars: View {
    let active: Bool

    var body: some View {
        Image(systemName: "waveform")
            .font(.caption.weight(.bold))
            .foregroundStyle(Color.accentColor)
            .symbolEffect(.variableColor.iterative.reversing, isActive: active)
    }
}

// MARK: En-tête et actions d'un album, d'une playlist, d'un mix

struct CollectionHeader<Art: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleImage: String? = nil
    /// Écran ouvert en touchant le sous-titre (l'artiste d'un album).
    var subtitleRoute: MusicRoute? = nil
    var meta: String? = nil
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            art()
                .frame(width: 236, height: 236)
                .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 8)
            Text(title).font(.title2.bold()).lineLimit(2)
            if let subtitle {
                let line = HStack(spacing: 8) {
                    if let subtitleImage { Cover(path: subtitleImage, placeholder: "music.mic", circle: true).frame(width: 24, height: 24) }
                    Text(subtitle).font(.subheadline.bold())
                }
                if let subtitleRoute {
                    NavigationLink(value: subtitleRoute) { line }.buttonStyle(.plain)
                } else {
                    line
                }
            }
            if let meta { Text(meta).font(.caption).foregroundStyle(Theme.secondaryText) }
        }
        .padding(.horizontal, 16)
    }
}

/// Rangée d'actions : à gauche ce que la page propose, à droite aléatoire et le grand bouton lecture.
struct CollectionActions<Leading: View>: View {
    let tracks: [MediaItem]
    let context: PlayContext
    @ViewBuilder var leading: () -> Leading

    @State private var player = MusicPlayer.shared

    private var playingHere: Bool { player.context?.id == context.id && player.current != nil }

    var body: some View {
        HStack(spacing: 22) {
            leading()
            Spacer()
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .font(.title2)
                    .foregroundStyle(player.shuffle ? Color.accentColor : Theme.secondaryText)
                    .overlay(alignment: .bottom) {
                        if player.shuffle { Circle().fill(Color.accentColor).frame(width: 4, height: 4).offset(y: 8) }
                    }
            }
            .buttonStyle(.plain)
            Button {
                if playingHere { player.toggle() } else { player.play(tracks, context: context) }
            } label: {
                Image(systemName: playingHere && player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(width: 56, height: 56)
                    .background(Color.accentColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(tracks.isEmpty)
        }
        .padding(.horizontal, 16)
        .foregroundStyle(Theme.secondaryText)
    }
}

struct DownloadTracksButton: View {
    let tracks: [MediaItem]
    @State private var downloads = DownloadManager.shared

    var body: some View {
        let done = !tracks.isEmpty && tracks.allSatisfy { downloads.status(of: $0.id) != nil }
        Button { downloads.download(tracks: tracks) } label: {
            Image(systemName: done ? "arrow.down.circle.fill" : "arrow.down.circle")
                .font(.title2)
                .foregroundStyle(done ? Color.accentColor : Theme.secondaryText)
        }
        .buttonStyle(.plain)
        .disabled(done || tracks.isEmpty)
        .accessibilityLabel(done ? "Téléchargé" : "Télécharger")
    }
}

/// Playlist téléchargée et tenue à jour, comme sur le web : anneau pendant le téléchargement,
/// pastille pleine ensuite ; un nouvel appui propose de la retirer de l'appareil.
struct PlaylistDownloadButton: View {
    let playlist: Playlist
    @Environment(Session.self) private var session
    @State private var downloads = DownloadManager.shared
    @State private var confirmRemove = false

    var body: some View {
        let synced = downloads.isSynced(playlist.id, profileId: session.profile?.id)
        let p = downloads.progress(of: playlist)
        Button {
            guard let pid = session.profile?.id else { return }
            if synced { confirmRemove = true; return }
            if p.total == 0 { MusicLibrary.shared.toast = "Aucun titre à télécharger"; return }
            downloads.enableSync(playlist, profileId: pid)
            MusicLibrary.shared.toast = "Téléchargement de « \(playlist.title) »"
        } label: {
            ZStack {
                if synced, p.done < p.total {
                    Circle().stroke(Color.accentColor.opacity(0.25), lineWidth: 2.5)
                    Circle().trim(from: 0, to: CGFloat(p.done) / CGFloat(max(p.total, 1)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(Double(p.done) / Double(max(p.total, 1)) * 100))").font(.system(size: 9, weight: .bold).monospacedDigit())
                } else {
                    Image(systemName: synced ? "arrow.down.circle.fill" : "arrow.down.circle")
                        .font(.title2)
                        .foregroundStyle(synced ? Color.accentColor : Theme.secondaryText)
                }
            }
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(!synced ? "Télécharger la playlist" : p.done < p.total ? "Téléchargement : \(p.done) sur \(p.total). Retirer de l'appareil" : "Playlist téléchargée. Retirer de l'appareil")
        .confirmationDialog("Retirer « \(playlist.title) » de l'appareil ?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Retirer", role: .destructive) {
                if let pid = session.profile?.id { downloads.disableSync(playlist.id, profileId: pid) }
            }
        } message: {
            Text("Ses titres seront effacés de l'appareil, sauf ceux d'une autre playlist téléchargée ou téléchargés à part.")
        }
    }
}

// MARK: Visuels

/// Visuel d'une playlist : pochette choisie, mosaïque de quatre albums, ou cœur des titres likés.
struct PlaylistArt: View {
    let playlist: Playlist
    var corner: CGFloat = 4

    var body: some View {
        Group {
            if playlist.isLiked {
                LikedArt()
            } else if let cover = playlist.coverArt {
                Cover(path: cover, corner: 0)
            } else if playlist.mosaic.count == 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { Cover(path: playlist.mosaic[0], corner: 0); Cover(path: playlist.mosaic[1], corner: 0) }
                    GridRow { Cover(path: playlist.mosaic[2], corner: 0); Cover(path: playlist.mosaic[3], corner: 0) }
                }
            } else if let first = playlist.mosaic.first {
                Cover(path: first, corner: 0)
            } else {
                Theme.tint(for: playlist.title).overlay(Image(systemName: "music.note.list").font(.title).foregroundStyle(.white.opacity(0.85)))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: corner))
    }
}

struct LikedArt: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.27, green: 0.13, blue: 0.85), Color(red: 0.55, green: 0.80, blue: 0.85)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(Image(systemName: "heart.fill").font(.system(size: 36)).foregroundStyle(.white))
            .aspectRatio(1, contentMode: .fit)
    }
}

/// Mix d'un genre : pochette, bandeau coloré et nom, façon « Daily Mix ».
struct GenreMixArt: View {
    let genre: MusicGenre

    var body: some View {
        Cover(path: genre.covers?.first, placeholder: "guitars", corner: 0)
            .overlay {
                GeometryReader { geo in
                    // Bandeau « Mix … » seulement quand la place le permet (pas dans les petites vignettes)
                    if geo.size.width >= 100 {
                        ZStack(alignment: .bottomLeading) {
                            LinearGradient(colors: [.clear, Theme.tint(for: genre.name).opacity(0.95)], startPoint: .top, endPoint: .bottom)
                                .frame(height: geo.size.height * 0.45)
                            Text("Mix \(genre.name)")
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .padding(10)
                        }
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
                    } else {
                        Theme.tint(for: genre.name).opacity(0.35)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// Carte d'étagère : pochette carrée (ronde pour un artiste), titre et sous-titre.
struct MediaCard<Art: View>: View {
    let title: String
    var subtitle: String? = nil
    var width: CGFloat = 148
    var centered = false
    @ViewBuilder let art: () -> Art

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 6) {
            art().frame(width: width, height: width)
            Text(title).font(.subheadline.bold()).lineLimit(1)
            if let subtitle { Text(subtitle).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2) }
        }
        .frame(width: width, alignment: centered ? .center : .leading)
        .multilineTextAlignment(centered ? .center : .leading)
    }
}

/// Étagère horizontale avec un titre de section.
struct MusicShelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold()).padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) { content() }
                    .padding(.horizontal, 16)
            }
        }
    }
}

// MARK: Ajout à une playlist

struct AddToPlaylistSheet: View {
    let tracks: [MediaItem]
    @Environment(\.dismiss) private var dismiss
    @State private var library = MusicLibrary.shared
    @State private var newTitle = ""
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                Button { creating = true } label: {
                    Label("Nouvelle playlist", systemImage: "plus").font(.body.bold())
                }
                Section {
                    row(library.liked)
                    ForEach(library.playlists) { row($0) }
                }
            }
            .navigationTitle("Ajouter à une playlist")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
            .alert("Nouvelle playlist", isPresented: $creating) {
                TextField("Nom", text: $newTitle)
                Button("Créer") {
                    library.create(title: newTitle, tracks: tracks)
                    dismiss()
                }
                Button("Annuler", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ pl: Playlist) -> some View {
        Button {
            if pl.isLiked {
                for t in tracks where !library.isLiked(t) { library.toggleLike(t) }
            } else {
                library.add(tracks, to: pl.id)
            }
            dismiss()
        } label: {
            HStack(spacing: 12) {
                PlaylistArt(playlist: pl).frame(width: 48, height: 48)
                VStack(alignment: .leading) {
                    Text(pl.title).foregroundStyle(.primary)
                    Text("\(pl.tracks.count) titres").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: Message bref

struct MusicToast: ViewModifier {
    @State private var library = MusicLibrary.shared

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let message = library.toast {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 130)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation { library.toast = nil }
                    }
            }
        }
        .animation(.spring(duration: 0.3), value: library.toast)
    }
}

// MARK: Durées

func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// « 1 h 12 min », « 48 min ».
func formatLongDuration(ms: Int) -> String {
    let minutes = ms / 60000
    return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
}

// MARK: Titre de la barre de navigation

/// Le titre n'apparaît dans la barre qu'une fois l'en-tête dépassé (iOS 18 / macOS 15 ; avant : toujours).
struct ScrollTitle: ViewModifier {
    let title: String
    var threshold: CGFloat = 320
    @State private var scrolled = false

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 18, macOS 15, *) {
                content
                    .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > threshold } action: { _, new in
                        scrolled = new
                    }
                    .navigationTitle(scrolled ? title : "")
            } else {
                content.navigationTitle(title)
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

extension View {
    func scrollTitle(_ title: String, threshold: CGFloat = 320) -> some View {
        modifier(ScrollTitle(title: title, threshold: threshold))
    }
}
