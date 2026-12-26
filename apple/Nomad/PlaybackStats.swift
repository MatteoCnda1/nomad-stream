import AVFoundation
import SwiftUI

/// Bilan d'une lecture vidéo, envoyé au serveur à la fermeture (`/api/playback/log`, une ligne par
/// lecture dans `playback.jsonl`), comme le lecteur web : temps jusqu'à la 1re image, coupures,
/// changements de qualité, relances, derniers événements.
struct PlaybackSummary: Encodable {
    let id: String
    var title: String?
    var mode: String?
    var quality: String?
    var ttffMs: Int?
    var watchedS = 0
    var stalls = 0
    var stallMs = 0
    var qualitySwitches = 0
    var restarts = 0
    var cause: String?
    var bandwidthKbps: Int?
    var droppedFrames = 0
    var totalFrames = 0
    var error: String?
    var recoveries = 0
    var endReason: String?
    var events: [String] = []
    var client = API.deviceId
}

/// Mesures prises pendant la lecture (par `VideoSession`).
struct PlaybackTracker {
    var summary: PlaybackSummary
    var loadStartedAt: Date?
    var stallStartedAt: Date?
    var hasPlayed = false
    var loads = 0

    init(itemId: String) { summary = PlaybackSummary(id: itemId) }

    mutating func event(_ text: String) {
        let t = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        summary.events.append("\(t) \(text)")
        if summary.events.count > 80 { summary.events.removeFirst(summary.events.count - 80) }
    }

    mutating func loading(mode: String, quality: String?) {
        loads += 1
        if loads > 1 { summary.restarts += 1 }
        summary.mode = mode
        summary.quality = quality
        loadStartedAt = Date()
        stallStartedAt = nil
        event("flux \(mode)\(quality.map { " \($0)" } ?? "")")
    }

    mutating func controlStatus(_ status: AVPlayer.TimeControlStatus, waitingReason: AVPlayer.WaitingReason?) {
        let now = Date()
        switch status {
        case .playing:
            if summary.ttffMs == nil, let start = loadStartedAt { summary.ttffMs = Int(now.timeIntervalSince(start) * 1000) }
            if let s = stallStartedAt {
                summary.stalls += 1
                summary.stallMs += Int(now.timeIntervalSince(s) * 1000)
                stallStartedAt = nil
                event("reprise après coupure")
            } else if !hasPlayed {
                event("lecture")
            }
            hasPlayed = true
        case .waitingToPlayAtSpecifiedRate:
            // Attente en cours de lecture (pas au démarrage ni après un déplacement volontaire)
            if hasPlayed, stallStartedAt == nil, waitingReason == .toMinimizeStalls {
                stallStartedAt = now
                event("attente (mémoire tampon vide)")
            }
        case .paused:
            stallStartedAt = nil
        @unknown default: break
        }
    }

    /// Relevé du journal d'accès d'AVPlayer (débit, qualité, images perdues).
    mutating func absorb(_ item: AVPlayerItem?) {
        guard let events = item?.accessLog()?.events, !events.isEmpty else { return }
        let bitrates = events.map(\.indicatedBitrate).filter { $0 > 0 }
        summary.qualitySwitches = max(summary.qualitySwitches, zip(bitrates, bitrates.dropFirst()).filter { $0 != $1 }.count)
        if let observed = events.last?.observedBitrate, observed > 0 { summary.bandwidthKbps = Int(observed / 1000) }
        summary.droppedFrames = max(summary.droppedFrames, events.reduce(0) { $0 + max(0, $1.numberOfDroppedVideoFrames) })
    }

    mutating func send(endReason: String) {
        if let s = stallStartedAt {
            summary.stalls += 1
            summary.stallMs += Int(Date().timeIntervalSince(s) * 1000)
            stallStartedAt = nil
        }
        summary.endReason = endReason
        let body = summary
        Task.detached {
            let _: Empty? = try? await API.shared.post("/api/playback/log", json: body)
        }
    }
}

/// État du transcodeur côté serveur (`/api/playback/stats`).
struct TranscoderStats: Decodable {
    let kind: String
    var aheadSeconds: Double?
    var paused: Bool?
    var running: Bool?
    var hwDecode: Bool?
    var speed: Double?
    var throttled: Bool?
    var videoDecision: String?
    var hw: Bool?
}

private struct TranscoderReply: Decodable { let transcoder: TranscoderStats? }

/// Panneau « Statistiques » du lecteur, comme sur le web : flux, image, débits, mémoire tampon,
/// images perdues, coupures et transcodeur.
struct PlaybackStatsPanel: View {
    let session: VideoSession
    @State private var transcoder: TranscoderStats?
    @State private var tick = 0

    var body: some View {
        let rows = lines(tick)
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.0).foregroundStyle(.white.opacity(0.6)).frame(width: 128, alignment: .leading)
                    Text(row.1).foregroundStyle(.white)
                }
            }
        }
        .font(.caption.monospacedDigit())
        .padding(12)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
        .task {
            while !Task.isCancelled {
                tick += 1
                if tick % 2 == 1, let query = session.statsQuery {
                    let reply: TranscoderReply? = try? await API.shared.get("/api/playback/stats?\(query)")
                    transcoder = reply?.transcoder
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// `tick` : relu chaque seconde (les mesures d'AVPlayer ne sont pas observables).
    private func lines(_ tick: Int) -> [(String, String)] {
        var rows: [(String, String)] = []
        let item = session.player.currentItem
        let log = item?.accessLog()?.events.last
        rows.append(("Flux", [session.mode?.rawValue, session.tracker.summary.quality].compactMap { $0 }.joined(separator: " · ")))
        if let size = item?.presentationSize, size.width > 0 {
            rows.append(("Image", "\(Int(size.width))×\(Int(size.height))"))
        }
        if let b = log?.indicatedBitrate, b > 0 { rows.append(("Débit du flux", kbps(b))) }
        if let b = log?.observedBitrate, b > 0 { rows.append(("Débit mesuré", kbps(b))) }
        let now = session.player.currentTime().seconds
        if let range = item?.loadedTimeRanges.map(\.timeRangeValue).first(where: { $0.containsTime(session.player.currentTime()) }) {
            let ahead = range.end.seconds - now
            if ahead.isFinite { rows.append(("Mémoire tampon", String(format: "%.0f s", max(0, ahead)))) }
        }
        let s = session.tracker.summary
        rows.append(("Images perdues", "\(max(0, log?.numberOfDroppedVideoFrames ?? 0))"))
        rows.append(("Coupures", s.stalls == 0 ? "0" : "\(s.stalls) (\(String(format: "%.1f", Double(s.stallMs) / 1000)) s)"))
        if let t = s.ttffMs { rows.append(("1re image", String(format: "%.1f s", Double(t) / 1000))) }
        if s.restarts > 0 { rows.append(("Relances", "\(s.restarts)")) }
        if let t = transcoder {
            if t.kind == "igpu" {
                let state = t.paused == true ? "en pause (assez d'avance)" : t.running == true ? "en cours" : "arrêtée"
                rows.append(("Conversion iGPU", "\(state)\(t.hwDecode == true ? " · décodage matériel" : "")"))
                if let a = t.aheadSeconds { rows.append(("Avance", String(format: "%.0f s", a))) }
            } else {
                let speed = t.speed.map { String(format: "×%.1f", $0) } ?? "?"
                rows.append(("Conversion Plex", "\(speed)\(t.throttled == true ? " · ralentie (avance suffisante)" : "")\(t.hw == true ? " · matériel" : "")"))
            }
        }
        return rows
    }

    private func kbps(_ bps: Double) -> String {
        bps >= 1_000_000 ? String(format: "%.1f Mb/s", bps / 1_000_000) : String(format: "%.0f kb/s", bps / 1000)
    }
}
