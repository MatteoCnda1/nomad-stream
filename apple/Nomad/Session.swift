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
            state = .unreachable(error.localizedDescription)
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
