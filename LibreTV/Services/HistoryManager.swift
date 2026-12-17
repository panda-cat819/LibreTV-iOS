import Foundation

@MainActor
final class HistoryManager: ObservableObject {
    static let shared = HistoryManager()

    @Published var items: [WatchHistoryItem] = []

    private let storageKey = "libretv_watch_history_v1"
    private let maxEntries = 100

    init() {
        load()
    }

    func record(
        video: VideoItem,
        groupName: String,
        episodeIndex: Int,
        episodeTitle: String,
        positionSeconds: Double,
        durationSeconds: Double
    ) {
        let entry = WatchHistoryItem(
            video: video,
            groupName: groupName,
            episodeIndex: episodeIndex,
            episodeTitle: episodeTitle,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            updatedAt: Date()
        )
        items.removeAll { $0.id == entry.id }
        items.insert(entry, at: 0)
        if items.count > maxEntries {
            items = Array(items.prefix(maxEntries))
        }
        save()
    }

    func entry(for videoID: String) -> WatchHistoryItem? {
        items.first { $0.id == videoID }
    }

    func remove(_ item: WatchHistoryItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clearAll() {
        items.removeAll()
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([WatchHistoryItem].self, from: data) else {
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
