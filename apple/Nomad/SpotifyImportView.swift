import SwiftUI

// MARK: Import d'une playlist Spotify (comme l'appli web : components/SpotifyImport.tsx)

/// Lien collé, aperçu (nom, pochette, nombre de titres, combien déjà dans Nomad), puis import.
struct SpotifyImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var library = MusicLibrary.shared
    @State private var link = ""
    @State private var preview: SpotifyPreview?
    @State private var loading = false
    @State private var importing = false
    @State private var error: String?

    /// Lien qui ressemble à une playlist Spotify (le serveur vérifie pour de bon).
    private var looksLikePlaylist: Bool {
        link.range(of: #"playlist[/:][A-Za-z0-9]{22}"#, options: .regularExpression) != nil
            || link.trimmingCharacters(in: .whitespaces).range(of: #"^[A-Za-z0-9]{22}$"#, options: .regularExpression) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://open.spotify.com/playlist/…", text: $link)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                    PasteButton(payloadType: String.self) { strings in
                        if let s = strings.first { link = s }
                    }
                } header: {
                    Text("Lien de la playlist")
                } footer: {
                    Text("Dans Spotify : Partager › Copier le lien de la playlist. Elle doit être publique.")
                }

                if loading {
                    Section { HStack { ProgressView(); Text("Lecture de la playlist…").foregroundStyle(.secondary) } }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                if let p = preview {
                    Section {
                        HStack(spacing: 12) {
                            Cover(path: p.cover, placeholder: "music.note.list").frame(width: 72, height: 72)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.name).font(.headline).lineLimit(2)
                                if let owner = p.owner, !owner.isEmpty { Text(owner).font(.subheadline).foregroundStyle(.secondary) }
                                Text("\(p.readable) titres · \(p.inLibrary) déjà dans Nomad").font(.subheadline)
                            }
                        }
                        if p.missing > 0 {
                            Text(p.canDownload
                                 ? "\(p.missing) \(p.missing > 1 ? "seront téléchargés, puis ajoutés" : "sera téléchargé, puis ajouté") à leur place"
                                 : "\(p.missing) absent\(p.missing > 1 ? "s" : "") de la bibliothèque (téléchargement non configuré)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        if p.truncated {
                            Label("Spotify ne laisse lire que les 100 premiers titres sans compte\(p.total.map { " (la playlist en compte \($0))" } ?? "") : les suivants ne seront pas importés.",
                                  systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                        if let existing = p.existing {
                            Text("Déjà importée : « \(existing.title) » sera mise à jour (titres ajoutés, retirés, ordre). Vos ajouts faits dans Nomad sont gardés.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Importer depuis Spotify")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if importing {
                        ProgressView()
                    } else {
                        Button(preview?.existing != nil ? "Mettre à jour" : "Importer") { Task { await runImport() } }
                            .disabled(preview == nil)
                    }
                }
            }
            // Aperçu dès qu'un lien de playlist est collé
            .task(id: link) {
                preview = nil
                error = nil
                guard looksLikePlaylist else { return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                loading = true
                defer { loading = false }
                do {
                    let p = try await library.previewSpotify(link.trimmingCharacters(in: .whitespacesAndNewlines))
                    if !Task.isCancelled { preview = p }
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 360)
        #endif
    }

    private func runImport() async {
        guard let p = preview else { return }
        importing = true
        error = nil
        do {
            try await library.importSpotify(p.url)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            importing = false
        }
    }
}

// MARK: Avancement d'une playlist importée

/// « 42 / 50 titres, 8 en téléchargement », titres introuvables, « Mettre à jour depuis Spotify ».
/// Tant que des titres sont en téléchargement, l'avancement est relu toutes les 15 s.
struct SpotifySyncSection: View {
    let playlist: Playlist
    @State private var library = MusicLibrary.shared
    @State private var updating = false
    @State private var showLost = false
    @State private var showSources = false
    @State private var jobError: String?

    var body: some View {
        if let sp = playlist.spotify {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.circle.fill").foregroundStyle(.green)
                    Text("\(sp.inLibrary) / \(sp.tracks.count) titres" + (sp.pending > 0 ? ", \(sp.pending) en téléchargement" : ""))
                        .font(.subheadline.weight(.semibold))
                    if sp.pending > 0 { ProgressView().controlSize(.small) }
                    Spacer()
                }
                Text("Mise à jour le \(Date(timeIntervalSince1970: sp.syncedAt / 1000).formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
                if let jobError { Text(jobError).font(.caption).foregroundStyle(.red) }
                if sp.missing > 0 {
                    Text("\(sp.missing) titre\(sp.missing > 1 ? "s" : "") absent\(sp.missing > 1 ? "s" : "") de la bibliothèque : le téléchargement n'est pas configuré sur ce serveur.")
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                }
                if sp.truncated == true {
                    Text("Seuls les 100 premiers titres sont lus sans compte Spotify\(sp.total.map { " (la playlist en compte \($0))" } ?? "").")
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                }
                if let sources = sp.sourcesLabel {
                    DisclosureGroup(isExpanded: $showSources) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(sp.fetched, id: \.sid) { t in
                                HStack {
                                    Text("\(t.title) — \(t.artists.joined(separator: ", "))").lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(t.source ?? "").foregroundStyle(.tertiary)
                                }
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text("Téléchargés : \(sources)").font(.caption.weight(.semibold))
                    }
                }
                if !sp.lost.isEmpty {
                    DisclosureGroup(isExpanded: $showLost) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(sp.lost, id: \.sid) { t in
                                Text("\(t.title) — \(t.artists.joined(separator: ", "))" + (t.status == "failed" ? " (réessayé à la prochaine mise à jour)" : ""))
                                    .font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text("\(sp.lost.count) titre\(sp.lost.count > 1 ? "s" : "") introuvable\(sp.lost.count > 1 ? "s" : "")").font(.caption.weight(.semibold))
                    }
                }
                Button {
                    Task {
                        updating = true
                        defer { updating = false }
                        do { try await library.importSpotify("spotify:playlist:\(sp.id)") }
                        catch { library.toast = error.localizedDescription }
                    }
                } label: {
                    Label("Mettre à jour depuis Spotify", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(updating)
            }
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16)
            .task(id: "\(playlist.id)-\(sp.pending)") {
                guard sp.pending > 0 else { jobError = nil; return }
                while !Task.isCancelled {
                    jobError = await library.spotifyProgress(playlist.id)
                    try? await Task.sleep(for: .seconds(15))
                }
            }
        }
    }
}
