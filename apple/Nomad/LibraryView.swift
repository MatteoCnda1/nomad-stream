import SwiftUI

struct LibraryView: View {
    enum Kind { case movies, shows
        var path: String { self == .movies ? "/api/movies" : "/api/shows" }
        var title: String { self == .movies ? "Films" : "Séries" }
    }

    let kind: Kind
    @State private var items: [MediaItem] = []
    @State private var total = Int.max
    @State private var loading = false
    @State private var error: String?
    @State private var sort = "titleSort:asc"

    private let pageSize = 60

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12)], spacing: 16) {
                ForEach(items) { item in
                    ItemLink(item: item) { PosterCard(item: item) }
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
                Picker("Tri", selection: $sort) {
                    Text("Titre").tag("titleSort:asc")
                    Text("Ajout récent").tag("addedAt:desc")
                    Text("Année").tag("year:desc")
                }
            }
        }
        .onChange(of: sort) { Task { await reload() } }
        .refreshable { await reload() }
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
            let page: Page = try await API.shared.get(kind.path, query: [
                "offset": "\(items.count)", "limit": "\(pageSize)", "sort": sort,
            ])
            items += page.items.filter { new in !items.contains { $0.id == new.id } }
            total = page.items.isEmpty ? items.count : page.totalSize
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
