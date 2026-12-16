import Foundation

enum Config {
    /// Adresse du serveur : uniquement par Tailscale (HTTPS, pas d'exception ATS).
    static let serverURL = URL(string: "https://nomad.tail4df302.ts.net")!
}
