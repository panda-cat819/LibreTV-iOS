import SwiftUI

struct HomeView: View {
    let onOpenSettings: () -> Void

    @ObservedObject private var sourceManager = SourceManager.shared
    @ObservedObject private var historyManager = HistoryManager.shared

    @State private var selectedSourceID: String?
    @State private var latestVideos: [VideoItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var selectedSource: VideoSource? {
        if let id = selectedSourceID,
           let match = sourceManager.activeSources.first(where: { $0.id == id }) {
            return match
        }
        return sourceManager.activeSources.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !historyManager.items.isEmpty {
                        continueWatchingSection
                    }

                    if sourceManager.activeSources.isEmpty {
                        emptySourcesCard
                    } else {
                        latestUpdatesSection
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("LibreTV")
            .refreshable {
                await loadLatest()
            }
            .task(id: selectedSource?.id) {
                await loadLatest()
            }
        }
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("繼續觀看")
                    .font(.title3.bold())
                Spacer()
                Button("清除") {
                    historyManager.clearAll()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(historyManager.items.prefix(10)) { item in
                        NavigationLink {
                            if let group = item.video.playGroups.first(where: { $0.name == item.groupName }) ?? item.video.preferredPlayGroup {
                                PlayerScreenView(
                                    video: item.video,
                                    group: group,
                                    episodeIndex: min(item.episodeIndex, max(group.episodes.count - 1, 0))
                                )
                            } else {
                                VideoDetailView(video: item.video, variants: [item.video])
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                VideoCardView(video: item.video)
                                    .frame(width: 120)

                                ProgressView(value: item.progressRatio)
                                    .tint(.accentColor)
                                    .frame(width: 120)

                                Text("\(item.episodeTitle) · \(item.formattedPosition)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: 120, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var emptySourcesCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "tv.and.mediabox")
                .font(.system(size: 46))
                .foregroundStyle(Color.accentColor)

            Text("尚未設定點播片源")
                .font(.headline)

            Text("LibreTV iOS 為純單機 App，不內建任何版權影片。\n請前往「片源設定」新增 Apple CMS 接口，或直接匯入 LibreTV / TVBox 訂閱清單。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                onOpenSettings()
            } label: {
                Label("前往設定片源", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(24)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }

    private var latestUpdatesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最新上架")
                    .font(.title3.bold())
                Spacer()
                if sourceManager.activeSources.count > 1 {
                    Menu {
                        ForEach(sourceManager.activeSources) { source in
                            Button {
                                selectedSourceID = source.id
                            } label: {
                                HStack {
                                    Text(source.name)
                                    if selectedSource?.id == source.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(selectedSource?.name ?? "選擇片源")
                                .font(.subheadline)
                            Image(systemName: "chevron.down")
                                .font(.caption)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(.secondarySystemBackground))
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal)

            if isLoading && latestVideos.isEmpty {
                ProgressView("載入最新影片中…")
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else if let error = errorMessage, latestVideos.isEmpty {
                VStack(spacing: 10) {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("重試") {
                        Task { await loadLatest() }
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 12)], spacing: 16) {
                    ForEach(latestVideos) { video in
                        NavigationLink {
                            VideoDetailView(video: video, variants: [video])
                        } label: {
                            VideoCardView(video: video)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func loadLatest() async {
        guard let source = selectedSource else {
            latestVideos = []
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            latestVideos = try await AppleCMSClient.shared.fetchLatest(source: source, page: 1)
        } catch {
            errorMessage = "無法從 \(source.name) 取得列表：\(error.localizedDescription)"
        }
        isLoading = false
    }
}
