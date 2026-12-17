import AVFoundation
import Foundation
import SwiftUI

@MainActor
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()

    @Published var items: [DownloadItem] = []

    private var hlsSession: AVAssetDownloadURLSession!
    private var fileSession: URLSession!
    private var activeHLSTasks: [String: AVAssetDownloadTask] = [:]
    private var activeFileTasks: [String: URLSessionDownloadTask] = [:]

    private let storageKey = "libretv_downloads_v1"

    override init() {
        super.init()

        let hlsConfig = URLSessionConfiguration.background(withIdentifier: "com.libretv.ios.hls.downloads")
        hlsConfig.isDiscretionary = false
        hlsConfig.sessionSendsLaunchEvents = true
        self.hlsSession = AVAssetDownloadURLSession(
            configuration: hlsConfig,
            assetDownloadDelegate: self,
            delegateQueue: .main
        )

        let fileConfig = URLSessionConfiguration.background(withIdentifier: "com.libretv.ios.file.downloads")
        fileConfig.isDiscretionary = false
        fileConfig.sessionSendsLaunchEvents = true
        self.fileSession = URLSession(
            configuration: fileConfig,
            delegate: self,
            delegateQueue: .main
        )

        ensureDownloadsDirectory()
        load()
        reconcileInterruptedDownloads()
    }

    var activeDownloads: [DownloadItem] {
        items.filter { $0.state != .completed }
    }

    var completedDownloads: [DownloadItem] {
        items.filter { $0.state == .completed }
    }

    var totalStorageBytes: Int64 {
        items.reduce(0) { $0 + $1.fileSizeBytes }
    }

    var formattedTotalStorage: String {
        ByteCountFormatter.string(fromByteCount: totalStorageBytes, countStyle: .file)
    }

    func item(for streamURL: String) -> DownloadItem? {
        items.first { $0.streamURL == streamURL }
    }

    func completedDownload(for streamURL: String) -> DownloadItem? {
        items.first { $0.streamURL == streamURL && $0.state == .completed && $0.resolveLocalURL() != nil }
    }

    func enqueue(video: VideoItem, episode: Episode) {
        if let existing = item(for: episode.url) {
            if existing.state == .failed || existing.state == .paused {
                retry(existing)
            }
            return
        }

        let mediaKind: DownloadMediaKind = episode.isHLS ? .hls : .directFile
        let newItem = DownloadItem(
            id: UUID().uuidString,
            videoID: video.id,
            videoTitle: video.title,
            episodeTitle: episode.title,
            episodeIndex: episode.index,
            sourceName: video.sourceName,
            posterURL: video.posterURL,
            streamURL: episode.url,
            mediaKind: mediaKind,
            state: .queued,
            progress: 0,
            fileSizeBytes: 0,
            bookmarkData: nil,
            relativeFilePath: nil,
            errorMessage: nil,
            createdAt: Date(),
            completedAt: nil
        )

        items.insert(newItem, at: 0)
        save()
        startDownload(for: newItem)
    }

    func enqueueBatch(video: VideoItem, episodes: [Episode]) {
        for episode in episodes {
            enqueue(video: video, episode: episode)
        }
    }

    func pause(_ item: DownloadItem) {
        if let task = activeHLSTasks[item.id] {
            task.suspend()
        } else if let task = activeFileTasks[item.id] {
            task.suspend()
        }
        updateItem(id: item.id) { current in
            current.state = .paused
        }
    }

    func resume(_ item: DownloadItem) {
        if let task = activeHLSTasks[item.id] {
            task.resume()
            updateItem(id: item.id) { current in
                current.state = .downloading
            }
        } else if let task = activeFileTasks[item.id] {
            task.resume()
            updateItem(id: item.id) { current in
                current.state = .downloading
            }
        } else {
            retry(item)
        }
    }

    func retry(_ item: DownloadItem) {
        cancelRunningTask(id: item.id)
        updateItem(id: item.id) { current in
            current.state = .queued
            current.progress = 0
            current.errorMessage = nil
        }
        if let refreshed = items.first(where: { $0.id == item.id }) {
            startDownload(for: refreshed)
        }
    }

    func delete(_ item: DownloadItem) {
        cancelRunningTask(id: item.id)

        if let localURL = item.resolveLocalURL() {
            try? FileManager.default.removeItem(at: localURL)
        }
        items.removeAll { $0.id == item.id }
        save()
    }

    func deleteAllCompleted() {
        for item in completedDownloads {
            delete(item)
        }
    }

    private func startDownload(for item: DownloadItem) {
        guard let url = URL(string: item.streamURL) else {
            updateItem(id: item.id) { current in
                current.state = .failed
                current.errorMessage = "無效的影片串流網址"
            }
            return
        }

        if item.mediaKind == .hls {
            let asset = AVURLAsset(url: url, options: [
                "AVURLAssetHTTPHeaderFieldsKey": [
                    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
                ]
            ])
            guard let task = hlsSession.makeAssetDownloadTask(
                asset: asset,
                assetTitle: item.displayTitle,
                assetArtworkData: nil,
                options: [AVAssetDownloadTaskMinimumRequiredMediaBitrateKey: 265_000]
            ) else {
                updateItem(id: item.id) { current in
                    current.state = .failed
                    current.errorMessage = "無法建立 iOS HLS 下載任務"
                }
                return
            }
            task.taskDescription = item.id
            activeHLSTasks[item.id] = task
            updateItem(id: item.id) { current in
                current.state = .downloading
                current.errorMessage = nil
            }
            task.resume()
        } else {
            var request = URLRequest(url: url)
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                forHTTPHeaderField: "User-Agent"
            )
            let task = fileSession.downloadTask(with: request)
            task.taskDescription = item.id
            activeFileTasks[item.id] = task
            updateItem(id: item.id) { current in
                current.state = .downloading
                current.errorMessage = nil
            }
            task.resume()
        }
    }

    private func cancelRunningTask(id: String) {
        if let task = activeHLSTasks.removeValue(forKey: id) {
            task.cancel()
        }
        if let task = activeFileTasks.removeValue(forKey: id) {
            task.cancel()
        }
    }

    private func updateItem(id: String, mutate: (inout DownloadItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[idx])
        save()
    }

    private func ensureDownloadsDirectory() {
        let dir = downloadsDirectoryURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func downloadsDirectoryURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Downloads", isDirectory: true)
    }

    private func calculateDiskSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? Int64) ?? 0
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    private func reconcileInterruptedDownloads() {
        var changed = false
        for idx in items.indices {
            if items[idx].state == .downloading || items[idx].state == .queued {
                items[idx].state = .paused
                changed = true
            }
        }
        if changed { save() }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([DownloadItem].self, from: data) else {
            return
        }
        items = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

// MARK: - AVAssetDownloadDelegate (HLS .m3u8 native offline downloads)
extension DownloadManager: AVAssetDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        assetDownloadTask: AVAssetDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let itemID = assetDownloadTask.taskDescription else { return }
        let bookmark = try? location.bookmarkData()
        Task { @MainActor in
            let size = self.calculateDiskSize(at: location)
            self.updateItem(id: itemID) { current in
                current.bookmarkData = bookmark
                current.fileSizeBytes = size
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        assetDownloadTask: AVAssetDownloadTask,
        didLoad timeRange: CMTimeRange,
        totalTimeRangesLoaded loadedTimeRanges: [NSValue],
        timeRangeExpectedToLoad: CMTimeRange
    ) {
        guard let itemID = assetDownloadTask.taskDescription else { return }
        let expected = CMTimeGetSeconds(timeRangeExpectedToLoad.duration)
        guard expected.isFinite && expected > 0 else { return }

        var loadedSeconds: Double = 0
        for value in loadedTimeRanges {
            let range = value.timeRangeValue
            let sec = CMTimeGetSeconds(range.duration)
            if sec.isFinite && sec > 0 {
                loadedSeconds += sec
            }
        }
        let ratio = min(max(loadedSeconds / expected, 0), 1)
        Task { @MainActor in
            self.updateItem(id: itemID) { current in
                current.state = .downloading
                current.progress = ratio
            }
        }
    }
}

// MARK: - URLSessionDownloadDelegate (Direct MP4 downloads)
extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let itemID = downloadTask.taskDescription else { return }
        let ratio: Double = totalBytesExpectedToWrite > 0
            ? min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
            : 0
        Task { @MainActor in
            self.updateItem(id: itemID) { current in
                current.state = .downloading
                current.progress = ratio
                current.fileSizeBytes = totalBytesWritten
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let itemID = downloadTask.taskDescription else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let ext = downloadTask.originalRequest?.url?.pathExtension.isEmpty == false
            ? downloadTask.originalRequest!.url!.pathExtension
            : "mp4"
        let fileName = "\(itemID).\(ext)"
        let destination = dir.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: destination)

        do {
            try FileManager.default.moveItem(at: location, to: destination)
            let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path)
            let fileSize = (attrs?[.size] as? Int64) ?? 0
            Task { @MainActor in
                self.updateItem(id: itemID) { current in
                    current.relativeFilePath = "Downloads/\(fileName)"
                    current.fileSizeBytes = fileSize
                }
            }
        } catch {
            Task { @MainActor in
                self.updateItem(id: itemID) { current in
                    current.state = .failed
                    current.errorMessage = "儲存影片檔案失敗：\(error.localizedDescription)"
                }
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let itemID = task.taskDescription else { return }
        Task { @MainActor in
            self.activeHLSTasks.removeValue(forKey: itemID)
            self.activeFileTasks.removeValue(forKey: itemID)

            if let error = error as NSError? {
                if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
                    return
                }
                self.updateItem(id: itemID) { current in
                    current.state = .failed
                    current.errorMessage = error.localizedDescription
                }
            } else {
                self.updateItem(id: itemID) { current in
                    current.state = .completed
                    current.progress = 1.0
                    current.completedAt = Date()
                    current.errorMessage = nil
                }
            }
        }
    }
}
