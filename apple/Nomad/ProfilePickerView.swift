import SwiftUI

/// « Qui regarde ? », avec la gestion des profils comme sur le web : créer, renommer, changer de
/// couleur, progression partagée avec Plex, supprimer.
struct ProfilePickerView: View {
    @Environment(Session.self) private var session
    @State private var profiles: [Profile] = []
    @State private var error: String?
    @State private var managing = false
    @State private var editing: ProfileDraft?

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 8) {
                    Text(managing ? "Gérer les profils" : "Qui regarde ?").font(.largeTitle.bold())
                    Text("Chaque profil a ses playlists, sa liste et sa progression, sur tous les appareils.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                if let error { Text(error).foregroundStyle(.red) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 24)], spacing: 24) {
                    ForEach(profiles) { p in
                        Button {
                            if managing { editing = ProfileDraft(p) } else { session.choose(p) }
                        } label: {
                            VStack(spacing: 8) {
                                ProfileAvatar(name: p.name, color: p.color, size: 110)
                                    .overlay {
                                        if managing {
                                            RoundedRectangle(cornerRadius: 22).fill(.black.opacity(0.45))
                                            Image(systemName: "pencil").font(.title.bold()).foregroundStyle(.white)
                                        }
                                    }
                                Text(p.name).foregroundStyle(.primary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    if profiles.count < 12 {
                        Button { editing = ProfileDraft(count: profiles.count) } label: {
                            VStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 22)
                                    .strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [6]))
                                    .frame(width: 110, height: 110)
                                    .overlay(Image(systemName: "plus").font(.largeTitle).foregroundStyle(Theme.secondaryText))
                                Text("Ajouter").foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 600)
                if !profiles.isEmpty {
                    Button(managing ? "Terminé" : "Gérer les profils") { managing.toggle() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
            }
            .padding()
            .padding(.top, 40)
        }
        .background { Theme.background.ignoresSafeArea() }
        .task {
            await load()
            #if DEBUG
            if Demo.screen == "profiles" { managing = true }
            if Demo.screen == "profileedit", let p = profiles.first { editing = ProfileDraft(p) }
            #endif
        }
        .sheet(item: $editing) { draft in
            ProfileEditor(draft: draft, canCancel: true) { await load() }
        }
    }

    private func load() async {
        do { profiles = try await session.profiles(); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

/// Pastille d'un profil : initiale sur sa couleur.
struct ProfileAvatar: View {
    let name: String
    let color: String?
    var size: CGFloat = 44

    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.4, weight: .bold))
            .frame(width: size, height: size)
            .background(Color(hex: color) ?? .gray, in: RoundedRectangle(cornerRadius: size * 0.2))
            .foregroundStyle(.white)
    }
}

/// Profil en cours de création (id nil) ou de modification.
struct ProfileDraft: Identifiable {
    var id: String
    var profileId: String?
    var name: String
    var color: String
    var plex: Bool

    init(_ p: Profile) {
        id = p.id
        profileId = p.id
        name = p.name
        color = p.color ?? Profile.colors[0]
        plex = p.plexLinked ?? p.plex ?? false
    }

    init(count: Int) {
        id = "new"
        profileId = nil
        name = ""
        color = Profile.colors[count % Profile.colors.count]
        plex = false
    }
}

struct ProfileEditor: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State var draft: ProfileDraft
    var canCancel = true
    /// Liste à recharger après un changement.
    var onChange: () async -> Void = {}
    @State private var busy = false
    @State private var error: String?
    @State private var confirmDelete = false

    private var isNew: Bool { draft.profileId == nil }
    private var trimmed: String { draft.name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        ProfileAvatar(name: trimmed.isEmpty ? "?" : trimmed, color: draft.color, size: 96)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section("Prénom") {
                    TextField("Prénom", text: $draft.name)
                        .onChange(of: draft.name) { _, v in if v.count > 40 { draft.name = String(v.prefix(40)) } }
                }
                Section("Couleur") {
                    HStack(spacing: 10) {
                        ForEach(Profile.colors, id: \.self) { c in
                            Button { draft.color = c } label: {
                                Circle()
                                    .fill(Color(hex: c) ?? .gray)
                                    .frame(width: 32, height: 32)
                                    .overlay { if draft.color == c { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Couleur \(c)")
                            .accessibilityAddTraits(draft.color == c ? .isSelected : [])
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                if !isNew {
                    Section {
                        Toggle("Progression partagée avec Plex", isOn: $draft.plex)
                    } footer: {
                        Text("« Reprendre » et « Continuer la lecture » suivent le compte Plex (applis Plex de la télé comprises). Un seul profil à la fois ; les autres ont leur propre progression.")
                    }
                    Section {
                        Button("Supprimer ce profil", role: .destructive) { confirmDelete = true }
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(isNew ? "Nouveau profil" : "Modifier le profil")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if canCancel {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Créer" : "Enregistrer") { Task { await save() } }
                        .disabled(trimmed.isEmpty || busy)
                }
            }
            .confirmationDialog("Supprimer « \(draft.name) » ?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) { Task { await delete() } }
            } message: {
                Text("Ses playlists et sa liste disparaîtront de tous les appareils. (Le serveur en garde une copie de secours.)")
            }
        }
        .presentationDetents([.large])
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            if let id = draft.profileId {
                _ = try await session.updateProfile(id, ProfileFields(name: trimmed, color: draft.color, plex: draft.plex))
            } else {
                _ = try await session.createProfile(name: trimmed, color: draft.color)
            }
            await onChange()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() async {
        guard let id = draft.profileId else { return }
        busy = true
        defer { busy = false }
        do {
            try await session.deleteProfile(id)
            await onChange()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension Color {
    init?(hex: String?) {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
