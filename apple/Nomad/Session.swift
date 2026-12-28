import Foundation
import Observation

@MainActor @Observable
final class Session {
    enum State: Equatable {
        case checking, unreachable(String), needsLogin, needsProfile, ready
    }

    var state: State = .checking
    var profile: Profile?
    /// Page « Demander » proposée : le serveur a Seerr.
    /// Demandes de films et séries (Seerr) et de musique (service du LXC 103) sur ce serveur.
    private(set) var videoRequestsEnabled = false
    private(set) var musicRequestsEnabled = false
    /// Page « Demander » présente : l'une ou l'autre sorte de demande, comme sur le web.
    var requestsEnabled: Bool { videoRequestsEnabled || musicRequestsEnabled }
    /// Annonce de la page « Demander » à montrer (une fois par profil, comme sur le web).
    var showsRequestNews = false
    static let requestNewsId = "demander"
    private let api = API.shared
    private let profileKey = "profileId"

    func start() async {
        state = .checking
        do {
            var check: AuthCheck = try await api.get("/api/auth/check")
            if check.enabled && !check.authed, let code = Keychain.load() {
                _ = try? await login(code: code, remember: false)
                check = try await api.get("/api/auth/check")
            }
            if check.enabled && !check.authed { state = .needsLogin; return }
            await restoreProfile()
            await checkRequests()
        } catch {
            state = .unreachable(Self.explain(error))
        }
    }

    /// Message compréhensible par un proche : le serveur n'existe que dans Tailscale, et c'est
    /// presque toujours Tailscale qui manque (éteint, autre compte, machine pas partagée).
    static func explain(_ error: Error) -> String {
        guard let e = error as? URLError else { return error.localizedDescription }
        switch e.code {
        case .cannotFindHost, .dnsLookupFailed:
            return """
            L'adresse de Nomad est introuvable : cet appareil ne voit pas le serveur dans Tailscale.
            1. Ouvre l'appli Tailscale : elle doit afficher « Connected ».
            2. La machine « nomad » doit apparaître dans sa liste. Sinon, connecte-toi avec le compte qui a accepté le partage de Nomad.
            3. Reviens ici et touche « Réessayer ».
            """
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return "Pas de connexion à Internet sur cet appareil."
        case .timedOut, .cannotConnectToHost:
            return """
            Le serveur ne répond pas.
            Vérifie que Tailscale est activé (« Connected ») sur cet appareil. Si c'est le cas, le serveur est peut-être éteint : réessaie plus tard.
            """
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid:
            return "Connexion sécurisée impossible avec le serveur (certificat). Réessaie plus tard."
        default:
            return "\(e.localizedDescription)\n\nVérifie que Tailscale est activé sur cet appareil."
        }
    }

    @discardableResult
    func login(code: String, remember: Bool = true) async throws -> Bool {
        let _: Empty = try await api.post("/api/auth", body: ["code": code])
        if remember { Keychain.save(code) }
        return true
    }

    func loginAndContinue(code: String) async throws {
        try await login(code: code)
        await restoreProfile()
        await checkRequests()
    }

    private func checkRequests() async {
        let r: RequestsEnabled? = try? await api.get("/api/request/status")
        videoRequestsEnabled = r?.enabled ?? false
        musicRequestsEnabled = r?.music ?? false
        updateNews()
    }

    // MARK: Annonce « Demander »

    private var newsKey: String { "seenNews.\(profile?.id ?? "")" }

    private func updateNews() {
        guard requestsEnabled, let p = profile else { showsRequestNews = false; return }
        let seen = (p.seenNews ?? []) + (UserDefaults.standard.stringArray(forKey: newsKey) ?? [])
        showsRequestNews = !seen.contains(Self.requestNewsId)
    }

    /// Annonce vue : gardée sur l'appareil (au cas où le serveur ne répond pas) et sur le serveur,
    /// pour qu'elle ne revienne ni ici ni sur le web.
    func markRequestNewsSeen() {
        showsRequestNews = false
        guard let p = profile else { return }
        UserDefaults.standard.set([Self.requestNewsId], forKey: newsKey)
        Task {
            if let updated: Profile = try? await api.patch("/api/profiles/\(p.id)", json: ProfileFields(seenNews: [Self.requestNewsId])),
               profile?.id == updated.id {
                profile = updated
            }
        }
    }

    // MARK: Gestion des profils

    func createProfile(name: String, color: String) async throws -> Profile {
        try await api.post("/api/profiles", json: ProfileFields(name: name, color: color))
    }

    func updateProfile(_ id: String, _ fields: ProfileFields) async throws -> Profile {
        let p: Profile = try await api.patch("/api/profiles/\(id)", json: fields)
        if profile?.id == id { profile = p }
        return p
    }

    func deleteProfile(_ id: String) async throws {
        try await api.delete("/api/profiles/\(id)")
        if profile?.id == id { switchProfile() }
    }

    /// Profil relu depuis le serveur (lien Plex changé sur un autre profil…).
    func reloadProfile() async {
        guard let id = profile?.id, let list = try? await profiles(), let p = list.first(where: { $0.id == id }) else { return }
        profile = p
    }

    private func restoreProfile() async {
        let saved = UserDefaults.standard.string(forKey: profileKey)
        let list = (try? await profiles()) ?? []
        if let p = list.first(where: { $0.id == saved }) {
            choose(p)
        } else if list.isEmpty {
            state = .ready
        } else {
            state = .needsProfile
        }
    }

    func profiles() async throws -> [Profile] {
        let list: ProfileList = try await api.get("/api/profiles")
        return list.profiles
    }

    func choose(_ p: Profile) {
        profile = p
        UserDefaults.standard.set(p.id, forKey: profileKey)
        api.setProfileCookie(p.id)
        state = .ready
        updateNews()
    }

    func switchProfile() {
        profile = nil
        showsRequestNews = false
        UserDefaults.standard.removeObject(forKey: profileKey)
        api.setProfileCookie(nil)
        state = .needsProfile
    }

    func logout() async {
        _ = try? await api.post("/api/auth/logout", body: [:]) as Empty
        Keychain.delete()
        switchProfile()
        state = .needsLogin
    }
}
