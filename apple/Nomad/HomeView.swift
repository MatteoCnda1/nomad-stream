import SwiftUI

struct HomeView: View {
    /// Filtre de l'accueil, comme sur l'appli web.
    enum Filter: String, CaseIterable, Identifiable {
        case all = "Tout", movies = "Films", series = "Séries", anime = "Animés", music = "Musique"
        var id: Self { self }
    }

    @State private var hubs: Hubs?
    @State private var error: String?
    @State private var filter: Filter = .all

    var body: some View {
        ScrollView {
            if let hubs {
                VStack(alignment: .leading, spacing: 24) {
                    FilterBar(selection: $filter)
                    let onDeck = (hubs.onDeck ?? []).filter(matches)
                    let series = hubs.recentSeries ?? hubs.recentShows ?? []
                    let anime = hubs.recentAnime ?? []
                    Shelf(title: "Reprendre la lecture", items: onDeck)
                    if filter == .all || filter == .movies { Shelf(title: "Films ajoutés", items: hubs.recentMovies ?? []) }
                    if filter == .all || filter == .series { Shelf(title: "Séries récentes", items: series) }
                    if filter == .all || filter == .anime { Shelf(title: "Animés récents", items: anime) }
                    if filter == .all || filter == .music { Shelf(title: "Musique ajoutée", items: hubs.recentMusic ?? [], square: true) }
                    moreLink.padding(.horizontal)
                }
                .padding(.vertical)
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .navigationTitle("Nomad")
        .toolbar {
            ToolbarItem {
                NavigationLink { DownloadsView() } label: { Label("Téléchargements", systemImage: "arrow.down.circle") }
            }
            ToolbarItem { ProfileMenu() }
        }
        .refreshable { await load() }
        .task { if hubs == nil { await load() } }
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
        do { hubs = try await API.shared.get("/api/hubs"); error = nil }
        catch { self.error = error.localizedDescription }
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
