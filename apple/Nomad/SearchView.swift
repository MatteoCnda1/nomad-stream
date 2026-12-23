import SwiftUI

struct SearchView: View {
    @Environment(Session.self) private var session
    @State private var query = ""
    @State private var result: SearchResult?
    @State private var error: String?
    @State private var genres: [MusicGenre] = []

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
                }
                section("Artistes", result.artists)
                if !result.tracks.isEmpty {
                    Section("Titres") {
                        ForEach(Array(result.tracks.prefix(8).enumerated()), id: \.element.id) { i, t in
                            TrackRow(track: t) {
                                MusicPlayer.shared.play(result.tracks, startAt: i, context: PlayContext(kind: .search, ref: query, title: "Recherche « \(query) »"))
                            }
                            .listRowInsets(EdgeInsets())
                        }
                    }
                }
                section("Albums", result.albums)
                section("Films", result.movies)
                section("Séries", result.shows)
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

    @ViewBuilder
    private func section(_ title: String, _ items: [MediaItem]) -> some View {
        if !items.isEmpty {
            Section(title) {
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
