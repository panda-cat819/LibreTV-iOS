import SwiftUI

struct VideoDetailView: View {
    @State private var currentVideo: VideoItem
    let variants: [VideoItem]

    @ObservedObject private var downloadManager = DownloadManager.shared
    @ObservedObject private var favoritesManager = FavoritesManager.shared
    @ObservedObject private var historyManager = HistoryManager.shared
    @State private var selectedGroupIndex = 0
    @State private var isBatchDownloadMode = false
    @State private var selectedEpisodeIDs: Set<String> = []
    @State private var isRefreshingDetail = false
    @State private var toastMessage: String?

    init(video: VideoItem, variants: [VideoItem]) {
        self._currentVideo = State(initialValue: video)
        self.variants = variants.isEmpty ? [video] : variants
    }

    private var activeGroup: PlaySourceGroup? {
        guard !currentVideo.playGroups.isEmpty else { return nil }
        let safeIdx = min(selectedGroupIndex, currentVideo.playGroups.count - 1)
        return currentVideo.playGroups[safeIdx]
    }

    private var savedRecord: ShowPlaybackRecord? {
        historyManager.showRecord(for: currentVideo.title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection

                if variants.count > 1 {
                    sourceSwitcherSection
                }

                if currentVideo.playGroups.count > 1 {
                    playGroupPickerSection
                }

                episodesSection

                if let synopsis = currentVideo.synopsis, !synopsis.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("劇情簡介")
                            .font(.headline)
                        Text(synopsis)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding()
        }
        .navigationTitle(currentVideo.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let isFav = favoritesManager.isFavorite(currentVideo)
                Button {
                    favoritesManager.toggle(currentVideo)
                    showToast(isFav ? "已移出收藏清單" : "已加入追劇收藏清單")
                } label: {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .foregroundStyle(isFav ? .pink : .primary)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = toastMessage {
                Text(toast)
                    .font(.subheadline.bold())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .shadow(radius: 4)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .task {
            await ensureFullDetailLoaded()
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 14) {
            if let urlStr = currentVideo.posterURL, let url = URL(string: urlStr) {
                Color(.secondarySystemBackground)
                    .frame(width: 112, height: 162)
                    .overlay {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            ProgressView()
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(currentVideo.title)
                    .font(.title3.bold())

                if let remarks = currentVideo.remarks {
                    Text(remarks)
                        .font(.caption.bold())
                        .foregroundStyle(Color.accentColor)
                }

                let meta = [currentVideo.year, currentVideo.area, currentVideo.category]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let record = savedRecord {
                    Label("上次看到：\(record.lastEpisodeTitle) · \(record.formattedLastTimecode)", systemImage: "clock.arrow.circlepath")
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                        .lineLimit(1)
                } else if let actors = currentVideo.actors, !actors.isEmpty {
                    Text("主演：\(actors)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    if let group = activeGroup, !group.episodes.isEmpty {
                        let resumeIdx = min(max(savedRecord?.lastEpisodeIndex ?? 0, 0), group.episodes.count - 1)
                        let buttonLabel: String = {
                            if let record = savedRecord {
                                return "續看 \(record.lastEpisodeTitle) · \(record.formattedLastTimecode)"
                            }
                            return "立即播放"
                        }()
                        NavigationLink {
                            PlayerScreenView(video: currentVideo, group: group, episodeIndex: resumeIdx)
                        } label: {
                            Label(buttonLabel, systemImage: "play.fill")
                                .font(.caption.bold())
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    let isFav = favoritesManager.isFavorite(currentVideo)
                    Button {
                        favoritesManager.toggle(currentVideo)
                        showToast(isFav ? "已移出收藏清單" : "已加入追劇收藏清單")
                    } label: {
                        Image(systemName: isFav ? "heart.fill" : "heart")
                            .font(.subheadline.bold())
                            .foregroundStyle(isFav ? .pink : .primary)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var sourceSwitcherSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("切換片源（共 \(variants.count) 個）")
                .font(.headline)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(variants) { variant in
                        let isSelected = variant.id == currentVideo.id
                        Button {
                            currentVideo = variant
                            selectedGroupIndex = 0
                            selectedEpisodeIDs.removeAll()
                        } label: {
                            Text(variant.sourceName)
                                .font(.caption.weight(isSelected ? .bold : .regular))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                                .foregroundStyle(isSelected ? .white : .primary)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    private var playGroupPickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("播放線路")
                .font(.headline)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(currentVideo.playGroups.enumerated()), id: \.element.id) { idx, group in
                        let isSelected = idx == selectedGroupIndex
                        Button {
                            selectedGroupIndex = idx
                            selectedEpisodeIDs.removeAll()
                        } label: {
                            HStack(spacing: 4) {
                                Text(group.name)
                                if group.isDirectPlayable {
                                    Image(systemName: "bolt.fill")
                                        .font(.caption2)
                                }
                            }
                            .font(.caption.weight(isSelected ? .bold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                            .foregroundStyle(isSelected ? .white : .primary)
                            .clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("選集與離線下載")
                    .font(.headline)

                Spacer()

                if let group = activeGroup, !group.episodes.isEmpty {
                    Button(isBatchDownloadMode ? "完成" : "批次下載") {
                        withAnimation {
                            isBatchDownloadMode.toggle()
                            selectedEpisodeIDs.removeAll()
                        }
                    }
                    .font(.subheadline)
                }
            }

            if isRefreshingDetail && (activeGroup?.episodes.isEmpty ?? true) {
                ProgressView("取得集數列表中…")
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else if let group = activeGroup, !group.episodes.isEmpty {
                if isBatchDownloadMode {
                    HStack(spacing: 12) {
                        Button("全選 (\(group.episodes.count))") {
                            selectedEpisodeIDs = Set(group.episodes.map { $0.id })
                        }
                        .font(.caption)

                        Spacer()

                        Button {
                            let chosen = group.episodes.filter { selectedEpisodeIDs.contains($0.id) }
                            if downloadManager.enqueueBatch(video: currentVideo, episodes: chosen) {
                                showToast("已將 \(chosen.count) 集加入離線下載佇列")
                            } else {
                                showToast("已開啟「僅限 Wi-Fi 下載」，請連線 Wi-Fi 後再試")
                            }
                            isBatchDownloadMode = false
                            selectedEpisodeIDs.removeAll()
                        } label: {
                            Label("下載所選 (\(selectedEpisodeIDs.count))", systemImage: "arrow.down.circle.fill")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedEpisodeIDs.isEmpty)
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 10)], spacing: 10) {
                    ForEach(Array(group.episodes.enumerated()), id: \.element.id) { idx, episode in
                        episodeCell(group: group, episode: episode, index: idx)
                    }
                }
            } else {
                Text("此片源暫無可播放的集數，請嘗試切換其他片源。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func episodeCell(group: PlaySourceGroup, episode: Episode, index: Int) -> some View {
        let dl = downloadManager.item(for: episode.url)
        let isSelected = selectedEpisodeIDs.contains(episode.id)

        if isBatchDownloadMode {
            Button {
                if isSelected {
                    selectedEpisodeIDs.remove(episode.id)
                } else {
                    selectedEpisodeIDs.insert(episode.id)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.caption)
                    Text(episode.title)
                        .font(.caption)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 8)
                .background(isSelected ? Color.accentColor.opacity(0.2) : Color(.secondarySystemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
        } else {
            let epProgress = historyManager.episodeProgress(for: currentVideo.title, episodeIndex: index)
            let isLastWatched = savedRecord?.lastEpisodeIndex == index

            HStack(spacing: 4) {
                NavigationLink {
                    PlayerScreenView(video: currentVideo, group: group, episodeIndex: index)
                } label: {
                    VStack(spacing: 2) {
                        Text(episode.title)
                            .font(.caption.weight(isLastWatched ? .bold : .medium))
                            .foregroundStyle(isLastWatched ? Color.accentColor : .primary)
                            .lineLimit(1)
                        if let prog = epProgress, prog.positionSeconds > 5 {
                            Text(prog.formattedPosition)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(isLastWatched ? Color.accentColor : .secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, epProgress != nil ? 6 : 10)
                    .padding(.leading, 8)
                }
                .buttonStyle(.plain)

                Button {
                    if dl == nil {
                        if downloadManager.enqueue(video: currentVideo, episode: episode) {
                            showToast("開始背景下載：\(episode.title)")
                        } else {
                            showToast("已開啟「僅限 Wi-Fi 下載」，請連線 Wi-Fi 後再試")
                        }
                    } else if let existing = dl, existing.state == .failed || existing.state == .paused {
                        downloadManager.retry(existing)
                    }
                } label: {
                    downloadIcon(for: dl)
                        .padding(.trailing, 8)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }
            .background(isLastWatched ? Color.accentColor.opacity(0.12) : Color(.secondarySystemBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isLastWatched ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.2)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func downloadIcon(for item: DownloadItem?) -> some View {
        switch item?.state {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .downloading, .queued:
            ProgressView()
                .scaleEffect(0.65)
        case .paused, .failed:
            Image(systemName: "exclamationmark.arrow.circlepath")
                .font(.caption)
                .foregroundStyle(.orange)
        case nil:
            Image(systemName: "arrow.down.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func ensureFullDetailLoaded() async {
        guard currentVideo.playGroups.isEmpty else { return }
        guard let source = SourceManager.shared.sources.first(where: { $0.id == currentVideo.sourceID }) else {
            return
        }
        isRefreshingDetail = true
        if let full = try? await AppleCMSClient.shared.fetchDetail(source: source, vodID: currentVideo.vodID) {
            currentVideo = full
        }
        isRefreshingDetail = false
    }

    private func showToast(_ text: String) {
        withAnimation {
            toastMessage = text
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation {
                if toastMessage == text {
                    toastMessage = nil
                }
            }
        }
    }
}
