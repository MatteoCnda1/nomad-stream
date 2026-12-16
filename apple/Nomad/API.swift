import Foundation

enum APIError: LocalizedError {
    case unauthorized
    case server(Int, String?)

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Code d'accès requis"
        case .server(let code, let message): message ?? "Erreur du serveur (\(code))"
        }
    }
}

/// Client de l'API Nomad. L'authentification passe par les cookies `nomad_auth` et `nomad_profile`,
/// conservés par URLSession comme dans un navigateur.
final class API: Sendable {
    static let shared = API()

    let base = Config.serverURL
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 15
        config.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        session = URLSession(configuration: config)
    }

    func url(_ path: String) -> URL {
        URL(string: path, relativeTo: base)!.absoluteURL
    }

    func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var comps = URLComponents(url: url(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return try await send(URLRequest(url: comps.url!))
    }

    func post<T: Decodable>(_ path: String, body: [String: String]) async throws -> T {
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return try await send(req)
    }

    private func send<T: Decodable>(_ req: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(code) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError.server(code, message)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Le profil est lu par le serveur dans le cookie `nomad_profile`, posé ici comme le fait la PWA.
    func setProfileCookie(_ id: String?) {
        let storage = HTTPCookieStorage.shared
        storage.cookies(for: base)?.filter { $0.name == "nomad_profile" }.forEach(storage.deleteCookie)
        guard let id, let cookie = HTTPCookie(properties: [
            .name: "nomad_profile", .value: id, .domain: base.host()!, .path: "/",
            .secure: "TRUE", .expires: Date().addingTimeInterval(400 * 86400),
        ]) else { return }
        storage.setCookie(cookie)
    }
}

struct Empty: Decodable {}
