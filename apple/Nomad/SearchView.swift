import SwiftUI

struct SearchView: View {
    @State private var query = ""
    @State private var result: SearchResult?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if let result {
                if result.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
                section("Films", result.movies)
                section("Séries", result.shows)
                section("Artistes", result.artists)
                section("Albums", result.albums)
                if !result.tracks.isEmpty {
                    Section("Titres") {
                        ForEach(Array(result.tracks.enumerated()), id: \.element.id) { i, t in
                            TrackRow(track: t, showArtist: true) { MusicPlayer.shared.play(result.tracks, startAt: i, title: "Recherche") }
                        }
                    }
                }
            }
        }
        .navigationTitle("Recherche")
        .searchable(text: $query, prompt: "Films, séries, musique…")
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { result = nil; return }
            try? await Task.sleep(for: .milliseconds(300)) // anti-rebond
            guard !Task.isCancelled else { return }
            do { result = try await API.shared.get("/api/search", query: ["q": q]); error = nil }
            catch is CancellationError {}
            catch let e as URLError where e.code == .cancelled {}
            catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [MediaItem]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    ItemLink(item: item) {
                        HStack {
                            Poster(path: item.posterPath, aspect: item.isArtist || item.isAlbum ? 1 : 2 / 3, placeholder: item.isArtist ? "music.mic" : item.isAlbum ? "square.stack" : "film").frame(width: 50)
                            VStack(alignment: .leading) {
                                Text(item.displayTitle).bold()
                                if let s = item.subtitle { Text(s).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                }
            }
        }
    }
}
