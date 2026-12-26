import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Couleurs de la partie musique (fond sombre, cartes légèrement éclairées, façon Spotify).
enum Theme {
    static let background = Color(red: 0.07, green: 0.07, blue: 0.07)
    static let card = Color.white.opacity(0.08)
    static let elevated = Color.white.opacity(0.14)
    static let secondaryText = Color.white.opacity(0.62)

    /// Couleur stable tirée d'un texte (mix par genre, playlists sans pochette).
    static func tint(for text: String) -> Color {
        let hash = text.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0x7fffffff }
        return palette[hash % palette.count]
    }

    /// Couleur par position (grille « Parcourir tout » : pas deux voisines identiques).
    static func tint(index: Int) -> Color { palette[index % palette.count] }

    static let palette: [Color] = [
        Color(red: 0.86, green: 0.15, blue: 0.16), Color(red: 0.12, green: 0.53, blue: 0.40),
        Color(red: 0.55, green: 0.24, blue: 0.75), Color(red: 0.91, green: 0.46, blue: 0.10),
        Color(red: 0.12, green: 0.42, blue: 0.80), Color(red: 0.80, green: 0.20, blue: 0.52),
        Color(red: 0.30, green: 0.55, blue: 0.16), Color(red: 0.62, green: 0.38, blue: 0.20),
    ]
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(iOS)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

/// Pochettes : téléchargement avec les cookies du serveur, cache mémoire, couleur dominante
/// (fond du lecteur, du mini-lecteur et des fiches d'album).
@MainActor
final class Artwork {
    static let shared = Artwork()

    private let images = NSCache<NSString, PlatformImage>()
    private var colors: [String: Color] = [:]
    private var loading: [String: Task<PlatformImage?, Never>] = [:]

    private init() { images.countLimit = 300 }

    /// « Vider le cache » de l'écran Compte.
    func clear() {
        images.removeAllObjects()
        colors = [:]
    }

    func cached(_ path: String?) -> PlatformImage? {
        path.flatMap { images.object(forKey: $0 as NSString) }
    }

    func image(_ path: String?) async -> PlatformImage? {
        guard let path, !path.isEmpty else { return nil }
        if let hit = images.object(forKey: path as NSString) { return hit }
        if let task = loading[path] { return await task.value }
        let task = Task<PlatformImage?, Never> {
            var req = URLRequest(url: API.shared.url(path))
            req.setValue(HTTPCookie.requestHeaderFields(with: API.shared.cookies)["Cookie"], forHTTPHeaderField: "Cookie")
            guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
            return PlatformImage(data: data)
        }
        loading[path] = task
        let image = await task.value
        loading[path] = nil
        if let image { images.setObject(image, forKey: path as NSString) }
        return image
    }

    /// Couleur dominante assombrie, lisible sous du texte blanc.
    func color(_ path: String?) async -> Color? {
        guard let path else { return nil }
        if let c = colors[path] { return c }
        guard let image = await image(path), let c = Self.dominant(image) else { return nil }
        colors[path] = c
        return c
    }

    private static func dominant(_ image: PlatformImage) -> Color? {
        #if os(iOS)
        guard let cg = image.cgImage else { return nil }
        #else
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #endif
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        // Moyenne pondérée par la saturation : une pochette surtout grise garde sa touche de couleur
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let pr = Double(pixels[i]) / 255, pg = Double(pixels[i + 1]) / 255, pb = Double(pixels[i + 2]) / 255
            let mx = max(pr, pg, pb), mn = min(pr, pg, pb)
            let weight = (mx > 0 ? (mx - mn) / mx : 0) + 0.08
            r += pr * weight; g += pg * weight; b += pb * weight; total += weight
        }
        guard total > 0 else { return nil }
        let (h, s, v) = hsv(r / total, g / total, b / total)
        return Color(hue: h, saturation: min(s * 1.15, 0.85), brightness: min(max(v, 0.32), 0.52))
    }

    private static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx > 0 ? d / mx : 0, mx)
    }
}

/// Pochette carrée (ou ronde pour un artiste), chargée avec les cookies et mise en cache.
/// Image qui remplit tout son cadre (carrousel « À la une »), rognée au besoin.
struct FillImage: View {
    let path: String?

    @State private var image: PlatformImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image = image ?? Artwork.shared.cached(path) {
                    Image(platformImage: image).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [Color(white: 0.22), Color(white: 0.12)], startPoint: .top, endPoint: .bottom)
                }
            }
            .clipped()
            .task(id: path) { image = await Artwork.shared.image(path) }
    }
}

struct Cover: View {
    let path: String?
    var placeholder = "music.note"
    var corner: CGFloat = 4
    var circle = false

    @State private var image: PlatformImage?

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = image ?? Artwork.shared.cached(path) {
                    Image(platformImage: image).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [Color(white: 0.22), Color(white: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay(Image(systemName: placeholder).font(.title2).foregroundStyle(Theme.secondaryText))
                }
            }
            .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: corner)))
            .task(id: path) { image = await Artwork.shared.image(path) }
    }
}

/// Fond en dégradé tiré de la couleur dominante d'une pochette.
struct CoverGradient: View {
    let path: String?
    var height: CGFloat = 420
    @State private var color: Color?

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [(color ?? Color(white: 0.25)), Theme.background], startPoint: .top, endPoint: .bottom)
                .frame(height: height)
            Theme.background
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.4), value: color)
        .task(id: path) { color = await Artwork.shared.color(path) }
    }
}

/// Image du serveur qui remplit son cadre (grande image d'un artiste).
struct RemoteImage: View {
    let path: String?
    @State private var image: PlatformImage?

    var body: some View {
        Rectangle()
            .fill(Color(white: 0.18))
            .overlay {
                if let image = image ?? Artwork.shared.cached(path) {
                    Image(platformImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: path) { image = await Artwork.shared.image(path) }
    }
}
