import Combine
import SwiftUI

struct HomeView: View {
    let onOpenSettings: () -> Void

    @ObservedObject private var sourceManager = SourceManager.shared
    @ObservedObject private var historyManager = HistoryManager.shared
    @ObservedObject private var favoritesManager = FavoritesManager.shared

    @State private var selectedSourceID: String? = nil // nil = 全部資源（預設）
    @State private var selectedCategory: ExploreCategory = .latest
    @State private var selectedSort: ExploreSortOrder = .latest
    @State private var videos: [AggregatedVideo] = []
    @State private var bannerVideos: [AggregatedVideo] = []
    @State private var bannerIndex = 0
    @State private var currentPage = 1
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
    private let bannerTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    private var selectedSource: VideoSource? {
        guard let id = selectedSourceID else { return nil }
        return sourceManager.activeSources.first(where: { $0.id == id })
    }

    private var targetSources: [VideoSource] {
        if let single = selectedSource {
            return [single]
        }
        return sourceManager.activeSources
    }

    private var loadTaskKey: String {
        "\(selectedSource?.id ?? "ALL")_\(selectedCategory.rawValue)_\(selectedSort.rawValue)_\(sourceManager.activeSources.count)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !bannerVideos.isEmpty {
                        heroBannerSection
                    }

                    if !favoritesManager.favoriteVideos.isEmpty {
                        favoritesSection
                    }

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
                if !sourceManager.activeSources.isEmpty {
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
            .onReceive(bannerTimer) { _ in
                guard bannerVideos.count > 1 else { return }
                withAnimation(.easeInOut(duration: 0.4)) {
                    bannerIndex = (bannerIndex + 1) % bannerVideos.count
                }
            }
        }
    }

    // MARK: - Hero Featured Banner Carousel

    private var heroBannerSection: some View {
        TabView(selection: $bannerIndex) {
            ForEach(Array(bannerVideos.enumerated()), id: \.element.id) { idx, agg in
                NavigationLink {
                    VideoDetailView(video: agg.primary, variants: agg.variants)
                } label: {
                    heroBannerCard(agg.primary)
                }
                .buttonStyle(.plain)
                .tag(idx)
                .padding(.horizontal, 16)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: 204)
    }

    private func heroBannerCard(_ video: VideoItem) -> some View {
        ZStack {
            // Ambient blurred backdrop
            Color(.secondarySystemBackground)
                .overlay {
                    if let urlStr = video.posterURL, let url = URL(string: urlStr) {
                        AsyncImage(url: url) { image in
                            image
                                .resizable()
                                .scaledToFill()
                                .blur(radius: 18)
                                .scaleEffect(1.15)
                        } placeholder: {
                            Color.accentColor.opacity(0.25)
                        }
                    }
                }
                .overlay(
                    LinearGradient(
                        colors: [.black.opacity(0.35), .black.opacity(0.82)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            HStack(spacing: 14) {
                // Crisp 2:3 mini poster
                Color.black.opacity(0.25)
                    .frame(width: 96, height: 142)
                    .overlay {
                        if let urlStr = video.posterURL, let url = URL(string: urlStr) {
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                ProgressView()
                            }
                        } else {
                            Image(systemName: "film")
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 3)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Label("精選推薦", systemImage: "sparkles")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())

                        if let remarks = video.remarks, !remarks.isEmpty {
                            Text(remarks)
                                .font(.caption2.bold())
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                        }
                    }

                    Text(video.title)
                        .font(.headline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    let meta = [video.year, video.area, video.category]
                        .compactMap { $0 }
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 6) {
                        Label("立即觀看", systemImage: "play.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.white)
                            .foregroundStyle(.black)
                            .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
        .frame(height: 180)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Favorites / Watchlist Section

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("我的收藏 / 追劇清單", systemImage: "heart.fill")
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(favoritesManager.favoriteVideos.count) 部")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(favoritesManager.favoriteVideos) { video in
                        NavigationLink {
                            VideoDetailView(video: video, variants: [video])
                        } label: {
                            VideoCardView(video: video)
                                .frame(width: 108)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                favoritesManager.removeVideo(video)
                            } label: {
                                Label("移出收藏", systemImage: "heart.slash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var sourcePickerMenu: some View {
        Menu {
            Button {
                selectedSourceID = nil
            } label: {
                HStack {
                    Text("全部資源（整合）")
                    if selectedSource == nil {
                        Image(systemName: "checkmark")
                    }
                }
            }
            Divider()
            ForEach(sourceManager.activeSources) { source in
                Button {
                    selectedSourceID = source.id
                } label: {
                    HStack {
                        let speedText: String = {
                            guard let ms = sourceManager.latencyMap[source.id] else { return "" }
                            return ms < 0 ? " · 逾時" : " · \(ms)ms"
                        }()
                        Text("\(source.name)\(speedText)")
                        if selectedSource?.id == source.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selectedSource?.name ?? "全部資源")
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
                Button("清除全部") {
                    historyManager.clearAll()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(historyManager.items.prefix(20)) { item in
                        let hasLiveSource = sourceManager.activeSources.contains(where: { $0.id == item.video.sourceID })
                        let localOfflineEps = DownloadManager.shared.items
                            .filter {
                                $0.state == .completed &&
                                $0.videoTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ==
                                item.video.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            }
                            .sorted { $0.episodeIndex < $1.episodeIndex }

                        ZStack(alignment: .topTrailing) {
                            NavigationLink {
                                if item.video.sourceID == "offline", !localOfflineEps.isEmpty {
                                    let idx = localOfflineEps.firstIndex(where: { $0.episodeIndex == item.episodeIndex }) ?? 0
                                    PlayerScreenView(offlineEpisodes: localOfflineEps, startIndex: idx)
                                } else if hasLiveSource,
                                          let group = item.video.playGroups.first(where: { $0.name == item.groupName }) ?? item.video.preferredPlayGroup {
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

                            Button {
                                historyManager.remove(item)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 20))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, Color.black.opacity(0.65))
                            }
                            .buttonStyle(.plain)
                            .padding(4)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                historyManager.remove(item)
                            } label: {
                                Label("刪除此觀看紀錄", systemImage: "trash")
                            }
                        }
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
        VStack(alignment: .leading, spacing: 12) {
            // Category pills: 最新上架 / 動漫 / 電影 / 電視劇 / 綜藝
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

            // Sort bar (最近更新 / 最熱門) + Source scope hint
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
                            .padding(.vertical, 5)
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
                Text(selectedSource == nil ? "整合前 \(min(sourceManager.activeSources.count, 6)) 源 · 年份優先" : selectedSource!.name)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
                    ForEach(videos) { agg in
                        NavigationLink {
                            VideoDetailView(video: agg.primary, variants: agg.variants)
                        } label: {
                            VideoCardView(
                                video: agg.primary,
                                sourceCountBadge: agg.sourceCount > 1 ? agg.sourceCount : nil
                            )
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
        let srcs = targetSources
        guard !srcs.isEmpty else {
            videos = []
            bannerVideos = []
            return
        }
        isLoading = true
        errorMessage = nil
        currentPage = 1
        do {
            let fetched = try await AppleCMSClient.shared.fetchExplore(
                sources: srcs,
                category: selectedCategory,
                sort: selectedSort,
                page: 1
            )
            videos = fetched
            let withPosters = fetched.filter { $0.primary.posterURL != nil }
            bannerVideos = Array((withPosters.isEmpty ? fetched : withPosters).prefix(5))
            bannerIndex = 0
        } catch {
            let srcLabel = selectedSource?.name ?? "全部資源"
            errorMessage = "無法從 \(srcLabel) 取得「\(selectedCategory.rawValue)」：\(error.localizedDescription)"
        }
        isLoading = false
    }

    private func loadMore() async {
        let srcs = targetSources
        guard !srcs.isEmpty, !isLoadingMore else { return }
        isLoadingMore = true
        let nextPage = currentPage + 1
        if let batch = try? await AppleCMSClient.shared.fetchExplore(
            sources: srcs,
            category: selectedCategory,
            sort: selectedSort,
            page: nextPage
        ), !batch.isEmpty {
            let existingKeys = Set(videos.map { $0.normalizedTitle })
            let uniqueNew = batch.filter { !existingKeys.contains($0.normalizedTitle) }
            if !uniqueNew.isEmpty {
                videos.append(contentsOf: uniqueNew)
                currentPage = nextPage
            }
        }
        isLoadingMore = false
    }
}
