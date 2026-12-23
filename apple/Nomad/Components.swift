import SwiftUI

struct Poster: View {
    let path: String?
    var aspect: CGFloat = 2 / 3
    var placeholder = "film"

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                AsyncImage(url: path.map { API.shared.url($0) }) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { Rectangle().fill(.quaternary).overlay(Image(systemName: placeholder).foregroundStyle(.secondary)) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct PosterCard: View {
    let item: MediaItem
    var width: CGFloat? = nil
    var square = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Poster(path: item.posterPath, aspect: square ? 1 : 2 / 3, placeholder: square ? "music.note" : "film")
                .overlay(alignment: .bottom) {
                    if let p = item.progressPercent, p > 0 {
                        ProgressView(value: Double(p), total: 100).tint(.accentColor).padding(6)
                    }
                }
            Text(item.isEpisode ? (item.grandparentTitle ?? item.displayTitle) : item.displayTitle)
                .font(.caption.bold()).lineLimit(1)
            if let s = item.subtitle { Text(s).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(width: width)
    }
}

struct Shelf: View {
    let title: String
    let items: [MediaItem]
    var square = false

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading) {
                Text(title).font(.title3.bold()).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items) { item in
                            ItemLink(item: item) { PosterCard(item: item, width: 130, square: square) }
                                .contextMenu { SaveMenuButton(item: item) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}

struct ErrorRetry: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Chargement impossible", systemImage: "exclamationmark.triangle")
        } description: { Text(message) } actions: {
            Button("Réessayer", action: retry)
        }
    }
}
