import SwiftUI

struct HomeView: View {
    @State private var hubs: Hubs?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let hubs {
                VStack(alignment: .leading, spacing: 24) {
                    Shelf(title: "Reprendre la lecture", items: hubs.onDeck ?? [])
                    Shelf(title: "Films ajoutés", items: hubs.recentMovies ?? [])
                    Shelf(title: "Séries récentes", items: hubs.recentShows ?? [])
                    Shelf(title: "Musique ajoutée", items: hubs.recentMusic ?? [], square: true)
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

    private func load() async {
        do { hubs = try await API.shared.get("/api/hubs"); error = nil }
        catch { self.error = error.localizedDescription }
    }
}
