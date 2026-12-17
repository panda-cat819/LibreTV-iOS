import SwiftUI

struct VideoCardView: View {
    let video: VideoItem
    var sourceCountBadge: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Fixed 2:3 layout container so varying poster aspect ratios NEVER overflow or overlap text
            Color(.secondarySystemBackground)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay {
                    posterImage
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.78)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 44)
                }
                .overlay(alignment: .bottomLeading) {
                    if let remarks = video.remarks, !remarks.isEmpty {
                        Text(remarks)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let count = sourceCountBadge, count > 1 {
                        Text("\(count) 源")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.92))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                            .padding(5)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(video.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(video.sourceName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
    }

    @ViewBuilder
    private var posterImage: some View {
        if let urlString = video.posterURL, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                case .failure:
                    placeholder
                case .empty:
                    ProgressView()
                        .scaleEffect(0.8)
                @unknown default:
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        Image(systemName: "film")
            .font(.title3)
            .foregroundStyle(.tertiary)
    }
}
