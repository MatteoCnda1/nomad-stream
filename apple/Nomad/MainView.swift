import SwiftUI

struct MainView: View {
    var body: some View {
        TabView {
            NavigationStack { HomeView() }
                .tabItem { Label("Accueil", systemImage: "house") }
            NavigationStack { LibraryView(kind: .movies) }
                .tabItem { Label("Films", systemImage: "film") }
            NavigationStack { LibraryView(kind: .shows) }
                .tabItem { Label("Séries", systemImage: "tv") }
            NavigationStack { SearchView() }
                .tabItem { Label("Recherche", systemImage: "magnifyingglass") }
        }
    }
}

/// Destination commune : une série ouvre sa fiche, le reste la fiche du titre.
struct ItemLink<Label: View>: View {
    let item: MediaItem
    @ViewBuilder let label: () -> Label

    var body: some View {
        NavigationLink {
            if item.isShow { ShowView(showId: item.id) }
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
