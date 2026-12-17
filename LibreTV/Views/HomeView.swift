import SwiftUI

struct HomeView: View {
    let onOpenSettings: () -> Void

    @ObservedObject private var sourceManager = SourceManager.shared
    @ObservedObject private var historyManager = HistoryManager.shared

    @State private var selectedSourceID: String?
    @State private var selectedCategory: ExploreCategory = .latest
    @State private var selectedSort: ExploreSortOrder = .latest
    @State private var videos: [VideoItem] = []
    @State private var currentPage = 1
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    private var selectedSource: VideoSource? {
        if let id = selectedSourceID,
           let match = sourceManager.activeSources.first(where: { $0.id == id }) {
            return match
        }
        return sourceManager.activeSources.first
    }

    private var loadTaskKey: String {
        "\(selectedSource?.id ?? "none")_\(selectedCategory.rawValue)_\(selectedSort.rawValue)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !historyManager.items.isEmpty {
                        continueWatchingSection
                    }

                    if sourceManager.activeSources.isEmpty {
                        emptySourcesCard
                    } else {
                        exploreFeedSection
                    }
                }
                .padding(.vertical, 12)
            }
            .navigationTitle("PandaTV")
            .toolbar {
                if sourceManager.activeSources.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        sourcePickerMenu
                    }
                }
            }
            .refreshable {
                await loadInitial()
            }
            .task(id: loadTaskKey) {
                await loadInitial()
            }
        }
    }

    private var sourcePickerMenu: some View {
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
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(.secondarySystemBackground))
            .clipShape(Capsule())
        }
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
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
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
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
                                    .frame(width: 112)

                                ProgressView(value: item.progressRatio)
                                    .tint(.accentColor)
                                    .frame(width: 112)

                                Text("\(item.episodeTitle) · \(item.formattedPosition)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: 112, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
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

            Text("PandaTV 為純單機 App，不內建任何版權影片。\n請前往「片源設定」新增 Apple CMS 接口，或直接匯入 LibreTV / TVBox 訂閱清單。")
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
        .padding(.horizontal, 16)
    }

    private var exploreFeedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Category pills: 最新上架 / 電影 / 電視劇 / 綜藝 / 動漫
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(ExploreCategory.allCases) { category in
                        let isSelected = selectedCategory == category
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedCategory = category
                            }
                        } label: {
                            Label(category.rawValue, systemImage: category.systemImage)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                                .foregroundStyle(isSelected ? .white : .primary)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }

            // Sort bar: 最近更新 / 最熱門
            HStack(spacing: 8) {
                ForEach(ExploreSortOrder.allCases) { order in
                    let isSelected = selectedSort == order
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedSort = order
                        }
                    } label: {
                        Label(order.rawValue, systemImage: order.systemImage)
                            .font(.caption.weight(isSelected ? .bold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? Color.accentColor.opacity(0.6) : Color(.separator), lineWidth: 1)
                            )
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 16)

            if isLoading && videos.isEmpty {
                ProgressView("載入「\(selectedCategory.rawValue) · \(selectedSort.rawValue)」中…")
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else if let error = errorMessage, videos.isEmpty {
                VStack(spacing: 10) {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("重試") {
                        Task { await loadInitial() }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 18) {
                    ForEach(videos) { video in
                        NavigationLink {
                            VideoDetailView(video: video, variants: [video])
                        } label: {
                            VideoCardView(video: video)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)

                if !videos.isEmpty {
                    HStack {
                        Spacer()
                        if isLoadingMore {
                            ProgressView()
                                .padding(.vertical, 10)
                        } else {
                            Button {
                                Task { await loadMore() }
                            } label: {
                                Label("載入更多", systemImage: "arrow.down.circle")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private func loadInitial() async {
        guard let source = selectedSource else {
            videos = []
            return
        }
        isLoading = true
        errorMessage = nil
        currentPage = 1
        do {
            videos = try await AppleCMSClient.shared.fetchByCategory(
                source: source,
                category: selectedCategory,
                sort: selectedSort,
                page: 1
            )
        } catch {
            errorMessage = "無法從 \(source.name) 取得「\(selectedCategory.rawValue)」：\(error.localizedDescription)"
        }
        isLoading = false
    }

    private func loadMore() async {
        guard let source = selectedSource, !isLoadingMore else { return }
        isLoadingMore = true
        let nextPage = currentPage + 1
        if let batch = try? await AppleCMSClient.shared.fetchByCategory(
            source: source,
            category: selectedCategory,
            sort: selectedSort,
            page: nextPage
        ), !batch.isEmpty {
            let existingIDs = Set(videos.map { $0.id })
            let uniqueNew = batch.filter { !existingIDs.contains($0.id) }
            if !uniqueNew.isEmpty {
                videos.append(contentsOf: uniqueNew)
                currentPage = nextPage
            }
        }
        isLoadingMore = false
    }
}
