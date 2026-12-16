import SwiftUI

struct LoginView: View {
    @Environment(Session.self) private var session
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "play.tv.fill").font(.system(size: 56)).foregroundStyle(.tint)
            Text("Nomad").font(.largeTitle.bold())
            SecureField("Code d'accès", text: $code)
                .textContentType(.password)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
                .onSubmit(submit)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            Button(action: submit) {
                if busy { ProgressView() } else { Text("Se connecter").frame(maxWidth: 200) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(code.isEmpty || busy)
        }
        .padding()
    }

    private func submit() {
        guard !code.isEmpty else { return }
        busy = true; error = nil
        Task {
            do { try await session.loginAndContinue(code: code) }
            catch { self.error = (error as? APIError)?.errorDescription ?? error.localizedDescription }
            busy = false
        }
    }
}
