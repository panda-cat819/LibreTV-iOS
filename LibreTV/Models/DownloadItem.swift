import Foundation

enum DownloadState: String, Codable, Hashable {
    case queued
    case downloading
    case paused
    case completed
    case failed

    var displayLabel: String {
        switch self {
        case .queued: return "排隊中"
        case .downloading: return "下載中"
        case .paused: return "已暫停"
        case .completed: return "已下載"
        case .failed: return "下載失敗"
        }
    }
}

enum DownloadMediaKind: String, Codable, Hashable {
    case hls
    case directFile
}

struct DownloadItem: Identifiable, Codable, Hashable {
    let id: String
    let videoID: String
    let videoTitle: String
    let episodeTitle: String
    let episodeIndex: Int
    let sourceName: String
    let posterURL: String?
    let streamURL: String
    let mediaKind: DownloadMediaKind
    var state: DownloadState
    var progress: Double
    var fileSizeBytes: Int64
    /// Security-scoped or standard URL bookmark returned by AVAssetDownloadURLSession for .movpkg bundles.
    var bookmarkData: Data?
    /// Relative path inside Documents/Downloads/ for direct MP4 downloads.
    var relativeFilePath: String?
    var errorMessage: String?
    let createdAt: Date
    var completedAt: Date?

    var displayTitle: String {
        "\(videoTitle) · \(episodeTitle)"
    }

    var formattedSize: String {
        guard fileSizeBytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    /// Resolves the local file URL for offline playback.
    func resolveLocalURL() -> URL? {
        if mediaKind == .hls, let bookmarkData = bookmarkData {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        if let relativeFilePath = relativeFilePath {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            if let fileURL = docs?.appendingPathComponent(relativeFilePath),
               FileManager.default.fileExists(atPath: fileURL.path) {
                return fileURL
            }
        }
        return nil
    }
}
