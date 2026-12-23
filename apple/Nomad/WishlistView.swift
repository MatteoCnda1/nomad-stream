import SwiftUI

/// « Ma liste » du profil, la même que sur l'appli web : films, séries, albums et titres
/// (les titres sont aussi les « Titres likés » de la musique).
struct WishlistView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "Tout", movies = "Films", shows = "Séries", albums = "Albums", tracks = "Titres"
        var id: Self { self }

        func matches(_ item: MediaItem) -> Bool {
            switch self {
            case .all: true
            case .movies: item.isMovie
            case .shows: item.isShow || item.isEpisode
            case .albums: item.isAlbum || item.isArtist
            case .tracks: item.isTrack
            }
        }
    }

    @State private var library = MusicLibrary.shared
    @State private var filter: Filter = .all
    @State private var byTitle = false

    private var shownItems: [MediaItem] {
        let list = library.wishlist.map(\.item).filter(filter.matches)
        guard byTitle else { return list }
        return list.sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
    }

    var body: some View {
        let items = shownItems
        let tracks = items.filter(\.isTrack)
        List {
            filters
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            if items.isEmpty {
                ContentUnavailableView("Rien ici pour l'instant", systemImage: "heart",
                                       description: Text("Touche le cœur d'un film, d'une série, d'un album ou d'un titre pour le retrouver ici et sur l'appli web."))
                    .listRowBackground(Color.clear)
            }
            ForEach(items) { item in
                Group {
                    if item.isTrack {
                        TrackRow(track: item) {
                            let start = tracks.firstIndex { $0.id == item.id } ?? 0
                            MusicPlayer.shared.play(tracks, startAt: start, context: Self.likedContext)
                        }
                    } else {
                        ItemLink(item: item) { WishRow(item: item) }
                    }
                }
                .listRowBackground(Color.clear)
            }
            .onDelete { offsets in
                for i in offsets where items.indices.contains(i) { library.toggleSaved(items[i]) }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Ma liste")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Tri", selection: $byTitle) {
                        Text("Ajout récent").tag(false)
                        Text("Titre").tag(true)
                    }
                } label: { Label("Tri", systemImage: "arrow.up.arrow.down") }
            }
        }
        .refreshable { await library.refresh() }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    let count = library.wishlist.filter { f.matches($0.item) }.count
                    if f == .all || count > 0 {
                        Button { filter = f } label: {
                            Text("\(f.rawValue) · \(count)")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(filter == f ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
                                .foregroundStyle(filter == f ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    static let likedContext = PlayContext(kind: .playlist, ref: MusicLibrary.likedId, title: "Titres likés", subtitle: "Playlist")
}

/// Ligne de « Ma liste » : affiche ou pochette, titre, type.
private struct WishRow: View {
    let item: MediaItem

    var body: some View {
        HStack(spacing: 12) {
            if item.isAlbum || item.isArtist {
                Cover(path: item.thumb, circle: item.isArtist).frame(width: 56, height: 56)
            } else {
                Poster(path: item.posterPath).frame(width: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle).font(.body.weight(.semibold)).lineLimit(2)
                Text(kind).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private var kind: String {
        let type: String
        switch item.type {
        case "movie": type = "Film"
        case "show": type = item.isAnime ? "Animé" : "Série"
        case "episode": type = "Épisode · \(item.grandparentTitle ?? "")"
        case "album": type = "Album · \(item.parentTitle ?? "")"
        case "artist": type = "Artiste"
        default: type = ""
        }
        return [type, item.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Bouton « Ma liste » d'une fiche (film, épisode, série).
struct WishlistButton: View {
    let item: MediaItem
    @State private var library = MusicLibrary.shared

    var body: some View {
        if library.available {
            let saved = library.isSaved(item.id)
            Button { library.toggleSaved(item) } label: {
                Label(saved ? "Dans Ma liste" : "Ma liste", systemImage: saved ? "checkmark" : "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }
}
