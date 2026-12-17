import SwiftUI

@main
struct NomadApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var session = Session()
    @State private var presenter = PlayerPresenter()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(presenter)
                .modifier(PlayerPresentation(presenter: presenter))
                .tint(.accentColor)
                .preferredColorScheme(.dark)
        }
    }
}

#if os(iOS)
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Audio.activate()
        _ = DownloadManager.shared
        return true
    }

    /// iOS relance l'appli pour terminer un téléchargement en arrière-plan.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        TransferDelegate.backgroundCompletion = completionHandler
        _ = DownloadManager.shared
    }
}
#endif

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
        .modifier(MusicPresentation())
        .task {
            await session.start()
            DownloadManager.shared.resume()
            await TimelineReporter.flush()
        }
    }
}

/// Serveur injoignable : on peut quand même regarder et écouter ses téléchargements.
struct UnreachableView: View {
    @Environment(Session.self) private var session
    let message: String

    var body: some View {
        NavigationStack {
            VStack {
                ContentUnavailableView {
                    Label("Nomad injoignable", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("\(message)\n\nVérifie que Tailscale est activé sur cet appareil.")
                } actions: {
                    Button("Réessayer") { Task { await session.start() } }
                        .buttonStyle(.borderedProminent)
                    if !DownloadManager.shared.entries.isEmpty {
                        NavigationLink("Mes téléchargements") { DownloadsView() }
                    }
                }
            }
            .musicDestinations()
        }
        .withMiniPlayer()
    }
}
