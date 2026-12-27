import Foundation

@MainActor
final class FavoritesManager: ObservableObject {
    static let shared = FavoritesManager()

    @Published var favoriteVideos: [VideoItem] = []
    @Published var favoriteChannels: [LiveChannel] = []

    private enum Keys {
        static let videos = "pandatv_favorite_videos_v1"
        static let channels = "pandatv_favorite_channels_v1"
    }

    init() {
        load()
    }

    // MARK: - VOD Favorites

    func isFavorite(_ video: VideoItem) -> Bool {
        let key = normalizedTitle(video.title)
        return favoriteVideos.contains { normalizedTitle($0.title) == key || $0.id == video.id }
    }

    func toggle(_ video: VideoItem) {
        let key = normalizedTitle(video.title)
        if let idx = favoriteVideos.firstIndex(where: { normalizedTitle($0.title) == key || $0.id == video.id }) {
            favoriteVideos.remove(at: idx)
        } else {
            favoriteVideos.insert(video, at: 0)
        }
        save()
    }

    func removeVideo(_ video: VideoItem) {
        let key = normalizedTitle(video.title)
        favoriteVideos.removeAll { normalizedTitle($0.title) == key || $0.id == video.id }
        save()
    }

    // MARK: - Live Channel Favorites

    func isFavorite(_ channel: LiveChannel) -> Bool {
        favoriteChannels.contains { $0.streamURL == channel.streamURL }
    }

    func toggle(_ channel: LiveChannel) {
        if let idx = favoriteChannels.firstIndex(where: { $0.streamURL == channel.streamURL }) {
            favoriteChannels.remove(at: idx)
        } else {
            favoriteChannels.insert(channel, at: 0)
        }
        save()
    }

    private func normalizedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Keys.videos),
           let decoded = try? JSONDecoder().decode([VideoItem].self, from: data) {
            favoriteVideos = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Keys.channels),
           let decoded = try? JSONDecoder().decode([LiveChannel].self, from: data) {
            favoriteChannels = decoded
        }
    }

    func applyCloudMerge(videos: [VideoItem], channels: [LiveChannel]) {
        favoriteVideos = videos
        favoriteChannels = channels
        persistOnly()
    }

    private func save() {
        persistOnly()
        CloudSyncManager.shared.scheduleFavoritesPush()
    }

    private func persistOnly() {
        if let data = try? JSONEncoder().encode(favoriteVideos) {
            UserDefaults.standard.set(data, forKey: Keys.videos)
        }
        if let data = try? JSONEncoder().encode(favoriteChannels) {
            UserDefaults.standard.set(data, forKey: Keys.channels)
        }
    }
}
