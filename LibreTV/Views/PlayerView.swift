import AVFoundation
import AVKit
import SwiftUI

struct NativeVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeCoordinator() -> Coordinator {
        Coordinator()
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
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }
    }
}

/// Owns the AVPlayer lifecycle so entering/exiting fullscreen or PiP NEVER pauses or clears the current item.
@MainActor
final class PlayerController: ObservableObject {
    let player = AVPlayer()
    @Published var playbackRate: Float = 1.0
    @Published var isPlayingOffline = false
    @Published var statusText: String = ""

    private var loadedKey: String?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    private var currentVideo: VideoItem?
    private var currentGroup: PlaySourceGroup?
    private var currentEpisodeIndex: Int = 0
    private var onEpisodeEnded: (() -> Void)?

    func loadIfNeeded(
        video: VideoItem?,
        group: PlaySourceGroup?,
        episodeIndex: Int,
        offlineDownload: DownloadItem?,
        onEpisodeEnded: @escaping () -> Void
    ) {
        let key: String
        if let offline = offlineDownload {
            key = "offline_\(offline.id)"
        } else if let group = group, episodeIndex >= 0, episodeIndex < group.episodes.count {
            key = "stream_\(video?.id ?? "")_\(group.id)_\(episodeIndex)_\(group.episodes[episodeIndex].url)"
        } else {
            key = "empty"
        }

        // Do NOT reload if we already loaded this exact episode (e.g. returning from fullscreen / PiP)
        guard loadedKey != key else { return }
        loadedKey = key

        self.currentVideo = video
        self.currentGroup = group
        self.currentEpisodeIndex = episodeIndex
        self.onEpisodeEnded = onEpisodeEnded

        cleanupObservers()
        statusText = ""

        var assetURL: URL?
        var resumeSeconds: Double = 0

        if let offline = offlineDownload, let localURL = offline.resolveLocalURL() {
            assetURL = localURL
            isPlayingOffline = true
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

            if let video = video,
               let history = HistoryManager.shared.entry(for: video.id),
               history.episodeIndex == episodeIndex,
               history.positionSeconds > 5 {
                resumeSeconds = history.positionSeconds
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

        if resumeSeconds > 0 {
            let target = CMTime(seconds: resumeSeconds, preferredTimescale: 600)
            player.seek(to: target)
            statusText = "已自動續播上次進度 \(WatchHistoryItem.formatTime(resumeSeconds))"
        }

        player.play()
        player.rate = playbackRate

        let interval = CMTime(seconds: 5, preferredTimescale: 1)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.saveProgress()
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
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        if player.timeControlStatus == .playing {
            player.rate = rate
        }
    }

    func saveProgress() {
        guard let video = currentVideo,
              let group = currentGroup,
              currentEpisodeIndex >= 0,
              currentEpisodeIndex < group.episodes.count,
              let currentItem = player.currentItem else {
            return
        }
        let ep = group.episodes[currentEpisodeIndex]
        let pos = CMTimeGetSeconds(player.currentTime())
        let dur = CMTimeGetSeconds(currentItem.duration)
        guard pos.isFinite && pos > 1 else { return }
        HistoryManager.shared.record(
            video: video,
            groupName: group.name,
            episodeIndex: currentEpisodeIndex,
            episodeTitle: ep.title,
            positionSeconds: pos,
            durationSeconds: dur.isFinite ? dur : 0
        )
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
    }

    deinit {
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
        }
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

struct PlayerScreenView: View {
    let video: VideoItem?
    let group: PlaySourceGroup?
    @State private var currentEpisodeIndex: Int
    let offlineDownload: DownloadItem?

    @StateObject private var controller = PlayerController()
    @ObservedObject private var downloadManager = DownloadManager.shared

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    init(video: VideoItem, group: PlaySourceGroup, episodeIndex: Int) {
        self.video = video
        self.group = group
        self._currentEpisodeIndex = State(initialValue: episodeIndex)
        self.offlineDownload = nil
    }

    init(offlineDownload: DownloadItem) {
        self.video = nil
        self.group = nil
        self._currentEpisodeIndex = State(initialValue: offlineDownload.episodeIndex)
        self.offlineDownload = offlineDownload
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
        if let offline = offlineDownload {
            return offline.displayTitle
        }
        if let video = video, let ep = currentEpisode {
            return "\(video.title) · \(ep.title)"
        }
        return video?.title ?? "播放器"
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                NativeVideoPlayer(player: controller.player)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .background(Color.black)

                if controller.isPlayingOffline {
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

            // Playback toolbar
            HStack(spacing: 12) {
                if let group = group, group.episodes.count > 1 {
                    Button {
                        playEpisode(at: currentEpisodeIndex - 1)
                    } label: {
                        Label("上一集", systemImage: "backward.end.fill")
                            .font(.subheadline)
                    }
                    .disabled(currentEpisodeIndex <= 0)

                    Button {
                        playEpisode(at: currentEpisodeIndex + 1)
                    } label: {
                        Label("下一集", systemImage: "forward.end.fill")
                            .font(.subheadline)
                    }
                    .disabled(currentEpisodeIndex >= group.episodes.count - 1)
                }

                Spacer()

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
                        .font(.subheadline.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(.secondarySystemBackground))
                        .clipShape(Capsule())
                }

                if let video = video, let ep = currentEpisode {
                    downloadActionButton(video: video, episode: ep)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(Color(.systemBackground))

            Divider()

            if !controller.statusText.isEmpty {
                Text(controller.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }

            // Episode list for quick switching
            if let group = group {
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
            } else if let offline = offlineDownload {
                VStack(alignment: .leading, spacing: 8) {
                    Text(offline.videoTitle)
                        .font(.headline)
                    Text("\(offline.episodeTitle) · \(offline.sourceName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if !offline.formattedSize.isEmpty {
                        Label("已儲存於本機 (\(offline.formattedSize))，無需網路即可播放", systemImage: "internaldrive")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                Spacer()
            } else {
                Spacer()
            }
        }
        .navigationTitle(navTitle)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            loadCurrentEpisode()
        }
        .onDisappear {
            // Only save progress here; do NOT pause/clear player because entering fullscreen triggers onDisappear!
            controller.saveProgress()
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
            case .downloading, .queued:
                HStack(spacing: 4) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("\(Int(existing.progress * 100))%")
                        .font(.caption.monospacedDigit())
                }
                .foregroundStyle(.secondary)
            case .paused, .failed:
                Button {
                    downloadManager.retry(existing)
                } label: {
                    Label("重試", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
            }
        } else {
            Button {
                downloadManager.enqueue(video: video, episode: episode)
            } label: {
                Label("下載", systemImage: "arrow.down.circle")
                    .font(.subheadline)
            }
        }
    }

    private func playEpisode(at index: Int) {
        guard let group = group, index >= 0, index < group.episodes.count else { return }
        controller.saveProgress()
        currentEpisodeIndex = index
        loadCurrentEpisode()
    }

    private func loadCurrentEpisode() {
        controller.loadIfNeeded(
            video: video,
            group: group,
            episodeIndex: currentEpisodeIndex,
            offlineDownload: offlineDownload
        ) {
            if let group = self.group, self.currentEpisodeIndex + 1 < group.episodes.count {
                self.playEpisode(at: self.currentEpisodeIndex + 1)
            }
        }
    }
}
