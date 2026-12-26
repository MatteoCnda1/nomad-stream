import AVKit
import SwiftUI

/// Lecteur demandé depuis n'importe quel écran ; présenté en plein écran par `MainView`.
@MainActor @Observable
final class PlayerPresenter {
    var request: PlayRequest?

    /// Un titre téléchargé est lu depuis l'appareil, même en ligne.
    func play(_ item: MediaItem, startAt: Double? = nil) {
        request = PlayRequest(itemId: item.id, localFile: DownloadManager.shared.localVideo(item.id), fallbackTitle: item.displayTitle, startAt: startAt)
    }

    func play(download e: DownloadEntry) {
        request = PlayRequest(itemId: e.item.id, localFile: DownloadManager.shared.fileURL(e), fallbackTitle: e.item.displayTitle, startAt: e.position)
    }
}

struct PlayerScreen: View {
    let request: PlayRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayerPresenter.self) private var presenter
    @State private var session: VideoSession
    @State private var showControls = true
    @AppStorage("player.stats") private var showStats = false

    init(request: PlayRequest) {
        self.request = request
        _session = State(initialValue: VideoSession(request: request))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SystemPlayer(session: session)
                .ignoresSafeArea()

            if let status = session.status {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text(status).foregroundStyle(.white.opacity(0.8)).font(.callout)
                }
                .allowsHitTesting(false)
            }

            if let error = session.error {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.yellow)
                    Text(error).multilineTextAlignment(.center).foregroundStyle(.white)
                    HStack {
                        Button("Réessayer") { session.retry() }.buttonStyle(.borderedProminent)
                        Button("Fermer") { close() }.buttonStyle(.bordered)
                    }
                }
                .padding(24)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
                .padding()
            }

            VStack {
                topBar
                if showStats {
                    PlaybackStatsPanel(session: session)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .allowsHitTesting(false)
                }
                Spacer()
                if let next = session.nextEpisode, let c = session.countdown {
                    nextBanner(next, countdown: c)
                }
            }
            .padding()
        }
        .task { await session.start() }
        .onAppear {
            session.onNext = { next in
                session.close()
                presenter.play(next)
            }
        }
        .onDisappear { session.close() }
        #if os(macOS)
        .frame(minWidth: 800, minHeight: 480)
        #endif
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: close) {
                Image(systemName: "xmark").font(.headline).padding(10)
            }
            .background(.ultraThinMaterial, in: Circle())
            .accessibilityLabel("Fermer")

            Text(session.title).font(.headline).foregroundStyle(.white).lineLimit(1)
                .shadow(radius: 4)
            Spacer()
            if let mode = session.mode {
                Text(mode.rawValue).font(.caption2).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            tracksMenu
        }
        .buttonStyle(.plain)
    }

    private var tracksMenu: some View {
        Menu {
            if let d = session.detail, session.mode != .local {
                if d.audioStreams.count > 1 {
                    Picker("Audio", selection: Binding(get: { session.audioId }, set: { session.audioId = $0; session.reload() })) {
                        ForEach(d.audioStreams) { Text($0.label).tag(Optional($0.id)) }
                    }
                    .pickerStyle(.menu)
                }
                Picker("Sous-titres", selection: Binding(get: { session.subtitleId }, set: { session.subtitleId = $0; session.reload() })) {
                    Text("Aucun").tag(Int?.none)
                    ForEach(d.subtitleStreams) { Text($0.label).tag(Optional($0.id)) }
                }
                .pickerStyle(.menu)
            }
            if session.detail != nil, session.mode != .local {
                Picker("Qualité", selection: Binding(get: { session.quality }, set: { session.quality = $0; session.reload() })) {
                    ForEach(VideoQuality.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
            }
            Divider()
            Toggle("Statistiques", systemImage: "chart.bar.xaxis", isOn: $showStats)
        } label: {
            Image(systemName: "captions.bubble").font(.headline).padding(10)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel("Pistes et qualité")
    }

    private func nextBanner(_ next: MediaItem, countdown: Int) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading) {
                Text("Épisode suivant").font(.caption).foregroundStyle(.secondary)
                Text(next.subtitle ?? next.displayTitle).font(.headline)
            }
            Spacer()
            Button("Annuler") { session.cancelCountdown() }.buttonStyle(.bordered)
            Button(countdown > 0 ? "Lire (\(countdown))" : "Lire") { session.playNext() }.buttonStyle(.borderedProminent)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func close() {
        session.close()
        presenter.request = nil
        dismiss()
    }
}

#if os(iOS)
/// Lecteur système : commandes natives, image dans l'image, AirPlay, Now Playing.
struct SystemPlayer: UIViewControllerRepresentable {
    let session: VideoSession

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = session.player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.updatesNowPlayingInfoCenter = true
        vc.entersFullScreenWhenPlaybackBegins = false
        vc.delegate = context.coordinator
        context.coordinator.observe()
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        let session: VideoSession
        private var rate: NSKeyValueObservation?

        init(session: VideoSession) { self.session = session }

        @MainActor func observe() {
            let session = self.session
            rate = session.player.observe(\.timeControlStatus, options: [.old, .new]) { player, change in
                guard change.oldValue != change.newValue else { return }
                let playing = player.timeControlStatus == .playing
                let paused = player.timeControlStatus == .paused
                guard playing || paused else { return }
                Task { @MainActor in session.playStateChanged(playing: playing) }
            }
        }

        func playerViewController(_ vc: AVPlayerViewController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
            completionHandler(true)
        }
    }
}
#else
struct SystemPlayer: NSViewRepresentable {
    let session: VideoSession

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = session.player
        view.controlsStyle = .floating
        view.allowsPictureInPicturePlayback = true
        view.showsFullScreenToggleButton = true
        view.updatesNowPlayingInfoCenter = true
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}
}
#endif

/// Plein écran sur iPhone/iPad, fenêtre de feuille sur Mac.
struct PlayerPresentation: ViewModifier {
    @Bindable var presenter: PlayerPresenter

    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: $presenter.request) { req in
            PlayerScreen(request: req).id(req.id).environment(presenter)
        }
        #else
        content.sheet(item: $presenter.request) { req in
            PlayerScreen(request: req).id(req.id).environment(presenter)
        }
        #endif
    }
}
