import AVFoundation
import AVKit
import SwiftUI

@MainActor
protocol ManagedMediaPlayer: AnyObject {
    func stopImmediately()
}

/// Guarantees only ONE AVPlayer can ever output audio at a time across VOD, Offline, and Live TV.
@MainActor
final class ActivePlayerRegistry {
    static let shared = ActivePlayerRegistry()
    private weak var activePlayer: ManagedMediaPlayer?

    func activate(_ player: ManagedMediaPlayer) {
        if let existing = activePlayer, existing !== player {
            existing.stopImmediately()
        }
        activePlayer = player
    }

    func deactivate(_ player: ManagedMediaPlayer) {
        if activePlayer === player {
            activePlayer = nil
        }
    }
}

struct NativeVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    var onFullScreenChange: ((Bool) -> Void)? = nil
    var onPiPChange: ((Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onFullScreenChange: onFullScreenChange, onPiPChange: onPiPChange)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.delegate = context.coordinator
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        context.coordinator.onFullScreenChange = onFullScreenChange
        context.coordinator.onPiPChange = onPiPChange
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        var onFullScreenChange: ((Bool) -> Void)?
        var onPiPChange: ((Bool) -> Void)?

        init(onFullScreenChange: ((Bool) -> Void)?, onPiPChange: ((Bool) -> Void)?) {
            self.onFullScreenChange = onFullScreenChange
            self.onPiPChange = onPiPChange
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator
        ) {
            Task { @MainActor in
                self.onFullScreenChange?(true)
            }
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator
        ) {
            coordinator.animate(alongsideTransition: nil) { _ in
                Task { @MainActor in
                    self.onFullScreenChange?(false)
                }
            }
        }

        func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
            Task { @MainActor in
                self.onPiPChange?(true)
            }
        }

        func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
            Task { @MainActor in
                self.onPiPChange?(false)
            }
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }
    }
}

/// Owns the AVPlayer lifecycle: keeps playing during fullscreen/PiP, stops immediately on leaving view or starting another video.
@MainActor
final class PlayerController: ObservableObject, ManagedMediaPlayer {
    let player = AVPlayer()
    @Published var playbackRate: Float = 1.0
    @Published var isPlayingOffline = false
    @Published var statusText: String = ""
    @Published var skipBannerText: String?
    @Published var canUndoIntroSkip: Bool = false

    var isInFullScreen = false
    var isInPiP = false

    private var loadedKey: String?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?
    private var hasSkippedOutroForCurrent = false
    private var lastSavedTick = 0

    private var currentShowTitle: String = ""
    private var currentVideo: VideoItem?
    private var currentGroup: PlaySourceGroup?
    private var currentOfflineEpisode: DownloadItem?
    private var currentEpisodeIndex: Int = 0
    private var onEpisodeEnded: (() -> Void)?

    var currentSeconds: Double {
        let sec = CMTimeGetSeconds(player.currentTime())
        return sec.isFinite && sec >= 0 ? sec : 0
    }

    var currentDurationSeconds: Double {
        guard let item = player.currentItem else { return 0 }
        let dur = CMTimeGetSeconds(item.duration)
        return dur.isFinite && dur > 0 ? dur : 0
    }

    func loadIfNeeded(
        video: VideoItem?,
        group: PlaySourceGroup?,
        episodeIndex: Int,
        offlineEpisodes: [DownloadItem],
        onEpisodeEnded: @escaping () -> Void
    ) {
        let key: String
        if !offlineEpisodes.isEmpty, episodeIndex >= 0, episodeIndex < offlineEpisodes.count {
            key = "offline_\(offlineEpisodes[episodeIndex].id)"
        } else if let group = group, episodeIndex >= 0, episodeIndex < group.episodes.count {
            key = "stream_\(video?.id ?? "")_\(group.id)_\(episodeIndex)_\(group.episodes[episodeIndex].url)"
        } else {
            key = "empty"
        }

        guard loadedKey != key else { return }
        loadedKey = key

        // Stop any previously active player immediately so old audio NEVER leaks in the background
        ActivePlayerRegistry.shared.activate(self)

        self.currentVideo = video
        self.currentGroup = group
        self.currentEpisodeIndex = episodeIndex
        self.onEpisodeEnded = onEpisodeEnded
        self.hasSkippedOutroForCurrent = false
        self.lastSavedTick = 0
        self.skipBannerText = nil
        self.canUndoIntroSkip = false

        if !offlineEpisodes.isEmpty, episodeIndex >= 0, episodeIndex < offlineEpisodes.count {
            let offline = offlineEpisodes[episodeIndex]
            self.currentOfflineEpisode = offline
            self.currentShowTitle = offline.videoTitle
        } else {
            self.currentOfflineEpisode = nil
            self.currentShowTitle = video?.title ?? ""
        }

        cleanupObservers()
        statusText = ""

        var assetURL: URL?
        var resumeSeconds: Double = 0

        if let offline = currentOfflineEpisode {
            if let localURL = offline.resolveLocalURL() {
                assetURL = localURL
                isPlayingOffline = true
            }
            let saved = HistoryManager.shared.savedPosition(for: offline.videoTitle, episodeIndex: offline.episodeIndex)
            if saved > 5 {
                resumeSeconds = saved
            }
        } else if let group = group, episodeIndex >= 0, episodeIndex < group.episodes.count {
            let ep = group.episodes[episodeIndex]
            if let localItem = DownloadManager.shared.completedDownload(for: ep.url),
               let localURL = localItem.resolveLocalURL() {
                assetURL = localURL
                isPlayingOffline = true
            } else if let remoteURL = URL(string: ep.url) {
                assetURL = remoteURL
                isPlayingOffline = false
            }

            if let video = video {
                let saved = HistoryManager.shared.savedPosition(for: video.title, episodeIndex: episodeIndex)
                if saved > 5 {
                    resumeSeconds = saved
                }
            }
        }

        guard let finalURL = assetURL else {
            statusText = "無法載入影片網址，請嘗試切換其他線路"
            return
        }

        let asset: AVURLAsset
        if isPlayingOffline {
            asset = AVURLAsset(url: finalURL)
        } else {
            asset = AVURLAsset(url: finalURL, options: [
                "AVURLAssetHTTPHeaderFieldsKey": [
                    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
                ]
            ])
        }

        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)

        let skipRule = SkipManager.shared.rule(for: currentShowTitle)
        if resumeSeconds > 0 {
            let target = CMTime(seconds: resumeSeconds, preferredTimescale: 600)
            player.seek(to: target)
            statusText = "已續播上次觀看位置 \(WatchHistoryItem.formatTime(resumeSeconds))"
        } else if SkipManager.shared.globalAutoSkipEnabled && skipRule.isEnabled && skipRule.introSeconds > 2 {
            let target = CMTime(seconds: skipRule.introSeconds, preferredTimescale: 600)
            player.seek(to: target)
            showSkipBanner(
                "已自動跳過片頭 \(WatchHistoryItem.formatTime(skipRule.introSeconds))",
                allowUndo: true
            )
        }

        player.play()
        player.rate = playbackRate

        let interval = CMTime(seconds: 1, preferredTimescale: 1)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePeriodicTick()
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onEpisodeEnded?()
            }
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.saveProgress()
            }
        }
    }

    func stopImmediately() {
        saveProgress()
        cleanupObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        loadedKey = nil
        ActivePlayerRegistry.shared.deactivate(self)
    }

    func undoIntroSkip() {
        player.seek(to: .zero)
        skipBannerText = nil
        canUndoIntroSkip = false
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        if player.timeControlStatus == .playing {
            player.rate = rate
        }
    }

    func saveProgress() {
        guard let currentItem = player.currentItem else { return }
        let pos = CMTimeGetSeconds(player.currentTime())
        let dur = CMTimeGetSeconds(currentItem.duration)
        guard pos.isFinite && pos > 1 else { return }
        let safeDur = dur.isFinite ? dur : 0

        if let video = currentVideo,
           let group = currentGroup,
           currentEpisodeIndex >= 0,
           currentEpisodeIndex < group.episodes.count {
            let ep = group.episodes[currentEpisodeIndex]
            HistoryManager.shared.record(
                video: video,
                groupName: group.name,
                episodeIndex: currentEpisodeIndex,
                episodeTitle: ep.title,
                positionSeconds: pos,
                durationSeconds: safeDur
            )
        } else if let offline = currentOfflineEpisode {
            HistoryManager.shared.recordOfflineProgress(
                videoID: offline.videoID,
                videoTitle: offline.videoTitle,
                posterURL: offline.posterURL,
                sourceName: offline.sourceName,
                streamURL: offline.streamURL,
                episodeIndex: offline.episodeIndex,
                episodeTitle: offline.episodeTitle,
                positionSeconds: pos,
                durationSeconds: safeDur
            )
        }
    }

    private func handlePeriodicTick() {
        lastSavedTick += 1
        if lastSavedTick >= 5 {
            lastSavedTick = 0
            saveProgress()
        }

        guard !hasSkippedOutroForCurrent,
              SkipManager.shared.globalAutoSkipEnabled,
              !currentShowTitle.isEmpty else {
            return
        }
        let rule = SkipManager.shared.rule(for: currentShowTitle)
        guard rule.isEnabled && rule.outroSeconds > 2 else { return }

        let dur = currentDurationSeconds
        let pos = currentSeconds
        if dur > 60 && pos >= (dur - rule.outroSeconds) {
            hasSkippedOutroForCurrent = true
            showSkipBanner("已自動跳過片尾", allowUndo: false)
            onEpisodeEnded?()
        }
    }

    private func showSkipBanner(_ text: String, allowUndo: Bool) {
        skipBannerText = text
        canUndoIntroSkip = allowUndo
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if skipBannerText == text {
                skipBannerText = nil
                canUndoIntroSkip = false
            }
        }
    }

    private func cleanupObservers() {
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
            timeObserver = nil
        }
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let resignObserver = resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }

    deinit {
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
        }
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let resignObserver = resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

struct PlayerScreenView: View {
    let video: VideoItem?
    let group: PlaySourceGroup?
    let offlineEpisodes: [DownloadItem]
    @State private var currentEpisodeIndex: Int

    @StateObject private var controller = PlayerController()
    @ObservedObject private var downloadManager = DownloadManager.shared
    @ObservedObject private var skipManager = SkipManager.shared
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showSkipSheet = false

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var isLandscape: Bool {
        verticalSizeClass == .compact
    }

    init(video: VideoItem, group: PlaySourceGroup, episodeIndex: Int) {
        self.video = video
        self.group = group
        self.offlineEpisodes = []
        self._currentEpisodeIndex = State(initialValue: episodeIndex)
    }

    init(offlineEpisodes: [DownloadItem], startIndex: Int = 0) {
        self.video = nil
        self.group = nil
        self.offlineEpisodes = offlineEpisodes
        self._currentEpisodeIndex = State(initialValue: min(max(startIndex, 0), max(offlineEpisodes.count - 1, 0)))
    }

    init(offlineDownload: DownloadItem) {
        self.init(offlineEpisodes: [offlineDownload], startIndex: 0)
    }

    private var isOfflinePlaylistMode: Bool {
        !offlineEpisodes.isEmpty
    }

    private var totalEpisodeCount: Int {
        isOfflinePlaylistMode ? offlineEpisodes.count : (group?.episodes.count ?? 0)
    }

    private var showTitle: String {
        if isOfflinePlaylistMode, currentEpisodeIndex < offlineEpisodes.count {
            return offlineEpisodes[currentEpisodeIndex].videoTitle
        }
        return video?.title ?? ""
    }

    private var currentEpisode: Episode? {
        guard let group = group,
              currentEpisodeIndex >= 0,
              currentEpisodeIndex < group.episodes.count else {
            return nil
        }
        return group.episodes[currentEpisodeIndex]
    }

    private var navTitle: String {
        if isOfflinePlaylistMode, currentEpisodeIndex < offlineEpisodes.count {
            return offlineEpisodes[currentEpisodeIndex].displayTitle
        }
        if let video = video, let ep = currentEpisode {
            return "\(video.title) · \(ep.title)"
        }
        return video?.title ?? "播放器"
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                NativeVideoPlayer(
                    player: controller.player,
                    onFullScreenChange: { active in
                        controller.isInFullScreen = active
                    },
                    onPiPChange: { active in
                        controller.isInPiP = active
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: isLandscape ? .infinity : nil)
                .aspectRatio(isLandscape ? nil : (16 / 9), contentMode: .fit)
                .background(Color.black)

                if controller.isPlayingOffline && !isLandscape {
                    Label("離線播放", systemImage: "checkmark.icloud.fill")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial)
                        .foregroundStyle(.green)
                        .clipShape(Capsule())
                        .padding(10)
                }
            }
            .ignoresSafeArea(isLandscape ? .all : [])

            if !isLandscape {
                if let banner = controller.skipBannerText {
                    HStack {
                        Label(banner, systemImage: "forward.frame.fill")
                            .font(.caption.bold())
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                        if controller.canUndoIntroSkip {
                            Button("撤銷") {
                                controller.undoIntroSkip()
                            }
                            .font(.caption.bold())
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.1))
                }

                // Playback toolbar
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        if totalEpisodeCount > 1 {
                            Button {
                                playEpisode(at: currentEpisodeIndex - 1)
                            } label: {
                                Label("上一集", systemImage: "backward.end.fill")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }
                            .disabled(currentEpisodeIndex <= 0)

                            Button {
                                playEpisode(at: currentEpisodeIndex + 1)
                            } label: {
                                Label("下一集", systemImage: "forward.end.fill")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }
                            .disabled(currentEpisodeIndex >= totalEpisodeCount - 1)
                        }

                        Menu {
                            ForEach(rates, id: \.self) { rate in
                                Button {
                                    controller.setRate(rate)
                                } label: {
                                    HStack {
                                        Text(String(format: "%.2gx", rate))
                                        if controller.playbackRate == rate {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label(String(format: "%.2gx", controller.playbackRate), systemImage: "speedometer")
                                .font(.caption.monospacedDigit())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(.secondarySystemBackground))
                                .clipShape(Capsule())
                        }

                        if !showTitle.isEmpty {
                            let hasRule = skipManager.rule(for: showTitle).hasActiveRule
                            Button {
                                showSkipSheet = true
                            } label: {
                                Label(hasRule ? "跳過已設" : "跳過片頭/尾", systemImage: "forward.frame")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(hasRule ? Color.accentColor.opacity(0.18) : Color(.secondarySystemBackground))
                                    .foregroundStyle(hasRule ? Color.accentColor : .primary)
                                    .clipShape(Capsule())
                            }
                        }

                        if let video = video, let ep = currentEpisode {
                            downloadActionButton(video: video, episode: ep)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }
                .background(Color(.systemBackground))

                Divider()

                if !controller.statusText.isEmpty {
                    Text(controller.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }

                if isOfflinePlaylistMode {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("離線劇集播放清單（共 \(offlineEpisodes.count) 集）")
                                    .font(.subheadline.bold())
                                Spacer()
                                Label("自動連播", systemImage: "infinity")
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                            }

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                                ForEach(Array(offlineEpisodes.enumerated()), id: \.element.id) { idx, ep in
                                    let isCurrent = idx == currentEpisodeIndex
                                    Button {
                                        playEpisode(at: idx)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(ep.episodeTitle)
                                                .lineLimit(1)
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption2)
                                                .foregroundStyle(isCurrent ? .white : .green)
                                        }
                                        .font(.caption.weight(isCurrent ? .bold : .regular))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 6)
                                        .background(isCurrent ? Color.accentColor : Color(.secondarySystemBackground))
                                        .foregroundStyle(isCurrent ? .white : .primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }
                        .padding()
                    }
                } else if let group = group {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                            ForEach(Array(group.episodes.enumerated()), id: \.element.id) { idx, ep in
                                let isCurrent = idx == currentEpisodeIndex
                                let isDownloaded = downloadManager.completedDownload(for: ep.url) != nil
                                Button {
                                    playEpisode(at: idx)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(ep.title)
                                            .lineLimit(1)
                                        if isDownloaded {
                                            Image(systemName: "arrow.down.circle.fill")
                                                .font(.caption2)
                                                .foregroundStyle(isCurrent ? .white : .green)
                                        }
                                    }
                                    .font(.caption.weight(isCurrent ? .bold : .regular))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 6)
                                    .background(isCurrent ? Color.accentColor : Color(.secondarySystemBackground))
                                    .foregroundStyle(isCurrent ? .white : .primary)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                        .padding()
                    }
                } else {
                    Spacer()
                }
            }
        }
        .background(isLandscape ? Color.black : Color(.systemBackground))
        .navigationTitle(navTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
        .toolbar(isLandscape ? .hidden : .visible, for: .tabBar)
        .statusBarHidden(isLandscape)
        .sheet(isPresented: $showSkipSheet) {
            SkipRuleEditorSheet(
                showTitle: showTitle,
                currentSeconds: controller.currentSeconds,
                durationSeconds: controller.currentDurationSeconds
            )
            .presentationDetents([.medium])
        }
        .onAppear {
            loadCurrentEpisode()
        }
        .onDisappear {
            controller.saveProgress()
            // Stop audio immediately when popping back, while keeping playback alive for fullscreen & PiP!
            if !controller.isInFullScreen && !controller.isInPiP {
                controller.stopImmediately()
            }
        }
    }

    @ViewBuilder
    private func downloadActionButton(video: VideoItem, episode: Episode) -> some View {
        if let existing = downloadManager.item(for: episode.url) {
            switch existing.state {
            case .completed:
                Label("已離線", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            case .downloading, .queued:
                HStack(spacing: 4) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("\(Int(existing.progress * 100))%")
                        .font(.caption.monospacedDigit())
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            case .paused, .failed:
                Button {
                    downloadManager.retry(existing)
                } label: {
                    Label("重試", systemImage: "arrow.clockwise")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(.secondarySystemBackground))
                        .clipShape(Capsule())
                }
            }
        } else {
            Button {
                downloadManager.enqueue(video: video, episode: episode)
            } label: {
                Label("下載", systemImage: "arrow.down.circle")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(Capsule())
            }
        }
    }

    private func playEpisode(at index: Int) {
        guard index >= 0, index < totalEpisodeCount else { return }
        controller.saveProgress()
        currentEpisodeIndex = index
        loadCurrentEpisode()
    }

    private func loadCurrentEpisode() {
        controller.loadIfNeeded(
            video: video,
            group: group,
            episodeIndex: currentEpisodeIndex,
            offlineEpisodes: offlineEpisodes
        ) {
            if self.currentEpisodeIndex + 1 < self.totalEpisodeCount {
                self.playEpisode(at: self.currentEpisodeIndex + 1)
            }
        }
    }
}

struct SkipRuleEditorSheet: View {
    let showTitle: String
    let currentSeconds: Double
    let durationSeconds: Double

    @ObservedObject private var skipManager = SkipManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var introSeconds: Double = 0
    @State private var outroSeconds: Double = 0
    @State private var isEnabled: Bool = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("對此劇啟用自動跳過", isOn: $isEnabled)
                } header: {
                    Text(showTitle)
                } footer: {
                    Text("設定會自動套用到本劇所有集數（含換源與離線播放）。")
                }

                Section("片頭跳過時間") {
                    HStack {
                        Text("開頭跳過")
                        Spacer()
                        Text(WatchHistoryItem.formatTime(introSeconds))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                    }
                    Stepper("調整秒數（每次 15 秒）", value: $introSeconds, in: 0...600, step: 15)
                    Button {
                        introSeconds = floor(currentSeconds)
                    } label: {
                        Label("設目前播放進度 (\(WatchHistoryItem.formatTime(currentSeconds))) 為片頭結束", systemImage: "scope")
                    }
                }

                Section("片尾跳過時間") {
                    HStack {
                        Text("結尾提前跳過")
                        Spacer()
                        Text(WatchHistoryItem.formatTime(outroSeconds))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                    }
                    Stepper("調整秒數（每次 15 秒）", value: $outroSeconds, in: 0...600, step: 15)
                    if durationSeconds > 60 {
                        let remaining = max(0, floor(durationSeconds - currentSeconds))
                        Button {
                            outroSeconds = remaining
                        } label: {
                            Label("設目前位置 (剩餘 \(WatchHistoryItem.formatTime(remaining))) 為片尾開始", systemImage: "scope")
                        }
                    }
                }

                Section {
                    Button("清除本劇跳過設定", role: .destructive) {
                        skipManager.clearRule(for: showTitle)
                        dismiss()
                    }
                }
            }
            .navigationTitle("自動跳過片頭 / 片尾")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        let rule = SkipRule(
                            introSeconds: introSeconds,
                            outroSeconds: outroSeconds,
                            isEnabled: isEnabled
                        )
                        skipManager.setRule(rule, for: showTitle)
                        dismiss()
                    }
                }
            }
            .onAppear {
                let existing = skipManager.rule(for: showTitle)
                introSeconds = existing.introSeconds
                outroSeconds = existing.outroSeconds
                isEnabled = existing.isEnabled
            }
        }
    }
}
