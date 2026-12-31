import Foundation

struct EpisodeProgress: Codable, Hashable {
    var episodeIndex: Int
    var episodeTitle: String
    var positionSeconds: Double
    var durationSeconds: Double
    var updatedAt: Date

    var formattedPosition: String {
        WatchHistoryItem.formatTime(positionSeconds)
    }

    var formattedDuration: String {
        durationSeconds > 1 ? WatchHistoryItem.formatTime(durationSeconds) : ""
    }

    var progressRatio: Double {
        guard durationSeconds > 1 else { return 0 }
        return min(max(positionSeconds / durationSeconds, 0), 1)
    }
}

struct ShowPlaybackRecord: Codable, Hashable {
    var showTitle: String
    var lastEpisodeIndex: Int
    var lastEpisodeTitle: String
    var lastGroupName: String
    var lastPositionSeconds: Double
    var lastDurationSeconds: Double
    var episodePositions: [Int: EpisodeProgress]
    var updatedAt: Date

    var formattedLastTimecode: String {
        WatchHistoryItem.formatTime(lastPositionSeconds)
    }
}

@MainActor
final class HistoryManager: ObservableObject {
    static let shared = HistoryManager()

    @Published var items: [WatchHistoryItem] = []
    @Published var showRecords: [String: ShowPlaybackRecord] = [:]

    private let storageKey = "libretv_watch_history_v1"
    private let recordsKey = "pandatv_show_playback_records_v1"
    private let maxEntries = 100

    init() {
        load()
    }

    func normalizedKey(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Records progress for online VOD playback (updates both Continue Watching list and per-episode timecode map).
    func record(
        video: VideoItem,
        groupName: String,
        episodeIndex: Int,
        episodeTitle: String,
        positionSeconds: Double,
        durationSeconds: Double
    ) {
        let now = Date()
        let entry = WatchHistoryItem(
            video: video,
            groupName: groupName,
            episodeIndex: episodeIndex,
            episodeTitle: episodeTitle,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            updatedAt: now
        )
        let titleKey = normalizedKey(video.title)
        items.removeAll { $0.id == entry.id || normalizedKey($0.video.title) == titleKey }
        items.insert(entry, at: 0)
        if items.count > maxEntries {
            items = Array(items.prefix(maxEntries))
        }

        recordShowProgress(
            showTitle: video.title,
            groupName: groupName,
            episodeIndex: episodeIndex,
            episodeTitle: episodeTitle,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds
        )
    }

    /// Records progress for offline downloaded episodes into both Continue Watching history and per-episode timecodes.
    func recordOfflineProgress(
        videoID: String,
        videoTitle: String,
        posterURL: String?,
        sourceName: String,
        streamURL: String,
        episodeIndex: Int,
        episodeTitle: String,
        positionSeconds: Double,
        durationSeconds: Double
    ) {
        guard positionSeconds.isFinite && positionSeconds >= 1 else { return }
        let titleKey = normalizedKey(videoTitle)
        let existingEntry = items.first(where: { normalizedKey($0.video.title) == titleKey })
        let existingFav = FavoritesManager.shared.favoriteVideos.first(where: { normalizedKey($0.title) == titleKey })
        let resolvedVideo = existingEntry?.video ?? existingFav ?? VideoItem(
            vodID: videoID,
            sourceID: "offline",
            sourceName: sourceName.isEmpty ? "離線片庫" : sourceName,
            title: videoTitle,
            posterURL: posterURL,
            remarks: nil,
            year: nil,
            area: nil,
            category: nil,
            actors: nil,
            director: nil,
            synopsis: nil,
            hits: 0,
            score: 0,
            updatedTime: nil,
            playGroups: [
                PlaySourceGroup(
                    name: "離線下載",
                    episodes: [Episode(title: episodeTitle, url: streamURL, index: episodeIndex)]
                )
            ]
        )
        let groupName = existingEntry?.groupName ?? resolvedVideo.preferredPlayGroup?.name ?? "離線下載"
        record(
            video: resolvedVideo,
            groupName: groupName,
            episodeIndex: episodeIndex,
            episodeTitle: episodeTitle,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds
        )
    }

    /// Records progress by show title (works for both Online & Offline downloaded episodes!).
    func recordShowProgress(
        showTitle: String,
        groupName: String,
        episodeIndex: Int,
        episodeTitle: String,
        positionSeconds: Double,
        durationSeconds: Double
    ) {
        let key = normalizedKey(showTitle)
        guard !key.isEmpty, positionSeconds.isFinite, positionSeconds >= 1 else { return }

        let now = Date()
        let epProgress = EpisodeProgress(
            episodeIndex: episodeIndex,
            episodeTitle: episodeTitle,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds.isFinite ? max(0, durationSeconds) : 0,
            updatedAt: now
        )

        var existing = showRecords[key] ?? ShowPlaybackRecord(
            showTitle: showTitle,
            lastEpisodeIndex: episodeIndex,
            lastEpisodeTitle: episodeTitle,
            lastGroupName: groupName,
            lastPositionSeconds: positionSeconds,
            lastDurationSeconds: durationSeconds.isFinite ? max(0, durationSeconds) : 0,
            episodePositions: [:],
            updatedAt: now
        )

        existing.lastEpisodeIndex = episodeIndex
        existing.lastEpisodeTitle = episodeTitle
        if !groupName.isEmpty {
            existing.lastGroupName = groupName
        }
        existing.lastPositionSeconds = positionSeconds
        existing.lastDurationSeconds = durationSeconds.isFinite ? max(0, durationSeconds) : 0
        existing.episodePositions[episodeIndex] = epProgress
        existing.updatedAt = now

        showRecords[key] = existing
        save()
    }

    func entry(for videoID: String) -> WatchHistoryItem? {
        items.first { $0.id == videoID }
    }

    func showRecord(for showTitle: String) -> ShowPlaybackRecord? {
        showRecords[normalizedKey(showTitle)]
    }

    func episodeProgress(for showTitle: String, episodeIndex: Int) -> EpisodeProgress? {
        showRecords[normalizedKey(showTitle)]?.episodePositions[episodeIndex]
    }

    func savedPosition(for showTitle: String, episodeIndex: Int) -> Double {
        guard let prog = episodeProgress(for: showTitle, episodeIndex: episodeIndex) else {
            return 0
        }
        // If user finished within last 10 seconds of the episode, restart from 0
        if prog.durationSeconds > 60 && prog.positionSeconds >= (prog.durationSeconds - 10) {
            return 0
        }
        return prog.positionSeconds
    }

    func remove(_ item: WatchHistoryItem) {
        items.removeAll { $0.id == item.id }
        showRecords.removeValue(forKey: normalizedKey(item.video.title))
        save()
    }

    func clearAll() {
        items.removeAll()
        showRecords.removeAll()
        save()
    }

    func applyCloudMerge(items newItems: [WatchHistoryItem]?, showRecords newRecords: [String: ShowPlaybackRecord]?) {
        if let newItems {
            items = newItems
        }
        if let newRecords {
            showRecords = newRecords
        }
        persistOnly()
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([WatchHistoryItem].self, from: data) {
            items = decoded
        }
        if let data = UserDefaults.standard.data(forKey: recordsKey),
           let decoded = try? JSONDecoder().decode([String: ShowPlaybackRecord].self, from: data) {
            showRecords = decoded
        }
    }

    private func save() {
        persistOnly()
        CloudSyncManager.shared.scheduleHistoryPush()
    }

    private func persistOnly() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        if let data = try? JSONEncoder().encode(showRecords) {
            UserDefaults.standard.set(data, forKey: recordsKey)
        }
    }
}
