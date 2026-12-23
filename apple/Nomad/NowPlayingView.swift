import AVKit
import SwiftUI

// MARK: Mini-lecteur

/// Mini-lecteur au-dessus des onglets : couleur de la pochette, j'aime, lecture ; glisser pour changer
/// de titre, toucher pour ouvrir le lecteur.
struct MiniPlayer: View {
    @State private var player = MusicPlayer.shared
    @State private var library = MusicLibrary.shared
    @State private var color: Color?
    @State private var drag: CGFloat = 0

    var body: some View {
        if let track = player.current {
            HStack(spacing: 10) {
                Cover(path: track.coverPath).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.displayTitle).font(.subheadline.bold()).lineLimit(1)
                    Text(track.grandparentTitle ?? "").font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                .offset(x: drag)
                .opacity(1 - min(abs(drag) / 160, 0.6))
                Spacer(minLength: 4)
                #if os(iOS)
                AirPlayButton(tint: .white).frame(width: 34, height: 34)
                #endif
                if library.available {
                    Button { library.toggleLike(track) } label: {
                        Image(systemName: library.isLiked(track) ? "heart.fill" : "heart")
                            .font(.title3)
                            .foregroundStyle(library.isLiked(track) ? Color.accentColor : .white)
                            .frame(width: 34, height: 40)
                    }
                }
                Button { player.toggle() } label: {
                    if player.isBuffering {
                        ProgressView().tint(.white).frame(width: 38, height: 40)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 38, height: 40)
                    }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
            .background((color ?? Color(white: 0.2)).opacity(0.97), in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25))
                        Capsule().fill(.white)
                            .frame(width: geo.size.width * (player.duration > 0 ? min(1, player.position / player.duration) : 0))
                    }
                }
                .frame(height: 2)
                .padding(.horizontal, 8)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
            .onTapGesture { player.showsFullPlayer = true }
            .gesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { drag = $0.translation.width }
                    .onEnded { value in
                        if value.translation.width < -80 { player.next() } else if value.translation.width > 80 { player.previous() }
                        withAnimation(.spring(duration: 0.25)) { drag = 0 }
                    }
            )
            .animation(.easeInOut(duration: 0.4), value: color)
            .task(id: track.coverPath) { color = await Artwork.shared.color(track.coverPath) }
        }
    }
}

// MARK: Lecteur plein écran

struct FullPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player = MusicPlayer.shared
    @State private var library = MusicLibrary.shared
    @State private var color: Color?
    @State private var showQueue = false
    @State private var showSleep = false
    @State private var dragDown: CGFloat = 0

    var body: some View {
        ZStack {
            LinearGradient(colors: [color ?? Color(white: 0.25), (color ?? Color(white: 0.2)).opacity(0.55), Theme.background],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if let track = player.current {
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 16)
                    Cover(path: track.coverPath, corner: 6)
                        .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                        .scaleEffect(player.isPlaying ? 1 : 0.88)
                        .animation(.spring(duration: 0.45, bounce: 0.25), value: player.isPlaying)
                        .padding(.horizontal, 8)
                    Spacer(minLength: 24)
                    titleRow(track)
                    Scrubber()
                        .padding(.top, 18)
                    controls
                        .padding(.top, 10)
                    bottomBar
                        .padding(.top, 18)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            } else {
                ContentUnavailableView("Rien en lecture", systemImage: "music.note")
            }
        }
        .foregroundStyle(.white)
        .offset(y: dragDown)
        .gesture(
            DragGesture(minimumDistance: 30)
                .onChanged { if $0.translation.height > 0 { dragDown = $0.translation.height } }
                .onEnded { value in
                    if value.translation.height > 140 { dismiss() }
                    withAnimation(.spring(duration: 0.3)) { dragDown = 0 }
                }
        )
        .animation(.easeInOut(duration: 0.5), value: color)
        .task(id: player.current?.coverPath) { color = await Artwork.shared.color(player.current?.coverPath) }
        #if DEBUG
        .task { if Demo.screen == "queue" { try? await Task.sleep(for: .seconds(1)); showQueue = true } }
        #endif
        .sheet(isPresented: $showQueue) { QueueView() }
        .sheet(isPresented: Binding(get: { library.pendingAdd != nil }, set: { if !$0 { library.pendingAdd = nil } })) {
            AddToPlaylistSheet(tracks: library.pendingAdd ?? [])
        }
        .confirmationDialog("Minuterie de mise en veille", isPresented: $showSleep, titleVisibility: .visible) {
            ForEach([5, 15, 30, 45, 60], id: \.self) { m in
                Button("\(m) minutes") { player.setSleepTimer(minutes: m) }
            }
            Button("Fin du titre") { player.sleepAtEndOfTrack() }
            if player.sleepActive {
                Button("Désactiver la minuterie", role: .destructive) { player.setSleepTimer(minutes: nil) }
            }
        }
        .modifier(MusicToast())
        .environment(\.colorScheme, .dark)
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3.bold()).frame(width: 44, height: 44) }
            Spacer()
            VStack(spacing: 2) {
                Text(player.context.map { "LECTURE EN COURS · \($0.label.uppercased())" } ?? "LECTURE EN COURS")
                    .font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.75))
                Text(player.context?.title ?? player.current?.parentTitle ?? "")
                    .font(.footnote.bold()).lineLimit(1)
            }
            Spacer()
            Menu {
                if let track = player.current {
                    TrackMenuItems(tracks: [track])
                }
                Divider()
                Button(player.sleepActive ? "Minuterie active" : "Minuterie de mise en veille", systemImage: "moon.zzz") { showSleep = true }
            } label: {
                Image(systemName: "ellipsis").font(.title3.bold()).frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
    }

    private func titleRow(_ track: MediaItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(track.displayTitle).font(.title2.bold()).lineLimit(1)
                Button {
                    if let id = track.artistId { MusicRouter.shared.open(.artist(id: id, name: track.grandparentTitle ?? "")) }
                } label: {
                    Text(track.grandparentTitle ?? track.parentTitle ?? "").font(.body).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if library.available {
                Button { library.toggleLike(track) } label: {
                    Image(systemName: library.isLiked(track) ? "heart.fill" : "heart")
                        .font(.title2)
                        .foregroundStyle(library.isLiked(track) ? Color.accentColor : .white)
                        .symbolEffect(.bounce, value: library.isLiked(track))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var controls: some View {
        HStack {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.title3)
                    .foregroundStyle(player.shuffle ? Color.accentColor : .white)
                    .overlay(alignment: .bottom) { if player.shuffle { Circle().fill(Color.accentColor).frame(width: 4, height: 4).offset(y: 9) } }
            }
            Spacer()
            Button { player.previous() } label: { Image(systemName: "backward.end.fill").font(.largeTitle) }
            Spacer()
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.black)
                    .opacity(player.isBuffering ? 0 : 1)
                    .overlay { if player.isBuffering { ProgressView().controlSize(.large).tint(.black) } }
                    .frame(width: 72, height: 72)
                    .background(.white, in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            Spacer()
            Button { player.next() } label: { Image(systemName: "forward.end.fill").font(.largeTitle) }
                .disabled(!player.hasNext)
            Spacer()
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode.symbol).font(.title3)
                    .foregroundStyle(player.repeatMode == .off ? .white : Color.accentColor)
                    .overlay(alignment: .bottom) { if player.repeatMode != .off { Circle().fill(Color.accentColor).frame(width: 4, height: 4).offset(y: 9) } }
            }
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        HStack {
            #if os(iOS)
            AirPlayButton(tint: .white).frame(width: 32, height: 32)
            #endif
            Spacer()
            Button { showSleep = true } label: {
                Image(systemName: "moon.zzz").font(.title3)
                    .foregroundStyle(player.sleepActive ? Color.accentColor : .white.opacity(0.85))
            }
            Spacer()
            Button { showQueue = true } label: { Image(systemName: "list.bullet").font(.title3) }
        }
        .buttonStyle(.plain)
    }
}

/// Barre de progression fine, qu'on peut faire glisser.
struct Scrubber: View {
    @State private var player = MusicPlayer.shared
    @State private var scrub: Double?

    var body: some View {
        let value = scrub ?? player.position
        let total = max(player.duration, 1)
        VStack(spacing: 6) {
            GeometryReader { geo in
                let x = geo.size.width * min(1, max(0, value / total))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25)).frame(height: 4)
                    Capsule().fill(.white).frame(width: x, height: 4)
                    Circle().fill(.white).frame(width: scrub == nil ? 12 : 18).offset(x: x - (scrub == nil ? 6 : 9))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { scrub = min(total, max(0, $0.location.x / geo.size.width * total)) }
                        .onEnded { _ in
                            if let s = scrub { player.seek(to: s) }
                            scrub = nil
                        }
                )
            }
            .frame(height: 20)
            HStack {
                Text(formatDuration(value))
                Spacer()
                Text("-" + formatDuration(max(0, player.duration - value)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
        .animation(.easeOut(duration: 0.15), value: scrub == nil)
    }
}

// MARK: File d'attente

struct QueueView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player = MusicPlayer.shared

    var body: some View {
        NavigationStack {
            List {
                if let current = player.current {
                    Section("En cours de lecture") { row(current, highlighted: true) }
                }
                let queued = player.queuedTracks
                if !queued.isEmpty {
                    Section {
                        ForEach(Array(queued.enumerated()), id: \.offset) { i, t in
                            row(t).onTapGesture { player.jump(to: player.index + 1 + i) }
                        }
                        .onDelete { set in for i in set.sorted(by: >) { player.remove(at: player.index + 1 + i) } }
                        .onMove { player.move(from: $0, to: $1, queued: true) }
                    } header: {
                        HStack {
                            Text("Dans la file d'attente")
                            Spacer()
                            Button("Effacer") { player.clearQueued() }.font(.caption.bold())
                        }
                    }
                }
                let upcoming = player.upcoming
                if !upcoming.isEmpty {
                    Section(player.context.map { "À suivre depuis : \($0.title)" } ?? "À suivre") {
                        ForEach(Array(upcoming.prefix(200).enumerated()), id: \.offset) { i, t in
                            row(t).onTapGesture { player.jump(to: player.index + 1 + player.queuedCount + i) }
                        }
                        .onDelete { set in for i in set.sorted(by: >) { player.remove(at: player.index + 1 + player.queuedCount + i) } }
                        .onMove { player.move(from: $0, to: $1, queued: false) }
                    }
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle("File d'attente")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
                #if os(iOS)
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { player.toggleShuffle() } label: {
                        Label("Aléatoire", systemImage: "shuffle").foregroundStyle(player.shuffle ? Color.accentColor : .primary)
                    }
                    Spacer()
                    Button { player.cycleRepeat() } label: {
                        Label("Répéter", systemImage: player.repeatMode.symbol).foregroundStyle(player.repeatMode == .off ? .primary : Color.accentColor)
                    }
                }
                #endif
            }
        }
    }

    private func row(_ t: MediaItem, highlighted: Bool = false) -> some View {
        HStack(spacing: 12) {
            Cover(path: t.coverPath).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.displayTitle).foregroundStyle(highlighted ? Color.accentColor : .primary).lineLimit(1)
                Text(t.grandparentTitle ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if highlighted { PlayingBars(active: player.isPlaying) }
        }
        .contentShape(Rectangle())
    }
}

#if os(iOS)
/// Bouton AirPlay (enceintes, Apple TV, voiture).
struct AirPlayButton: UIViewRepresentable {
    var tint: UIColor = .label

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        v.tintColor = tint
        v.activeTintColor = UIColor(named: "AccentColor") ?? .systemRed
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif

// MARK: Présentation

extension View {
    /// Mini-lecteur collé en bas de l'écran, au-dessus des onglets.
    func withMiniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
    }
}

/// Lecteur plein écran (iOS : plein écran, macOS : feuille), feuille « Ajouter à une playlist »
/// et message bref, posés une seule fois sur l'appli.
struct MusicPresentation: ViewModifier {
    @State private var player = MusicPlayer.shared
    @State private var library = MusicLibrary.shared

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { library.pendingAdd != nil && !player.showsFullPlayer },
                                        set: { if !$0 { library.pendingAdd = nil } })) {
                AddToPlaylistSheet(tracks: library.pendingAdd ?? [])
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $player.showsFullPlayer) { FullPlayerView() }
            #else
            .sheet(isPresented: $player.showsFullPlayer) { FullPlayerView().frame(minWidth: 420, minHeight: 720) }
            #endif
            .modifier(MusicToast())
    }
}
