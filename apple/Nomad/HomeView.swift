import SwiftUI

/// Accueil, comme celui du web : filtre, accès rapides, « À la une », reprises (lancées d'un toucher),
/// nouveautés musique, mixes par genre, films, séries et animés récents.
struct HomeView: View {
    /// Filtre de l'accueil, comme sur l'appli web.
    enum Filter: String, CaseIterable, Identifiable {
        case all = "Tout", movies = "Films", series = "Séries", anime = "Animés", music = "Musique"
        var id: Self { self }
    }

    @Binding var path: NavigationPath
    @Environment(PlayerPresenter.self) private var presenter
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var hubs: Hubs?
    @State private var genres: [MusicGenre] = []
    @State private var error: String?
    @State private var filter: Filter = .all

    private var compact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        ScrollView {
            if let hubs {
                content(hubs)
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Nomad")
        .toolbar {
            ToolbarItem {
                NavigationLink { DownloadsView() } label: { Label("Téléchargements", systemImage: "arrow.down.circle") }
            }
            ToolbarItem { ProfileMenu() }
        }
        .refreshable { await load() }
        .task { if hubs == nil { await load() } }
        // Fin d'une vidéo lancée d'ici : « Reprendre » a changé
        .onChange(of: presenter.request == nil) { _, closed in if closed { Task { await load() } } }
    }

    private func content(_ hubs: Hubs) -> some View {
        let onDeck = (hubs.onDeck ?? []).filter(matches)
        let movies = hubs.recentMovies ?? []
        let series = hubs.recentSeries ?? hubs.recentShows ?? []
        let anime = hubs.recentAnime ?? []
        let music = hubs.recentMusic ?? []
        let showMovies = filter == .all || filter == .movies
        let showMusic = filter == .all || filter == .music
        // À la une : reprises puis nouveautés de la catégorie (« Tout » : séries et animés mêlés)
        let shows: [MediaItem] = switch filter {
        case .all: hubs.recentShows ?? series + anime
        case .series: series
        case .anime: anime
        default: []
        }
        let candidates = onDeck + (showMovies ? movies : []) + shows
        let heroes = filter == .music ? [] : Array(candidates.filter { $0.art != nil || $0.thumb != nil }.prefix(4))
        // Accès rapides (iPhone) : un raccourci vers chaque type de contenu récent
        let quick = [music.first, (hubs.recentShows ?? series).first, music.dropFirst().first, movies.first].compactMap { $0 }

        return VStack(alignment: .leading, spacing: 26) {
            FilterBar(selection: $filter)
            if filter == .all, compact, !quick.isEmpty { quickTiles(quick) }
            if !heroes.isEmpty {
                HeroCarousel(items: heroes, compact: compact, path: $path)
                    .id(filter)
            }
            if !onDeck.isEmpty { resumeShelf(onDeck) }
            if showMusic { Shelf(title: "Nouveautés musique", items: music, square: true) }
            if showMusic, !genres.isEmpty { genreRow }
            if showMovies { Shelf(title: "Derniers films", items: movies) }
            if filter == .all || filter == .series { Shelf(title: "Séries récentes", items: series) }
            if filter == .all || filter == .anime { Shelf(title: "Animés récents", items: anime) }
            moreLink.padding(.horizontal)
        }
        .padding(.vertical)
    }

    // MARK: Accès rapides

    private func quickTiles(_ items: [MediaItem]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(items) { item in
                Button { open(item) } label: {
                    HStack(spacing: 10) {
                        Cover(path: item.thumb, placeholder: item.isAlbum ? "music.note" : "film", corner: 0)
                            .frame(width: 56, height: 56)
                        Text(item.displayTitle)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 56)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }

    // MARK: Reprendre la lecture

    /// Un toucher reprend la lecture, comme sur le web ; la fiche reste à portée en dessous.
    private func resumeShelf(_ items: [MediaItem]) -> some View {
        VStack(alignment: .leading) {
            Text("Reprendre la lecture").font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Button { presenter.play(item) } label: { PosterCard(item: item, width: 130) }
                                .buttonStyle(.plain)
                                .contextMenu { resumeMenu(item) }
                            if let route = detailRoute(item) {
                                Button(item.isEpisode ? "Voir la série" : "Voir la fiche") { path.append(route) }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.secondaryText)
                                    .buttonStyle(.plain)
                            }
                        }
                        .frame(width: 130)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder private func resumeMenu(_ item: MediaItem) -> some View {
        Button("Reprendre", systemImage: "play.fill") { presenter.play(item) }
        Button("Depuis le début", systemImage: "backward.end.fill") { presenter.play(item, startAt: 0) }
        if let route = detailRoute(item) {
            Button(item.isEpisode ? "Voir la série" : "Voir la fiche", systemImage: "info.circle") { path.append(route) }
        }
        SaveMenuButton(item: item)
    }

    private func detailRoute(_ item: MediaItem) -> AppRoute? {
        if item.isEpisode, let id = item.showId { return .show(id) }
        if item.isMovie { return .movie(item.id) }
        return nil
    }

    // MARK: Mixes par genre

    private var genreRow: some View {
        VStack(alignment: .leading) {
            Text("Mixes par genre").font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(genres.prefix(12).enumerated()), id: \.element.id) { i, g in
                        NavigationLink(value: MusicRoute.genre(g)) { GenreTile(genre: g, color: Theme.tint(index: i)) }
                            .buttonStyle(.plain)
                            .frame(width: 170)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    // MARK: Navigation

    private func open(_ item: MediaItem) {
        if item.isAlbum { path.append(MusicRoute.album(item.id)) }
        else if item.isShow { path.append(AppRoute.show(item.id)) }
        else if item.isMovie { path.append(AppRoute.movie(item.id)) }
        else { presenter.play(item) }
    }

    /// « Continuer la lecture » filtré : un épisode est animé selon sa série (champ `anime`).
    private func matches(_ item: MediaItem) -> Bool {
        switch filter {
        case .all: true
        case .movies: item.isMovie
        case .series: item.isEpisode && !item.isAnime
        case .anime: item.isEpisode && item.isAnime
        case .music: false
        }
    }

    /// Accès au catalogue complet de la catégorie choisie.
    @ViewBuilder private var moreLink: some View {
        switch filter {
        case .movies: catalogLink("Tous les films", kind: .movies)
        case .series: catalogLink("Toutes les séries", kind: .shows)
        case .anime: catalogLink("Tous les animés", kind: .anime)
        case .all, .music: EmptyView()
        }
    }

    private func catalogLink(_ title: String, kind: LibraryView.Kind) -> some View {
        NavigationLink { LibraryView(kind: kind) } label: {
            Label(title, systemImage: "square.grid.2x2").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private func load() async {
        async let h: Hubs = API.shared.get("/api/hubs")
        async let g: GenreList? = try? API.shared.get("/api/music/genres")
        do {
            hubs = try await h
            error = nil
        } catch {
            if hubs == nil { self.error = error.localizedDescription }
        }
        if let list = await g { genres = list.items.sorted { ($0.trackCount ?? 0) > ($1.trackCount ?? 0) } }
    }
}

// MARK: À la une

/// Carrousel « À la une » : reprises et nouveautés, avec lecture, fiche et Ma liste.
private struct HeroCarousel: View {
    let items: [MediaItem]
    let compact: Bool
    @Binding var path: NavigationPath
    @State private var current: String?

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { item in
                        HeroCard(item: item, compact: compact, path: $path)
                            .containerRelativeFrame(.horizontal) { w, _ in max(0, w - 32) }
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $current)
            if items.count > 1 {
                HStack(spacing: 6) {
                    ForEach(items) { item in
                        let active = (current ?? items.first?.id) == item.id
                        Capsule()
                            .fill(active ? Color.white : Color.white.opacity(0.3))
                            .frame(width: active ? 18 : 6, height: 6)
                            .onTapGesture { withAnimation { current = item.id } }
                    }
                }
                .frame(maxWidth: .infinity)
                .animation(.snappy, value: current)
                .accessibilityHidden(true)
            }
        }
    }
}

private struct HeroCard: View {
    let item: MediaItem
    let compact: Bool
    @Binding var path: NavigationPath
    @Environment(PlayerPresenter.self) private var presenter
    @State private var library = MusicLibrary.shared

    private var inProgress: Bool { (item.progressPercent ?? 0) > 0 }
    /// Le bouton principal lance la lecture (épisode, film entamé) : la fiche a son propre bouton.
    private var willPlay: Bool { item.isEpisode || (item.isMovie && inProgress) }

    private var badge: String {
        if inProgress { return item.isEpisode ? "Reprendre · \(episodeCode(item))" : "Reprendre" }
        if item.isShow { return item.isAnime ? "Nouvel animé" : "Nouvelle série" }
        return item.isEpisode ? "Épisode suivant" : "Nouveau film"
    }

    private var meta: String {
        var kind: String?
        if item.isEpisode { kind = item.title }
        else if item.isMovie { kind = item.durationMinutes.flatMap { $0 > 0 ? formatMinutes($0) : nil } }
        else { kind = item.isAnime ? "Animé" : "Série" }
        return [item.year.map(String.init), kind].compactMap { $0 }.joined(separator: " · ")
    }

    private var title: String { item.isEpisode ? (item.grandparentTitle ?? item.displayTitle) : item.displayTitle }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            FillImage(path: compact ? (item.posterPath ?? item.art) : (item.art ?? item.posterPath))
            LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.9)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                Text(badge)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(inProgress ? Color.accentColor : Color.white.opacity(0.2), in: Capsule())
                Text(title).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.7)
                if !meta.isEmpty { Text(meta).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                if let s = item.summary, !s.isEmpty {
                    Text(s).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(compact ? 2 : 3)
                }
                buttons.padding(.top, 4)
            }
            .foregroundStyle(.white)
            .padding(18)
        }
        .frame(height: compact ? 470 : 420)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .contentShape(RoundedRectangle(cornerRadius: 22))
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button(action: primary) {
                Label(inProgress ? "Reprendre" : item.isShow ? "Voir la série" : "Regarder", systemImage: "play.fill")
                    .font(.headline)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
                    .background(.white, in: Capsule())
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
            if willPlay, let route = detailRoute {
                Button { path.append(route) } label: {
                    Image(systemName: "info.circle")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.2), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.isEpisode ? "Voir la série" : "Voir la fiche")
            }
            Button { library.toggleSaved(item) } label: {
                Image(systemName: library.isSaved(item.id) ? "checkmark" : "plus")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.2), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(library.isSaved(item.id) ? "Retirer de Ma liste" : "Ajouter à Ma liste")
        }
    }

    private var detailRoute: AppRoute? {
        if item.isEpisode, let id = item.showId { return .show(id) }
        if item.isMovie { return .movie(item.id) }
        return nil
    }

    private func primary() {
        if item.isShow { path.append(AppRoute.show(item.id)) }
        else if item.isMovie, !inProgress { path.append(AppRoute.movie(item.id)) }
        else { presenter.play(item) }
    }
}

/// « S2 · É5 », ou « É518 » pour une série rangée par arcs (comme le web).
func episodeCode(_ item: MediaItem) -> String {
    guard let s = item.seasonNumber, let e = item.episodeNumber else { return "" }
    return item.arc != nil ? "É\(e)" : "S\(s) · É\(e)"
}

/// Ajouter à Ma liste ou en retirer, pour les menus d'appui long.
struct SaveMenuButton: View {
    let item: MediaItem
    @State private var library = MusicLibrary.shared

    var body: some View {
        if library.isSaved(item.id) {
            Button("Retirer de Ma liste", systemImage: "heart.slash") { library.toggleSaved(item) }
        } else {
            Button("Ajouter à Ma liste", systemImage: "heart") { library.toggleSaved(item) }
        }
    }
}

/// Pastilles de filtre (Tout, Films, Séries, Animés, Musique).
struct FilterBar: View {
    @Binding var selection: HomeView.Filter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(HomeView.Filter.allCases) { f in
                    Button { selection = f } label: {
                        Text(f.rawValue)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(selection == f ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
                            .foregroundStyle(selection == f ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }
}
