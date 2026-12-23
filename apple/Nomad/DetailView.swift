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
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.displayTitle).font(.title.bold())
                        if let t = detail.tagline, !t.isEmpty { Text(t).font(.subheadline).italic().foregroundStyle(Theme.secondaryText) }
                    }
                    HStack(spacing: 10) {
                        if let s = item.subtitle { Text(s) }
                        if let d = item.durationMinutes, d > 0 { Text(formatMinutes(d)) }
                        if let c = detail.contentRating, !c.isEmpty { MetaBadge(text: c) }
                        if let r = detail.resolutionLabel { MetaBadge(text: r) }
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
                            if let p = item.progressPercent {
                                HStack(spacing: 10) {
                                    ProgressView(value: Double(p), total: 100)
                                    if let d = item.duration, let o = item.viewOffset, d > o {
                                        Text("\(max(1, (d - o) / 60000)) min restantes").font(.caption).foregroundStyle(Theme.secondaryText).fixedSize()
                                    }
                                }
                            }
                            Button { presenter.play(item, startAt: 0) } label: {
                                Label("Depuis le début", systemImage: "backward.end.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        WishlistButton(item: item)
                        DownloadVideoButton(detail: detail)
                    }
                    if let s = item.summary, !s.isEmpty { ExpandableText(text: s) }
                    if !detail.directors.isEmpty { credit(detail.directors.count > 1 ? "Réalisation" : "Réalisé par", detail.directors) }
                    if !detail.roles.isEmpty { credit("Avec", detail.roles) }
                    TechInfo(detail: detail)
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

    private func credit(_ title: String, _ names: [String]) -> some View {
        (Text(title + " ").foregroundStyle(Theme.secondaryText) + Text(names.joined(separator: ", ")))
            .font(.subheadline)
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
    @Environment(PlayerPresenter.self) private var presenter
    @State private var detail: ShowDetail?
    @State private var group: EpisodeGroup?
    @State private var error: String?

    /// Épisodes rangés par arc (One Piece) ou par saison.
    enum EpisodeGroup: Hashable {
        case arc(Int)
        case season(Int)
    }

    struct GroupOption: Hashable {
        let group: EpisodeGroup
        let label: String
    }

    var body: some View {
        List {
            if let detail {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Poster(path: detail.show.art ?? detail.show.thumb, aspect: 16 / 9)
                        let meta = [detail.show.isAnime ? "Animé" : "Série", detail.show.year.map(String.init),
                                    detail.show.genres?.prefix(2).joined(separator: ", ")]
                            .compactMap { $0 }.filter { !$0.isEmpty }
                        Text(meta.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                        if let next = upNext(detail) {
                            Button { presenter.play(next.episode, startAt: next.action == .resume ? nil : 0) } label: {
                                Label("\(next.action.rawValue) · \(code(next.episode, arcs: detail.arcs != nil))", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        }
                        WishlistButton(item: detail.show)
                        if let s = detail.show.summary, !s.isEmpty { Text(s).font(.callout) }
                    }
                }
                let groups = groups(detail)
                if groups.count > 1 {
                    Section {
                        Picker(detail.arcs == nil ? "Saison" : "Arc", selection: $group) {
                            ForEach(groups, id: \.self) { g in Text(g.label).tag(Optional(g.group)) }
                        }
                        .pickerStyle(.menu)
                        if let range = rangeText(detail) { Text(range).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Section {
                    ForEach(episodes(detail)) { ep in
                        ItemLink(item: ep) {
                            HStack {
                                Poster(path: ep.thumb, aspect: 16 / 9).frame(width: 120)
                                VStack(alignment: .leading) {
                                    Text("\(ep.episodeNumber ?? 0). \(ep.displayTitle)").bold()
                                    let meta = [ep.durationMinutes.map { "\($0) min" }, ep.watched == true ? "Vu" : nil].compactMap { $0 }
                                    if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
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
        // Fin de lecture : progression et épisode suivant à jour
        .onChange(of: presenter.request == nil) { _, closed in if closed { Task { await load() } } }
    }

    /// Arcs d'abord (« Arc 1 · Romance Dawn (3) »), puis les saisons qui gardent des épisodes hors arc
    /// (épisodes spéciaux, saison parasite) ; sans arcs, les saisons comme avant.
    private func groups(_ d: ShowDetail) -> [GroupOption] {
        var list = (d.arcs ?? []).map { a in
            GroupOption(group: .arc(a.number), label: "Arc \(a.number) · \(a.title) (\(a.episodeCount))")
        }
        for s in d.seasons {
            let n = s.seasonNumber ?? 0
            guard d.episodes.contains(where: { $0.arc == nil && $0.seasonNumber == n }) else { continue }
            list.append(GroupOption(group: .season(n), label: s.title ?? "Saison \(n)"))
        }
        return list
    }

    private func episodes(_ d: ShowDetail) -> [MediaItem] {
        switch group {
        case .arc(let n): d.episodes.filter { $0.arc?.number == n }
        case .season(let n): d.episodes.filter { $0.arc == nil && $0.seasonNumber == n }
        case nil: d.episodes
        }
    }

    private func groupOf(_ ep: MediaItem) -> EpisodeGroup {
        if let arc = ep.arc { return .arc(arc.number) }
        return .season(ep.seasonNumber ?? 0)
    }

    /// Épisodes 1 à 3, ou « à partir de » pour l'arc en cours.
    private func rangeText(_ d: ShowDetail) -> String? {
        guard case .arc(let n) = group, let arc = d.arcs?.first(where: { $0.number == n }) else { return nil }
        if let to = arc.to { return "Épisodes \(arc.from) à \(to)" }
        return "À partir de l'épisode \(arc.from) · arc en cours"
    }

    enum UpNextAction: String { case resume = "Reprendre", play = "Regarder", replay = "Revoir" }

    /// Épisode à lancer, comme `pickUpNext` de l'appli web : le dernier regardé s'il est entamé,
    /// sinon le premier non vu après lui (ou de la série), sinon on revoit ; épisodes spéciaux à part.
    private func upNext(_ d: ShowDetail) -> (episode: MediaItem, action: UpNextAction)? {
        let episodes = d.episodes
        guard !episodes.isEmpty else { return nil }
        let regular = episodes.filter { $0.seasonNumber != 0 }
        let pool = regular.isEmpty ? episodes : regular
        let started: (MediaItem) -> Bool = { ($0.progressPercent ?? 0) > 0 }
        var latest: MediaItem?
        for ep in episodes where ep.watched == true || started(ep) {
            if latest == nil || (ep.lastViewedAt ?? 0) >= (latest?.lastViewedAt ?? 0) { latest = ep }
        }
        guard let latest else { return (pool[0], .play) }
        if started(latest) { return (latest, .resume) }
        let after = pool.firstIndex { $0.id == latest.id }.map { Array(pool[($0 + 1)...]) } ?? []
        if let next = after.first(where: { $0.watched != true }) ?? pool.first(where: { $0.watched != true }) {
            return (next, started(next) ? .resume : .play)
        }
        return (after.first ?? pool[0], .replay)
    }

    /// « É518 » pour une série rangée par arcs (numéros absolus), « S2 · É5 » sinon.
    private func code(_ ep: MediaItem, arcs: Bool) -> String {
        let e = ep.episodeNumber ?? 0
        if arcs && ep.arc != nil { return "É\(e)" }
        return "S\(ep.seasonNumber ?? 0) · É\(e)"
    }

    private func load() async {
        do {
            let d: ShowDetail = try await API.shared.get("/api/shows/\(showId)")
            detail = d
            if group == nil || !groups(d).contains(where: { $0.group == group }) {
                group = upNext(d).map { groupOf($0.episode) } ?? groups(d).first?.group
            }
            error = nil
        } catch { if detail == nil { self.error = error.localizedDescription } }
    }
}

/// « 2 h 15 » plutôt que « 135 min ».
func formatMinutes(_ m: Int) -> String {
    m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(String(format: "%02d", m % 60))"
}

/// Classification ou définition, encadrée comme sur le web.
struct MetaBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.6)))
    }
}

/// Résumé replié sur quatre lignes, « Plus » pour tout lire.
struct ExpandableText: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text).lineLimit(expanded ? nil : 4)
            if !expanded, text.count > 220 {
                Button("Plus") { withAnimation { expanded = true } }
                    .font(.subheadline.weight(.semibold))
            }
        }
    }
}

/// Infos techniques repliables : fichier, pistes audio et sous-titres.
private struct TechInfo: View {
    let detail: MediaDetail

    var body: some View {
        DisclosureGroup("Infos techniques") {
            VStack(alignment: .leading, spacing: 6) {
                row("Fichier", [detail.container?.uppercased(), detail.resolutionLabel].compactMap { $0 }.joined(separator: " · "))
                row("Vidéo", detail.videoCodec?.uppercased())
                row("Son", detail.audioCodec?.uppercased())
                row("Débit", detail.bitrate.map { String(format: "%.1f Mb/s", Double($0) / 1000) })
                row("Audio", detail.audioStreams.map(\.label).joined(separator: ", "))
                row("Sous-titres", detail.subtitleStreams.map(\.label).joined(separator: ", "))
            }
            .padding(.top, 6)
        }
        .font(.subheadline)
        .tint(.secondary)
    }

    @ViewBuilder private func row(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(title).foregroundStyle(Theme.secondaryText).frame(width: 90, alignment: .leading)
                Text(value)
            }
        }
    }
}
