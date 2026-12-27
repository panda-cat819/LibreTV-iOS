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
    var hits: Int = 0
    var score: Double = 0
    var updatedTime: String? = nil
    var playGroups: [PlaySourceGroup]

    init(
        vodID: String,
        sourceID: String,
        sourceName: String,
        title: String,
        posterURL: String?,
        remarks: String?,
        year: String?,
        area: String?,
        category: String?,
        actors: String?,
        director: String?,
        synopsis: String?,
        hits: Int = 0,
        score: Double = 0,
        updatedTime: String? = nil,
        playGroups: [PlaySourceGroup]
    ) {
        self.vodID = vodID
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.title = title
        self.posterURL = posterURL
        self.remarks = remarks
        self.year = year
        self.area = area
        self.category = category
        self.actors = actors
        self.director = director
        self.synopsis = synopsis
        self.hits = hits
        self.score = score
        self.updatedTime = updatedTime
        self.playGroups = playGroups
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.vodID = try c.decode(String.self, forKey: .vodID)
        self.sourceID = try c.decode(String.self, forKey: .sourceID)
        self.sourceName = try c.decode(String.self, forKey: .sourceName)
        self.title = try c.decode(String.self, forKey: .title)
        self.posterURL = try c.decodeIfPresent(String.self, forKey: .posterURL)
        self.remarks = try c.decodeIfPresent(String.self, forKey: .remarks)
        self.year = try c.decodeIfPresent(String.self, forKey: .year)
        self.area = try c.decodeIfPresent(String.self, forKey: .area)
        self.category = try c.decodeIfPresent(String.self, forKey: .category)
        self.actors = try c.decodeIfPresent(String.self, forKey: .actors)
        self.director = try c.decodeIfPresent(String.self, forKey: .director)
        self.synopsis = try c.decodeIfPresent(String.self, forKey: .synopsis)
        self.hits = try c.decodeIfPresent(Int.self, forKey: .hits) ?? 0
        self.score = try c.decodeIfPresent(Double.self, forKey: .score) ?? 0
        self.updatedTime = try c.decodeIfPresent(String.self, forKey: .updatedTime)
        self.playGroups = try c.decodeIfPresent([PlaySourceGroup].self, forKey: .playGroups) ?? []
    }

    var releaseYearInt: Int {
        if let y = year {
            let digits = y.filter { $0.isNumber }
            if digits.count >= 4, let val = Int(digits.prefix(4)), val >= 1900 && val <= 2100 {
                return val
            }
        }
        if let t = updatedTime {
            let digits = t.filter { $0.isNumber }
            if digits.count >= 4, let val = Int(digits.prefix(4)), val >= 1900 && val <= 2100 {
                return val
            }
        }
        return 0
    }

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
