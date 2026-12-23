import Foundation
import Observation

@MainActor @Observable
final class Session {
    enum State: Equatable {
        case checking, unreachable(String), needsLogin, needsProfile, ready
    }

    var state: State = .checking
    var profile: Profile?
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
    }

    func switchProfile() {
        profile = nil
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
