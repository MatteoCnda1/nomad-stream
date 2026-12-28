import SwiftUI

struct LibraryView: View {
    enum Kind { case movies, shows, anime
        var path: String { self == .movies ? "/api/movies" : "/api/shows" }
        var title: String {
            switch self {
            case .movies: "Films"
            case .shows: "Séries"
            case .anime: "Animés"
            }
        }
        /// Séries et animés séparés (un serveur plus ancien ignore `kind` et renvoie tout).
        var query: [String: String] {
            switch self {
            case .movies: [:]
            case .shows: ["kind": "series"]
            case .anime: ["kind": "anime"]
            }
        }
    }

    let kind: Kind
    /// Sélecteur Films / Séries / Animés en haut de la grille (onglet « Vidéos » de l'iPhone).
    var kindPicker: Binding<Kind>? = nil
    @State private var items: [MediaItem] = []
    @State private var total = Int.max
    @State private var loading = false
    @State private var error: String?
    @State private var sort = "titleSort:asc"

    private let pageSize = 60

    var body: some View {
        ScrollView {
            if let kindPicker {
                Picker("Catégorie", selection: kindPicker) {
                    Text("Films").tag(Kind.movies)
                    Text("Séries").tag(Kind.shows)
                    Text("Animés").tag(Kind.anime)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12)], spacing: 16) {
                ForEach(items) { item in
                    ItemLink(item: item) { PosterCard(item: item) }
                        .contextMenu { SaveMenuButton(item: item) }
                        .onAppear { if item.id == items.last?.id { Task { await loadMore() } } }
                }
            }
            .padding()
            if loading { ProgressView().padding() }
            if let error { ErrorRetry(message: error) { Task { await loadMore() } } }
        }
        .navigationTitle(kind.title)
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Tri", selection: $sort) {
                        Text("Titre").tag("titleSort:asc")
                        Text("Ajout récent").tag("addedAt:desc")
                        Text("Année").tag("year:desc")
                        Text("Meilleures notes").tag("rating:desc")
                    }
                } label: { Label("Tri", systemImage: "arrow.up.arrow.down") }
            }
        }
        .onChange(of: sort) { Task { await reload() } }
        // Tâche à part : vider la liste retire la vue, et SwiftUI annulerait la requête (« annulé »)
        .refreshable { await Task { await reload() }.value }
        .task { if items.isEmpty { await loadMore() } }
    }

    private func reload() async {
        items = []; total = .max
        await loadMore()
    }

    private func loadMore() async {
        guard !loading, items.count < total else { return }
        loading = true; defer { loading = false }
        do {
            let page: Page = try await API.shared.get(kind.path, query: kind.query.merging([
                "offset": "\(items.count)", "limit": "\(pageSize)", "sort": sort,
            ]) { $1 })
            items += page.items.filter { new in !items.contains { $0.id == new.id } }
            total = page.items.isEmpty ? items.count : page.totalSize
            error = nil
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch { self.error = error.localizedDescription }
    }
}
