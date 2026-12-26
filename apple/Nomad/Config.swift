import Foundation

enum Config {
    /// Adresse du serveur : uniquement par Tailscale (HTTPS, pas d'exception ATS).
    /// En Debug, `-serverURL http://localhost:8765` vise le faux serveur des captures d'écran (CI).
    static let serverURL: URL = {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "serverURL"), let url = URL(string: s) { return url }
        #endif
        return URL(string: "https://nomad.tail4df302.ts.net")!
    }()
}
