import SwiftUI

/// Écran « Compte », comme celui du web : profil, serveur, Ma liste, lecture, stockage.
struct AccountView: View {
    @Environment(Session.self) private var session
    @State private var library = MusicLibrary.shared
    @State private var downloads = DownloadManager.shared
    @State private var status: ServerStatus?
    @State private var online: Bool?
    @State private var editing: ProfileDraft?
    @State private var cacheCleared = false
    @State private var confirmLogout = false
    @AppStorage("autoNext") private var autoNext = true

    var body: some View {
        List {
            profileSection
            serverSection
            wishlistSection
            if session.requestsEnabled {
                Section {
                    NavigationLink { RequestView() } label: {
                        Label("Demander un film ou une série", systemImage: "plus.circle")
                    }
                } footer: {
                    Text("Un titre qui manque ? Demandez-le : il se télécharge et arrive dans Nomad.")
                }
            }
            Section("Lecture") {
                Toggle(isOn: $autoNext) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Épisode suivant automatique")
                        Text("Lancé à la fin d'un épisode, après un compte à rebours").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            storageSection
            Section("Cet appareil") {
                LabeledContent("Appli", value: appVersion)
                #if os(iOS)
                LabeledContent("CarPlay", value: "Musique : playlists, artistes, téléchargés")
                #endif
            }
            Section {
                Button("Se déconnecter", role: .destructive) { confirmLogout = true }
            }
        }
        .scrollContentBackground(.hidden)
        .background { Theme.background.ignoresSafeArea() }
        .navigationTitle("Compte")
        .task { await loadStatus() }
        .refreshable {
            await loadStatus()
            await session.reloadProfile()
            await library.refresh()
        }
        .sheet(item: $editing) { draft in
            ProfileEditor(draft: draft) { await session.reloadProfile() }
        }
        .confirmationDialog("Se déconnecter de Nomad ?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Se déconnecter", role: .destructive) { Task { await session.logout() } }
        } message: {
            Text("Le code d'accès sera demandé à la prochaine ouverture. Les téléchargements restent sur l'appareil.")
        }
    }

    // MARK: Sections

    @ViewBuilder private var profileSection: some View {
        Section {
            if let p = session.profile {
                HStack(spacing: 14) {
                    ProfileAvatar(name: p.name, color: p.color, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.name).font(.title2.bold())
                        Label(p.plexLinked == true ? "Progression partagée avec Plex" : "Progression propre à ce profil",
                              systemImage: p.plexLinked == true ? "link" : "person")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.vertical, 4)
                Button("Modifier le profil", systemImage: "pencil") { editing = ProfileDraft(p) }
            } else {
                Text("Aucun profil choisi").foregroundStyle(Theme.secondaryText)
            }
            Button(session.profile == nil ? "Choisir un profil" : "Changer de profil", systemImage: "person.2") { session.switchProfile() }
        } footer: {
            Text("Playlists et « Ma liste » sont gardées sur le serveur et retrouvées sur tous vos appareils.")
        }
    }

    private var serverSection: some View {
        Section("Serveur") {
            HStack {
                Label(status?.serverName ?? "Nomad", systemImage: "server.rack").font(.headline)
                Spacer()
                if let online {
                    HStack(spacing: 6) {
                        Circle().fill(online ? Color.green : Color.accentColor).frame(width: 8, height: 8)
                        Text(online ? "En ligne" : "Hors ligne").font(.subheadline)
                    }
                } else {
                    ProgressView()
                }
            }
            LabeledContent("Accès depuis", value: Config.serverURL.host() ?? Config.serverURL.absoluteString)
            if let v = status?.version { LabeledContent("Version de Plex", value: v) }
        }
    }

    private var wishlistSection: some View {
        let items = library.wishlist.map(\.item)
        let count = { (types: [String]) in items.filter { $0.type.map { types.contains($0) } ?? false }.count }
        return Section {
            NavigationLink { WishlistView() } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Ma liste").font(.headline)
                    HStack(spacing: 0) {
                        stat("Films", count(["movie"]))
                        stat("Séries", count(["show", "episode"]))
                        stat("Albums", count(["album", "artist"]))
                        stat("Titres", count(["track"]))
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func stat(_ label: String, _ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(n)").font(.title3.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var storageSection: some View {
        Section {
            NavigationLink { DownloadsView() } label: {
                LabeledContent("Téléchargements") {
                    Text(downloads.entries.isEmpty ? "Aucun" : "\(downloads.entries.count) · \(ByteCountFormatter.string(fromByteCount: downloads.usedBytes, countStyle: .file))")
                }
            }
            Button {
                Artwork.shared.clear()
                URLCache.shared.removeAllCachedResponses()
                cacheCleared = true
            } label: {
                Label(cacheCleared ? "Cache vidé" : "Vider le cache", systemImage: cacheCleared ? "checkmark" : "trash")
            }
            .disabled(cacheCleared)
        } header: {
            Text("Stockage")
        } footer: {
            Text("Le cache garde les affiches et les pochettes déjà vues. Les téléchargements ne sont pas touchés.")
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    private func loadStatus() async {
        do {
            let s: ServerStatus = try await API.shared.get("/api/status")
            status = s
            online = s.status == "online"
        } catch {
            online = false
        }
    }
}

/// Bouton du profil (barre de l'accueil) : ouvre l'écran Compte.
struct ProfileMenu: View {
    @Environment(Session.self) private var session

    var body: some View {
        NavigationLink { AccountView() } label: {
            if let p = session.profile {
                ProfileAvatar(name: p.name, color: p.color, size: 28)
                    .accessibilityLabel("Compte de \(p.name)")
            } else {
                Label("Compte", systemImage: "person.crop.circle")
            }
        }
    }
}
