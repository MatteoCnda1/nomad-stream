import SwiftUI

struct MainView: View {
    var body: some View {
        TabView {
            NavigationStack { HomeView().withMiniPlayer() }
                .tabItem { Label("Accueil", systemImage: "house") }
            NavigationStack { LibraryView(kind: .movies).withMiniPlayer() }
                .tabItem { Label("Films", systemImage: "film") }
            NavigationStack { LibraryView(kind: .shows).withMiniPlayer() }
                .tabItem { Label("Séries", systemImage: "tv") }
            NavigationStack { MusicView().withMiniPlayer() }
                .tabItem { Label("Musique", systemImage: "music.note") }
            NavigationStack { SearchView().withMiniPlayer() }
                .tabItem { Label("Recherche", systemImage: "magnifyingglass") }
        }
    }
}

extension View {
    /// Mini-lecteur de musique collé en bas de l'écran, au-dessus des onglets.
    func withMiniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
    }
}

/// Destination commune : série, artiste et album ouvrent leur fiche, le reste la fiche du titre.
struct ItemLink<Label: View>: View {
    let item: MediaItem
    @ViewBuilder let label: () -> Label

    var body: some View {
        NavigationLink {
            if item.isShow { ShowView(showId: item.id) }
            else if item.isArtist { ArtistView(artistId: item.id, name: item.displayTitle) }
            else if item.isAlbum { AlbumView(albumId: item.id) }
            else { DetailView(itemId: item.id) }
        } label: { label() }
        .buttonStyle(.plain)
    }
}

struct ProfileMenu: View {
    @Environment(Session.self) private var session

    var body: some View {
        Menu {
            Button("Changer de profil", systemImage: "person.2") { session.switchProfile() }
            Button("Se déconnecter", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                Task { await session.logout() }
            }
        } label: {
            Label(session.profile?.name ?? "Profil", systemImage: "person.crop.circle")
        }
    }
}
