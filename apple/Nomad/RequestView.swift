import SwiftUI

/// Page « Demander », comme sur le web (PR #121) : un film ou une série absent de Plex se cherche
/// (TMDB, par Seerr côté serveur) et se demande ; Radarr ou Sonarr le télécharge aussitôt.
struct RequestView: View {
    @Environment(Session.self) private var session
    var initialQuery = ""
    @State private var query = ""
    @State private var results: [RequestResult]?
    @State private var loading = false
    @State private var error: String?
    @State private var selected: RequestResult?
    /// Fiche Nomad à ouvrir une fois la feuille fermée (« Ouvrir dans Nomad »).
    @State private var open: AppRoute?
    @State private var openMovie: String?

    private var q: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            if q.isEmpty {
                ContentUnavailableView {
                    Label("Que voulez-vous ajouter ?", systemImage: "plus.circle")
                } description: {
                    Text("Cherchez parmi tous les films et séries. Ceux déjà dans la bibliothèque sont marqués « Disponible ».")
                }
                .padding(.top, 60)
            } else if let error {
                ContentUnavailableView("Recherche indisponible", systemImage: "exclamationmark.triangle", description: Text(error))
                    .padding(.top, 60)
            } else if let results, results.isEmpty, !loading {
                ContentUnavailableView("Aucun film ni série pour « \(q) »", systemImage: "magnifyingglass")
                    .padding(.top, 60)
            } else if let results {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12)], spacing: 16) {
                    ForEach(results) { r in
                        Button { selected = r } label: { RequestCard(result: r) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .opacity(loading ? 0.6 : 1)
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Demander")
        .searchable(text: $query, prompt: "Titre d'un film ou d'une série…")
        .task(id: q) { await search() }
        .onAppear {
            if query.isEmpty { query = initialQuery }
            #if DEBUG
            if query.isEmpty, Demo.screen?.hasPrefix("request") == true { query = "dune" }
            #endif
            // Arrivé sur la page : l'annonce n'a plus lieu d'être
            if session.showsRequestNews { session.markRequestNewsSeen() }
        }
        .sheet(item: $selected) { r in
            RequestSheet(result: r) { status in
                update(r, status)
            } openInNomad: { plexId in
                selected = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    if r.isShow { open = .show(plexId) } else { openMovie = plexId }
                }
            }
        }
        .navigationDestination(item: $open) { route in
            switch route {
            case .show(let id): ShowView(showId: id)
            default: EmptyView()
            }
        }
        .navigationDestination(item: $openMovie) { id in DetailView(itemId: id) }
    }

    private func search() async {
        guard !q.isEmpty else { results = nil; error = nil; return }
        try? await Task.sleep(for: .milliseconds(350)) // anti-rebond
        guard !Task.isCancelled else { return }
        loading = true
        defer { loading = false }
        do {
            let r: RequestSearch = try await API.shared.get("/api/request/search", query: ["q": q, "page": "1"])
            guard !Task.isCancelled else { return }
            results = r.results
            error = nil
            #if DEBUG
            if Demo.screen == "requestshow", selected == nil { selected = r.results.first(where: { $0.isShow && $0.status == .partial }) ?? r.results.first(where: \.isShow) }
            #endif
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func update(_ r: RequestResult, _ status: RequestStatus) {
        guard let i = results?.firstIndex(where: { $0.id == r.id }) else { return }
        results?[i].status = status
    }
}

/// Affiche, état et titre d'un résultat.
private struct RequestCard: View {
    let result: RequestResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Poster(path: result.poster, placeholder: result.isShow ? "tv" : "film")
                .overlay(alignment: .topLeading) { RequestBadge(status: result.status).padding(6) }
            Text(result.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(meta(result)).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private func meta(_ r: RequestResult) -> String {
    [r.isShow ? "Série" : "Film", r.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
}

struct RequestBadge: View {
    let status: RequestStatus

    var body: some View {
        HStack(spacing: 3) {
            if status == .available { Image(systemName: "checkmark") }
            if status == .pending || status == .processing { Image(systemName: "clock") }
            Text(status.label)
        }
        .font(.caption2.weight(.bold))
        .padding(.horizontal, 8)
        .frame(height: 22)
        .foregroundStyle(foreground)
        .background(background, in: Capsule())
    }

    private var background: Color {
        switch status {
        case .none: .white.opacity(0.9)
        case .pending: .yellow
        case .processing: .blue
        case .partial: .green.opacity(0.85)
        case .available: .green
        case .blocked: .gray
        }
    }

    private var foreground: Color { status == .none || status == .pending ? .black : .white }
}

/// Feuille d'un résultat : film à demander, ou saisons à cocher (aucune cochée d'office, sauf une
/// série d'une seule saison : One Piece en compte plus de 20, les téléchargements se choisissent).
private struct RequestSheet: View {
    @Environment(\.dismiss) private var dismiss
    let result: RequestResult
    let onRequested: (RequestStatus) -> Void
    let openInNomad: (String) -> Void
    @State private var status: RequestStatus
    @State private var show: RequestShow?
    @State private var loadError: String?
    @State private var chosen: Set<Int> = []
    @State private var sending = false
    @State private var error: String?
    @State private var done: String?

    init(result: RequestResult, onRequested: @escaping (RequestStatus) -> Void, openInNomad: @escaping (String) -> Void) {
        self.result = result
        self.onRequested = onRequested
        self.openInNomad = openInNomad
        _status = State(initialValue: result.status)
    }

    private var openSeasons: [RequestSeason] { show?.seasons.filter { $0.status == .none } ?? [] }
    private var plexId: String? { show?.plexId ?? result.plexId }
    private var canRequest: Bool { result.isShow ? !openSeasons.isEmpty : status == .none }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        Poster(path: result.poster, placeholder: result.isShow ? "tv" : "film").frame(width: 92)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(result.title).font(.title3.bold())
                            Text(meta(result)).font(.subheadline).foregroundStyle(Theme.secondaryText)
                            RequestBadge(status: status)
                        }
                    }
                    if let o = result.overview, !o.isEmpty {
                        Text(o).font(.subheadline).foregroundStyle(Theme.secondaryText).lineLimit(6)
                    }
                }
                if result.isShow { seasons }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                if let done { Section { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.green) } }
            }
            .safeAreaInset(edge: .bottom) { actions }
            .navigationTitle(result.isShow ? "Série" : "Film")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
        .task { if result.isShow { await loadShow() } }
    }

    @ViewBuilder private var seasons: some View {
        Section {
            if let loadError {
                Text(loadError).foregroundStyle(.red)
            } else if let show {
                if show.seasons.isEmpty { Text("Aucune saison annoncée pour l'instant.").foregroundStyle(Theme.secondaryText) }
                ForEach(show.seasons) { s in seasonRow(s) }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        } header: {
            HStack {
                Text("Saisons")
                Spacer()
                if openSeasons.count > 1 {
                    Button(chosen.count == openSeasons.count ? "Tout désélectionner" : "Tout sélectionner") {
                        chosen = chosen.count == openSeasons.count ? [] : Set(openSeasons.map(\.number))
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                }
            }
        }
    }

    private func seasonRow(_ s: RequestSeason) -> some View {
        let open = s.status == .none
        return Button {
            guard open else { return }
            if chosen.contains(s.number) { chosen.remove(s.number) } else { chosen.insert(s.number) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: open ? (chosen.contains(s.number) ? "checkmark.circle.fill" : "circle") : "checkmark.circle")
                    .font(.title3)
                    .foregroundStyle(open ? (chosen.contains(s.number) ? Color.accentColor : Theme.secondaryText) : Theme.secondaryText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).foregroundStyle(.primary)
                    Text([s.episodes.map { "\($0) épisode\($0 > 1 ? "s" : "")" }, s.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                if !open { RequestBadge(status: s.status) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(open ? 1 : 0.8)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let plexId, status == .available || status == .partial {
                Button { openInNomad(plexId) } label: {
                    Label("Ouvrir dans Nomad", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            if canRequest {
                Button { Task { await submit() } } label: {
                    HStack {
                        if sending { ProgressView() } else { Image(systemName: "plus") }
                        Text(result.isShow
                             ? (chosen.isEmpty ? "Choisissez des saisons" : "Demander \(chosen.count) saison\(chosen.count > 1 ? "s" : "")")
                             : "Demander ce film")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(sending || (result.isShow && chosen.isEmpty))
            } else if !(result.isShow && show == nil && loadError == nil) {
                Text(status == .available ? "Déjà dans la bibliothèque." :
                        status == .blocked ? "Ce titre ne peut pas être demandé." :
                        result.isShow ? "Toutes les saisons sont déjà disponibles ou demandées." :
                        "Déjà demandé : il arrivera dans Nomad une fois téléchargé.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(16)
        .background(.bar)
    }

    private func loadShow() async {
        do {
            let s: RequestShow = try await API.shared.get("/api/request/show/\(result.tmdbId)")
            show = s
            let open = s.seasons.filter { $0.status == .none }
            if s.seasons.count == 1, let only = open.first { chosen = [only.number] }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func submit() async {
        sending = true
        error = nil
        defer { sending = false }
        do {
            let seasons = result.isShow ? chosen.sorted() : nil
            let res: RequestSent = try await API.shared.post("/api/request", json: RequestBody(type: result.type, tmdbId: result.tmdbId, seasons: seasons))
            let message = res.status == .pending ? "Demande envoyée : \(result.title)" : "Téléchargement lancé : \(result.title)"
            done = message
            MusicLibrary.shared.toast = message
            if var s = show, let sent = res.seasons {
                let set = Set(sent)
                for i in s.seasons.indices where set.contains(s.seasons[i].number) { s.seasons[i].status = res.status }
                show = s
                chosen = []
                // La série reste « en partie disponible » si elle l'était déjà
                if status != .partial && status != .available { status = res.status }
            } else {
                status = res.status
            }
            onRequested(status)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Annonce unique de la page « Demander » (PR #122) : une fois par profil, web et Apple confondus.
struct RequestNewsSheet: View {
    @Environment(Session.self) private var session
    let onTry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "plus.circle.fill").font(.system(size: 44)).foregroundStyle(Color.accentColor)
            Text("Nouveau : demandez les films et séries qui manquent").font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                point(1, "Cherchez un titre absent de Nomad.")
                point(2, "Demandez-le. Pour une série, cochez les saisons voulues.")
                point(3, "Le téléchargement part tout seul : « En cours », puis le titre arrive dans Nomad.")
                point(4, "Un titre déjà là est marqué « Disponible ».")
            }
            Text("Sur iPhone : depuis la Recherche, « Pas dans la bibliothèque ? Demander ».")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                Button { session.markRequestNewsSeen() } label: { Text("Compris").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                Button {
                    session.markRequestNewsSeen()
                    onTry()
                } label: { Text("Essayer").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(24)
        .presentationDetents([.large])
        .onDisappear { if session.showsRequestNews { session.markRequestNewsSeen() } }
    }

    private func point(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.subheadline.bold())
                .frame(width: 24, height: 24)
                .background(Theme.elevated, in: Circle())
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
