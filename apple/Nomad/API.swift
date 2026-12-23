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

    var status: Int? {
        if case .server(let code, _) = self { return code }
        return nil
    }
}

/// Client de l'API Nomad. L'authentification passe par les cookies `nomad_auth` et `nomad_profile`,
/// conservés par URLSession comme dans un navigateur.
final class API: @unchecked Sendable {
    static let shared = API()

    let base = Config.serverURL
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 20
        config.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        session = URLSession(configuration: config)
    }

    func url(_ path: String) -> URL {
        URL(string: path, relativeTo: base)!.absoluteURL
    }

    /// Identifiant de l'appareil, transmis au serveur pour les sessions Plex (`client`).
    static let deviceId: String = {
        let key = "deviceId"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = "apple-" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(16)
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()

    /// Cookies du serveur, à passer aux lecteurs AVFoundation qui ne lisent pas le stockage partagé.
    var cookies: [HTTPCookie] { HTTPCookieStorage.shared.cookies(for: base) ?? [] }

    func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var comps = URLComponents(url: url(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            comps.queryItems = (comps.queryItems ?? []) + query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return try await send(URLRequest(url: comps.url!))
    }

    func post<T: Decodable>(_ path: String, body: [String: String]) async throws -> T {
        try await post(path, json: body)
    }

    func post<B: Encodable, T: Decodable>(_ path: String, json: B) async throws -> T {
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(json)
        return try await send(req)
    }

    func put<B: Encodable, T: Decodable>(_ path: String, json: B) async throws -> T {
        var req = URLRequest(url: url(path))
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(json)
        return try await send(req)
    }

    func patch<B: Encodable, T: Decodable>(_ path: String, json: B) async throws -> T {
        var req = URLRequest(url: url(path))
        req.httpMethod = "PATCH"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(json)
        return try await send(req)
    }

    func delete(_ path: String) async throws {
        var req = URLRequest(url: url(path))
        req.httpMethod = "DELETE"
        let _: Empty = try await send(req)
    }

    /// Requête dont la réponse n'intéresse pas (arrêt d'une session, maintien en vie).
    @discardableResult
    func fire(_ path: String, method: String = "GET") async -> Int? {
        var req = URLRequest(url: url(path))
        req.httpMethod = method
        req.timeoutInterval = 10
        let response = try? await session.data(for: req).1
        return (response as? HTTPURLResponse)?.statusCode
    }

    private func send<T: Decodable>(_ req: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(code) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError.server(code, message)
        }
        if T.self == Empty.self { return Empty() as! T }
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

/// Position de lecture envoyée au serveur (reprise synchronisée avec Plex ou le profil).
struct Timeline: Codable {
    let ratingKey: String
    let key: String?
    let state: String // playing, paused, stopped
    let time: Int // ms
    let duration: Int // ms
    var type: String? = nil
    var client: String = API.deviceId
}

enum TimelineReporter {
    private static let pendingKey = "pendingTimelines"

    /// Envoie la position ; hors connexion, la garde pour plus tard (la dernière par titre).
    static func report(_ t: Timeline) async {
        do {
            let _: Empty = try await API.shared.post("/api/timeline", json: t)
        } catch {
            guard t.state != "playing" else { return }
            var pending = load()
            pending[t.ratingKey] = t
            save(pending)
        }
    }

    /// Positions gardées hors connexion, envoyées dès que le serveur répond.
    static func flush() async {
        let pending = load()
        guard !pending.isEmpty else { return }
        var left = pending
        for (id, t) in pending {
            do {
                let _: Empty = try await API.shared.post("/api/timeline", json: t)
                left[id] = nil
            } catch { break }
        }
        save(left)
    }

    private static func load() -> [String: Timeline] {
        guard let data = UserDefaults.standard.data(forKey: pendingKey) else { return [:] }
        return (try? JSONDecoder().decode([String: Timeline].self, from: data)) ?? [:]
    }

    private static func save(_ value: [String: Timeline]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: pendingKey)
    }
}
