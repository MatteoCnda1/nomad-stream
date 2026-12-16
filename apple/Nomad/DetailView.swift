import SwiftUI

/// Fiche d'un film ou d'un épisode. La lecture arrive en phase 2.
struct DetailView: View {
    let itemId: String
    @State private var item: MediaItem?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let item {
                VStack(alignment: .leading, spacing: 16) {
                    Poster(path: item.art ?? item.thumb, aspect: 16 / 9)
                    Text(item.displayTitle).font(.title.bold())
                    HStack(spacing: 12) {
                        if let s = item.subtitle { Text(s) }
                        if let d = item.durationMinutes, d > 0 { Text("\(d) min") }
                        if let r = item.rating { Label(String(format: "%.1f", r), systemImage: "star.fill") }
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                    if let g = item.genres, !g.isEmpty { Text(g.joined(separator: " · ")).font(.caption) }
                    Button {} label: {
                        Label((item.progressPercent ?? 0) > 0 ? "Reprendre" : "Lecture", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(true)
                    Text("Lecture disponible dans une prochaine version.").font(.caption).foregroundStyle(.secondary)
                    if let s = item.summary, !s.isEmpty { Text(s) }
                }
                .padding()
                .frame(maxWidth: 800)
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .navigationTitle(item?.displayTitle ?? "")
        .task { if item == nil { await load() } }
    }

    private func load() async {
        do { item = try await API.shared.get("/api/metadata/\(itemId)"); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

struct ShowView: View {
    let showId: String
    @State private var detail: ShowDetail?
    @State private var season: Int?
    @State private var error: String?

    var body: some View {
        List {
            if let detail {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Poster(path: detail.show.art ?? detail.show.thumb, aspect: 16 / 9)
                        if let s = detail.show.summary, !s.isEmpty { Text(s).font(.callout) }
                    }
                }
                Picker("Saison", selection: $season) {
                    ForEach(detail.seasons) { s in Text(s.title ?? "Saison \(s.seasonNumber ?? 0)").tag(s.seasonNumber) }
                }
                Section {
                    ForEach(detail.episodes.filter { $0.seasonNumber == season }) { ep in
                        ItemLink(item: ep) {
                            HStack {
                                Poster(path: ep.thumb, aspect: 16 / 9).frame(width: 120)
                                VStack(alignment: .leading) {
                                    Text("\(ep.episodeNumber ?? 0). \(ep.displayTitle)").bold()
                                    if let d = ep.durationMinutes { Text("\(d) min").font(.caption).foregroundStyle(.secondary) }
                                    if let p = ep.progressPercent, p > 0 { ProgressView(value: Double(p), total: 100) }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                    }
                }
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(detail?.show.displayTitle ?? "")
        .task { if detail == nil { await load() } }
    }

    private func load() async {
        do {
            let d: ShowDetail = try await API.shared.get("/api/shows/\(showId)")
            detail = d
            season = d.episodes.first(where: { ($0.progressPercent ?? 0) > 0 })?.seasonNumber ?? d.seasons.first?.seasonNumber
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
