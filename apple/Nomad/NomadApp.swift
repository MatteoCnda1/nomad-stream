import SwiftUI

@main
struct NomadApp: App {
    @State private var session = Session()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .tint(.accentColor)
                .preferredColorScheme(.dark)
        }
    }
}

/// Aiguille entre connexion, choix du profil et appli.
struct RootView: View {
    @Environment(Session.self) private var session

    var body: some View {
        Group {
            switch session.state {
            case .checking: ProgressView("Connexion à Nomad…")
            case .unreachable(let message): UnreachableView(message: message)
            case .needsLogin: LoginView()
            case .needsProfile: ProfilePickerView()
            case .ready: MainView()
            }
        }
        .task { await session.start() }
    }
}

struct UnreachableView: View {
    @Environment(Session.self) private var session
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("Nomad injoignable", systemImage: "wifi.exclamationmark")
        } description: {
            Text("\(message)\n\nVérifie que Tailscale est activé sur cet appareil.")
        } actions: {
            Button("Réessayer") { Task { await session.start() } }
                .buttonStyle(.borderedProminent)
        }
    }
}
