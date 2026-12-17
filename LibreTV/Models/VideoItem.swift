import Foundation

struct Episode: Identifiable, Codable, Hashable {
    var id: String { "\(index)_\(url)" }
    let title: String
    let url: String
    let index: Int

    var isHLS: Bool {
        let lower = url.lowercased()
        return lower.contains(".m3u8") || lower.contains("m3u8?")
    }

    var isDirectMedia: Bool {
        let lower = url.lowercased()
        return isHLS || lower.contains(".mp4") || lower.contains(".mov") || lower.contains(".m4v")
    }
}

struct PlaySourceGroup: Identifiable, Codable, Hashable {
    var id: String { name }
    let name: String
    let episodes: [Episode]

    var isDirectPlayable: Bool {
        episodes.first?.isDirectMedia ?? false
    }
}

struct VideoItem: Identifiable, Codable, Hashable {
    var id: String { "\(sourceID)_\(vodID)" }
    let vodID: String
    let sourceID: String
    let sourceName: String
    let title: String
    let posterURL: String?
    let remarks: String?
    let year: String?
    let area: String?
    let category: String?
    let actors: String?
    let director: String?
    let synopsis: String?
    var playGroups: [PlaySourceGroup]

    var preferredPlayGroup: PlaySourceGroup? {
        playGroups.first(where: { $0.isDirectPlayable }) ?? playGroups.first
    }

    var totalEpisodes: Int {
        preferredPlayGroup?.episodes.count ?? 0
    }
}

/// Groups identical video titles returned by different Apple CMS sources (cross-source aggregation).
struct AggregatedVideo: Identifiable, Hashable {
    var id: String { normalizedTitle }
    let normalizedTitle: String
    let primary: VideoItem
    let variants: [VideoItem]

    var sourceCount: Int { variants.count }
}

struct WatchHistoryItem: Identifiable, Codable, Hashable {
    var id: String { video.id }
    var video: VideoItem
    var groupName: String
    var episodeIndex: Int
    var episodeTitle: String
    var positionSeconds: Double
    var durationSeconds: Double
    var updatedAt: Date

    var progressRatio: Double {
        guard durationSeconds > 1 else { return 0 }
        return min(max(positionSeconds / durationSeconds, 0), 1)
    }

    var formattedPosition: String {
        Self.formatTime(positionSeconds)
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
