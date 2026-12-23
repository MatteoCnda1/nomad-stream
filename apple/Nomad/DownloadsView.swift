import SwiftUI

/// Films, épisodes et musique téléchargés : lisibles sans réseau.
struct DownloadsView: View {
    @Environment(PlayerPresenter.self) private var presenter
    @State private var downloads = DownloadManager.shared

    var body: some View {
        List {
            if downloads.entries.isEmpty {
                ContentUnavailableView("Aucun téléchargement", systemImage: "arrow.down.circle",
                                       description: Text("Télécharge un film ou un épisode depuis sa fiche, ou un album depuis sa page."))
            }
            if !downloads.videos.isEmpty {
                Section("Films et séries") {
                    ForEach(downloads.videos) { e in
                        Button { if e.state == .ready { presenter.play(download: e) } } label: { VideoRow(entry: e) }
                            .buttonStyle(.plain)
                            .swipeActions { Button("Supprimer", role: .destructive) { downloads.remove(e) } }
                            .contextMenu {
                                if e.state == .failed { Button("Réessayer", systemImage: "arrow.clockwise") { downloads.retry(e) } }
                                Button("Supprimer", systemImage: "trash", role: .destructive) { downloads.remove(e) }
                            }
                    }
                }
            }
            if !downloads.tracks.isEmpty {
                Section {
                    let ready = downloads.tracks.filter { $0.state == .ready }.map(\.item)
                    ForEach(Array(downloads.tracks.enumerated()), id: \.element.id) { _, e in
                        TrackRow(track: e.item) {
                            if let i = ready.firstIndex(of: e.item) { MusicPlayer.shared.play(ready, startAt: i, context: .downloads) }
                        }
                        .swipeActions { Button("Supprimer", role: .destructive) { downloads.remove(e) } }
                    }
                } header: {
                    HStack {
                        Text("Musique")
                        Spacer()
                        Button("Tout lire") { MusicPlayer.shared.play(downloads.tracks.filter { $0.state == .ready }.map(\.item), context: .downloads) }
                            .font(.caption)
                    }
                }
            }
            if downloads.usedBytes > 0 || !downloads.entries.isEmpty {
                Section {
                    StorageBar(used: downloads.usedBytes, free: downloads.freeBytes)
                }
            }
        }
        .navigationTitle("Téléchargements")
    }
}

private struct VideoRow: View {
    let entry: DownloadEntry

    var body: some View {
        HStack(spacing: 12) {
            Poster(path: entry.item.posterPath).frame(width: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.item.isEpisode ? (entry.item.grandparentTitle ?? entry.item.displayTitle) : entry.item.displayTitle).bold().lineLimit(1)
                if entry.item.isEpisode { Text(entry.item.subtitle ?? entry.item.displayTitle).font(.caption).lineLimit(1) }
                switch entry.state {
                case .ready:
                    Text([entry.quality, entry.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                case .preparing:
                    ProgressView(value: entry.progress) { Text("Préparation par le serveur").font(.caption) }
                case .downloading:
                    ProgressView(value: entry.progress) { Text("Téléchargement").font(.caption) }
                case .failed:
                    Text(entry.message ?? "Échec").font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if entry.state == .ready { Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint) }
        }
        .contentShape(Rectangle())
    }
}

/// Espace pris par Nomad et place libre sur l'appareil (le web montre le quota du navigateur).
private struct StorageBar: View {
    let used: Int64
    let free: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Nomad : \(format(used))")
                Spacer()
                if let free { Text("\(format(free)) libres").foregroundStyle(Theme.secondaryText) }
            }
            .font(.footnote)
            if let free, used + free > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15))
                        Capsule().fill(Color.accentColor)
                            .frame(width: max(4, geo.size.width * CGFloat(Double(used) / Double(used + free))))
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(.vertical, 4)
    }

    private func format(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
}
