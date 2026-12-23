import SwiftUI

struct SearchView: View {
    @Environment(Session.self) private var session
    @State private var query = ""
    @State private var result: SearchResult?
    @State private var error: String?
    @State private var genres: [MusicGenre] = []
    @State private var filter: ResultGroup = .all

    /// Pastilles de filtre, comme sur le web : « Tout » montre le début de chaque groupe.
    enum ResultGroup: String, CaseIterable {
        case all, artists, albums, tracks, movies, shows

        var title: String {
            switch self {
            case .all: "Tout"
            case .artists: "Artistes"
            case .albums: "Albums"
            case .tracks: "Titres"
            case .movies: "Films"
            case .shows: "Séries"
            }
        }

        /// Éléments montrés dans « Tout » (la suite via « Tout afficher »).
        var preview: Int {
            switch self {
            case .artists, .albums: 6
            case .tracks: 5
            default: 10
            }
        }

        func items(_ r: SearchResult) -> [MediaItem] {
            switch self {
            case .all: []
            case .artists: r.artists
            case .albums: r.albums
            case .tracks: r.tracks
            case .movies: r.movies
            case .shows: r.shows
            }
        }
    }

    var body: some View {
        Group {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                browse
            } else {
                results
            }
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Recherche")
        .searchable(text: $query, prompt: "Films, séries, artistes, titres…")
        #if DEBUG
        .onAppear { if Demo.screen == "searchresults", query.isEmpty { query = "né" } }
        #endif
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { result = nil; filter = .all; return }
            try? await Task.sleep(for: .milliseconds(300)) // anti-rebond
            guard !Task.isCancelled else { return }
            do { result = try await API.shared.get("/api/search", query: ["q": q]); error = nil }
            catch is CancellationError {}
            catch let e as URLError where e.code == .cancelled {}
            catch { self.error = error.localizedDescription }
        }
        .task { if genres.isEmpty, let g: GenreList = try? await API.shared.get("/api/music/genres") { genres = g.items } }
    }

    /// « Parcourir tout » : une tuile colorée par genre musical.
    private var browse: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Parcourir tout").font(.title3.bold())
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(Array(genres.enumerated()), id: \.element.id) { i, g in
                        NavigationLink(value: MusicRoute.genre(g)) { GenreTile(genre: g, color: Theme.tint(index: i)) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
    }

    private var results: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if let result {
                if result.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    chips(result)
                }
                if filter == .all {
                    if let top = result.top {
                        Section("Meilleur résultat") {
                            TopResult(item: top) { play(result, top) }
                                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                                .listRowSeparator(.hidden)
                        }
                    }
                    ForEach([ResultGroup.tracks, .artists, .albums, .movies, .shows], id: \.self) { g in
                        section(g, result, limit: g.preview)
                    }
                } else {
                    section(filter, result, limit: nil)
                }
            }
            // Comme sur le web mobile : un titre absent de Plex se demande depuis la recherche
            if session.requestsEnabled, result != nil {
                Section {
                    NavigationLink { RequestView(initialQuery: query.trimmingCharacters(in: .whitespaces)) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Pas dans la bibliothèque ?").font(.subheadline).foregroundStyle(Theme.secondaryText)
                                Text("Demander « \(query.trimmingCharacters(in: .whitespaces)) »").font(.body.weight(.semibold))
                            }
                        } icon: {
                            Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// Pastilles Tout / Artistes / Albums… avec le nombre de résultats.
    private func chips(_ r: SearchResult) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ResultGroup.allCases.filter { $0 == .all || !$0.items(r).isEmpty }, id: \.self) { g in
                    Button { withAnimation(.snappy) { filter = g } } label: {
                        HStack(spacing: 4) {
                            Text(g.title)
                            if g != .all { Text("\(g.items(r).count)").foregroundStyle(filter == g ? .black.opacity(0.6) : Theme.secondaryText) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .foregroundStyle(filter == g ? .black : .white)
                        .background(filter == g ? Color.white : Color.white.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    /// Meilleur résultat : un titre se lance, le reste ouvre sa fiche (bouton dans la carte).
    private func play(_ r: SearchResult, _ top: MediaItem) {
        guard top.isTrack else { return }
        let i = r.tracks.firstIndex(where: { $0.id == top.id })
        MusicPlayer.shared.play(i == nil ? [top] : r.tracks, startAt: i ?? 0, context: PlayContext(kind: .search, ref: query, title: "Recherche « \(query) »"))
    }

    @ViewBuilder
    private func section(_ g: ResultGroup, _ r: SearchResult, limit: Int?) -> some View {
        let all = g.items(r)
        let items = limit.map { Array(all.prefix($0)) } ?? all
        if g == .tracks, !items.isEmpty {
            Section {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t) {
                        MusicPlayer.shared.play(r.tracks, startAt: i, context: PlayContext(kind: .search, ref: query, title: "Recherche « \(query) »"))
                    }
                    .listRowInsets(EdgeInsets())
                }
            } header: {
                header(g, more: limit != nil && all.count > items.count)
            }
        } else if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    ItemLink(item: item) {
                        HStack(spacing: 12) {
                            if item.isArtist || item.isAlbum {
                                Cover(path: item.posterPath, placeholder: item.isArtist ? "music.mic" : "square.stack", circle: item.isArtist)
                                    .frame(width: 56, height: 56)
                            } else {
                                Poster(path: item.posterPath).frame(width: 40)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.displayTitle).font(.body).lineLimit(1)
                                Text(kind(item)).font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(1)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                }
            } header: {
                header(g, more: limit != nil && all.count > items.count)
            }
        }
    }

    private func header(_ g: ResultGroup, more: Bool) -> some View {
        HStack {
            Text(g.title)
            Spacer()
            if more {
                Button("Tout afficher") { withAnimation(.snappy) { filter = g } }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
            }
        }
    }

    private func kind(_ item: MediaItem) -> String {
        if item.isArtist { return "Artiste" }
        if item.isAlbum { return ["Album", item.parentTitle].compactMap { $0 }.joined(separator: " · ") }
        if item.isShow { return [item.isAnime ? "Animé" : "Série", item.year.map(String.init)].compactMap { $0 }.joined(separator: " · ") }
        return ["Film", item.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Tuile d'un genre : couleur, nom, pochette inclinée dans le coin.
struct GenreTile: View {
    let genre: MusicGenre
    var color: Color?

    var body: some View {
        ZStack(alignment: .topLeading) {
            color ?? Theme.tint(for: genre.name)
            Text(genre.name)
                .font(.headline.weight(.heavy))
                .foregroundStyle(.white)
                .padding(12)
            Cover(path: genre.covers?.first, corner: 4)
                .frame(width: 64, height: 64)
                .rotationEffect(.degrees(25))
                .shadow(color: .black.opacity(0.35), radius: 6, x: -2, y: 2)
                .offset(x: 18, y: 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .frame(height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Carte « Meilleur résultat » : grande vignette, type, artiste ou année, bouton rouge.
private struct TopResult: View {
    let item: MediaItem
    let play: () -> Void

    var body: some View {
        if item.isTrack {
            Button(action: play) { card }.buttonStyle(.plain)
        } else {
            ItemLink(item: item) { card }
        }
    }

    private var isVideo: Bool { item.isMovie || item.isShow || item.isEpisode }

    private var typeLabel: String {
        if item.isArtist { return "Artiste" }
        if item.isAlbum { return "Album" }
        if item.isTrack { return "Titre" }
        if item.isShow { return item.isAnime ? "Animé" : "Série" }
        if item.isEpisode { return "Épisode" }
        return "Film"
    }

    private var sub: String? {
        if item.isAlbum { return item.parentTitle }
        if item.isTrack { return item.grandparentTitle }
        return isVideo ? item.year.map(String.init) : nil
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            Group {
                if isVideo {
                    Poster(path: item.posterPath).frame(width: 92)
                } else {
                    Cover(path: item.isTrack ? (item.parentThumb ?? item.thumb) : item.posterPath,
                          placeholder: item.isArtist ? "music.mic" : "music.note", circle: item.isArtist)
                        .frame(width: 108, height: 108)
                }
            }
            .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.displayTitle).font(.title.bold()).lineLimit(2)
                    HStack(spacing: 8) {
                        Text(typeLabel)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .overlay(Capsule().strokeBorder(.white.opacity(0.3)))
                        if let sub { Text(sub).font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(1) }
                    }
                }
                Spacer()
                Image(systemName: "play.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Color.accentColor, in: Circle())
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }
}
