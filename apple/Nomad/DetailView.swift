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
        .toolbar {
            if let item = detail?.item, let url = DeepLink.webURL(for: item) {
                ToolbarItem { ShareLink(item: url, subject: Text(item.displayTitle)) }
            }
        }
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
        UserDefaults.standard.set(quality, forKey: "download.quality")
        downloads.download(video: detail, audioIndex: detail.defaultAudio?.index, quality: quality)
    }
}

struct ShowView: View {
    let showId: String
    @Environment(PlayerPresenter.self) private var presenter
    @State private var detail: ShowDetail?
    @State private var group: EpisodeGroup?
    @State private var error: String?
    /// Fiche d'un épisode demandée depuis son menu d'appui long.
    @State private var openEpisode: String?
    /// Téléchargements possibles sur ce serveur (version préparée par le serveur).
    @State private var offline = false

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
        ScrollViewReader { proxy in
        List {
            if let detail {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Poster(path: detail.show.art ?? detail.show.thumb, aspect: 16 / 9)
                        Text(detail.show.displayTitle).font(.title.bold())
                        showMeta(detail)
                        if let g = detail.show.genres, !g.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(g, id: \.self) { Text($0).font(.caption).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.card, in: Capsule()) }
                                }
                            }
                        }
                        if let next = upNext(detail) {
                            Button { presenter.play(next.episode, startAt: next.action == .resume ? nil : 0) } label: {
                                Label("\(next.action.rawValue) · \(code(next.episode, arcs: detail.arcs != nil))", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        }
                        WishlistButton(item: detail.show)
                        if let s = detail.show.summary, !s.isEmpty { ExpandableText(text: s).font(.callout) }
                        if let roles = detail.extras?.roles, !roles.isEmpty {
                            (Text("Avec ").foregroundStyle(Theme.secondaryText) + Text(roles.joined(separator: ", "))).font(.subheadline)
                        }
                    }
                }
                let groups = groups(detail)
                if groups.count > 1 {
                    Section {
                        Picker(detail.arcs == nil ? "Saison" : "Arc", selection: $group) {
                            ForEach(groups, id: \.self) { g in Text(g.label).tag(Optional(g.group)) }
                        }
                        .pickerStyle(.menu)
                        .id("episodes")
                        if let range = rangeText(detail) { Text(range).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Section {
                    ForEach(episodes(detail)) { ep in
                        HStack(alignment: .top, spacing: 12) {
                            // Un toucher lance l'épisode, comme sur le web ; sa fiche est dans le menu
                            Button { presenter.play(ep) } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Poster(path: ep.thumb, aspect: 16 / 9).frame(width: 120)
                                        .overlay(alignment: .bottom) {
                                            if let p = ep.progressPercent, p > 0 { ProgressView(value: Double(p), total: 100).tint(.accentColor).padding(4) }
                                        }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(ep.episodeNumber ?? 0). \(ep.displayTitle)").bold().lineLimit(2)
                                        let meta = [ep.durationMinutes.map { "\($0) min" }, ep.watched == true ? "Vu" : nil].compactMap { $0 }
                                        if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                                        if let sum = ep.summary, !sum.isEmpty {
                                            Text(sum).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if offline { EpisodeDownloadButton(episode: ep) }
                        }
                        .contextMenu {
                            Button((ep.progressPercent ?? 0) > 0 ? "Reprendre" : "Lecture", systemImage: "play.fill") { presenter.play(ep) }
                            if (ep.progressPercent ?? 0) > 0 {
                                Button("Depuis le début", systemImage: "backward.end.fill") { presenter.play(ep, startAt: 0) }
                            }
                            Button("Voir la fiche", systemImage: "info.circle") { openEpisode = ep.id }
                        }
                    }
                }
            } else if let error {
                ErrorRetry(message: error) { Task { await load() } }
            } else {
                ProgressView()
            }
        }
        #if DEBUG
        // Capture « arcs » : la liste des épisodes, sous l'en-tête
        .onChange(of: detail != nil) { _, loaded in
            guard loaded, Demo.screen == "arcs" else { return }
            Task { try? await Task.sleep(for: .milliseconds(300)); withAnimation { proxy.scrollTo("episodes", anchor: .top) } }
        }
        #endif
        }
        .navigationTitle(detail?.show.displayTitle ?? "")
        .toolbar {
            if let show = detail?.show, let url = DeepLink.webURL(for: show) {
                ToolbarItem { ShareLink(item: url, subject: Text(show.displayTitle)) }
            }
        }
        .navigationDestination(item: $openEpisode) { id in DetailView(itemId: id) }
        .task { if detail == nil { await load() } }
        .task {
            let caps: TxAvailability? = try? await API.shared.get("/api/tx/available")
            offline = caps?.offline == true
        }
        // Fin de lecture : progression et épisode suivant à jour
        .onChange(of: presenter.request == nil) { _, closed in if closed { Task { await load() } } }
    }

    /// « Animé · 2019 · 50 arcs · 12 · Toei Animation », comme la fiche du web.
    private func showMeta(_ d: ShowDetail) -> some View {
        let seasons = d.seasons.filter { ($0.seasonNumber ?? 0) > 0 }.count
        let count = d.arcs.map { "\($0.count) arc\($0.count > 1 ? "s" : "")" } ?? (seasons > 0 ? "\(seasons) saison\(seasons > 1 ? "s" : "")" : nil)
        return HStack(spacing: 8) {
            Text([d.show.isAnime ? "Animé" : "Série", d.show.year.map(String.init), count].compactMap { $0 }.joined(separator: " · "))
            if let c = d.extras?.contentRating, !c.isEmpty { MetaBadge(text: c) }
            if let studio = d.extras?.studio, !studio.isEmpty { Text("· \(studio)").lineLimit(1) }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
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

/// Téléchargement d'un épisode depuis sa ligne, dans la qualité choisie la dernière fois (comme le web).
struct EpisodeDownloadButton: View {
    let episode: MediaItem
    @State private var downloads = DownloadManager.shared
    @State private var loading = false

    var body: some View {
        Button(action: tap) {
            Group {
                if let e = downloads.status(of: episode.id) {
                    switch e.state {
                    case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                    case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                    case .preparing, .downloading:
                        ProgressView(value: max(0.02, e.progress)).progressViewStyle(.circular).controlSize(.small)
                    }
                } else if loading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.down.circle").foregroundStyle(Theme.secondaryText)
                }
            }
            .font(.title3)
            .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Télécharger \(episode.displayTitle)")
    }

    private func tap() {
        if let e = downloads.status(of: episode.id) {
            if e.state == .failed { downloads.retry(e) }
            return
        }
        loading = true
        Task {
            defer { loading = false }
            guard let d: MediaDetail = try? await API.shared.get("/api/metadata/\(episode.id)") else {
                MusicLibrary.shared.toast = "Téléchargement impossible"
                return
            }
            downloads.download(video: d, audioIndex: d.defaultAudio?.index, quality: UserDefaults.standard.string(forKey: "download.quality") ?? "720p")
        }
    }
}
