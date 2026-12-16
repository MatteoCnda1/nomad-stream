import SwiftUI

struct ProfilePickerView: View {
    @Environment(Session.self) private var session
    @State private var profiles: [Profile] = []
    @State private var error: String?

    var body: some View {
        VStack(spacing: 32) {
            Text("Qui regarde ?").font(.largeTitle.bold())
            if let error { Text(error).foregroundStyle(.red) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 24)], spacing: 24) {
                ForEach(profiles) { p in
                    Button { session.choose(p) } label: {
                        VStack {
                            Text(String(p.name.prefix(1)).uppercased())
                                .font(.system(size: 44, weight: .bold))
                                .frame(width: 110, height: 110)
                                .background(Color(hex: p.color) ?? .gray, in: RoundedRectangle(cornerRadius: 16))
                                .foregroundStyle(.white)
                            Text(p.name).foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 600)
        }
        .padding()
        .task {
            do { profiles = try await session.profiles() }
            catch { self.error = error.localizedDescription }
        }
    }
}

extension Color {
    init?(hex: String?) {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
