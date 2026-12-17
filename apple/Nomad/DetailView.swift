import SwiftUI

/// Fiche d'un film ou d'un épisode : lecture, reprise, téléchargement.
struct DetailView: View {
    let itemId: String
    @Environment(PlayerPresenter.self) private var presenter
    @State private var detail: MediaDetail?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let detail {
                let item = detail.item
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

                    if detail.missing == true {
                        Label("Le fichier de ce titre n'est plus sur le disque du serveur.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.yellow)
                    } else {
                        let resume = (item.viewOffset ?? 0) > 5000
                        Button { presenter.play(item) } label: {
                            Label(resume ? "Reprendre" : "Lecture", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        if resume {
                            if let p = item.progressPercent { ProgressView(value: Double(p), total: 100) }
                            Button { presenter.play(item, startAt: 0) } label: {
                                Label("Depuis le début", systemImage: "backward.end.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        DownloadVideoButton(detail: detail)
                    }
                    if let s = item.summary, !s.isEmpty { Text(s) }
                    if !detail.audioStreams.isEmpty {
                        Text("Audio : " + detail.audioStreams.map(\.label).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if !detail.subtitleStreams.isEmpty {
                        Text("Sous-titres : " + detail.subtitleStreams.map(\.label).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: 800)
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .navigationTitle(detail?.item.displayTitle ?? "")
        .task { await load() }
        // Fin de lecture : la position de reprise a changé
        .onChange(of: presenter.request == nil) { _, closed in if closed { Task { await load() } } }
    }

    private func load() async {
        do { detail = try await API.shared.get("/api/metadata/\(itemId)"); error = nil }
        catch { if detail == nil { self.error = error.localizedDescription } }
    }
}

struct DownloadVideoButton: View {
    let detail: MediaDetail
    @State private var downloads = DownloadManager.shared
    @State private var offline: Bool?

    var body: some View {
        Group {
            if let e = downloads.status(of: detail.item.id) {
                HStack {
                    switch e.state {
                    case .ready: Label("Téléchargé", systemImage: "checkmark.circle.fill")
                    case .preparing: Label("Préparation par le serveur… \(Int(e.progress * 100)) %", systemImage: "gearshape.2")
                    case .downloading: Label("Téléchargement… \(Int(e.progress * 100)) %", systemImage: "arrow.down.circle")
                    case .failed: Label(e.message ?? "Échec", systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    }
                    Spacer()
                    if e.state == .failed { Button("Réessayer") { downloads.retry(e) } }
                    Button(role: .destructive) { downloads.remove(e) } label: { Image(systemName: "trash") }
                }
                .font(.callout)
            } else if offline == true {
                Menu {
                    Button("Haute qualité · 720p (≈ 1,2 Go/h)") { start("720p") }
                    Button("Économie · 480p (≈ 0,5 Go/h)") { start("480p") }
                } label: {
                    Label("Télécharger", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .task {
            let caps: TxAvailability? = try? await API.shared.get("/api/tx/available")
            offline = caps?.offline == true
        }
    }

    private func start(_ quality: String) {
        downloads.download(video: detail, audioIndex: detail.defaultAudio?.index, quality: quality)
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
