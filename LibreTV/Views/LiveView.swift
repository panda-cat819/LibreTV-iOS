import AVFoundation
import AVKit
import SwiftUI

@MainActor
final class LivePlayerController: ObservableObject, ManagedMediaPlayer {
    let player = AVPlayer()
    var isInFullScreen = false
    var isInPiP = false
    private var loadedURL: String?

    func playIfNeeded(urlString: String) {
        guard loadedURL != urlString else { return }
        loadedURL = urlString
        ActivePlayerRegistry.shared.activate(self)
        guard let url = URL(string: urlString) else { return }
        let asset = AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": [
                "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15"
            ]
        ])
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        player.play()
    }

    func stopImmediately() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        loadedURL = nil
        ActivePlayerRegistry.shared.deactivate(self)
    }

    deinit {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

struct LivePlayerScreenView: View {
    let channel: LiveChannel
    @StateObject private var controller = LivePlayerController()
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var isLandscape: Bool {
        verticalSizeClass == .compact
    }

    var body: some View {
        VStack(spacing: 0) {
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
            .ignoresSafeArea(isLandscape ? .all : [])

            if !isLandscape {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 8, height: 8)
                        Text("LIVE")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                        Text(channel.group)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(Capsule())
                    }
                    Text(channel.name)
                        .font(.title3.bold())
                    Text(channel.streamURL)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()

                Spacer()
            }
        }
        .background(isLandscape ? Color.black : Color(.systemBackground))
        .navigationTitle(channel.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isLandscape ? .hidden : .visible, for: .navigationBar)
        .toolbar(isLandscape ? .hidden : .visible, for: .tabBar)
        .statusBarHidden(isLandscape)
        .onAppear {
            controller.playIfNeeded(urlString: channel.streamURL)
        }
        .onDisappear {
            if !controller.isInFullScreen && !controller.isInPiP {
                controller.stopImmediately()
            }
        }
    }
}

struct LiveView: View {
    @ObservedObject private var sourceManager = SourceManager.shared
    @ObservedObject private var favoritesManager = FavoritesManager.shared

    @State private var selectedSourceID: String?
    @State private var channels: [LiveChannel] = []
    @State private var selectedGroup: String = "全部"
    @State private var searchText: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let favGroupName = "⭐ 收藏"

    private var selectedSource: LiveSource? {
        if let id = selectedSourceID,
           let match = sourceManager.activeLiveSources.first(where: { $0.id == id }) {
            return match
        }
        return sourceManager.activeLiveSources.first
    }

    private var groups: [String] {
        var seen = Set<String>()
        var result: [String] = []
        if !favoritesManager.favoriteChannels.isEmpty {
            result.append(favGroupName)
        }
        result.append("全部")
        for ch in channels {
            if seen.insert(ch.group).inserted {
                result.append(ch.group)
            }
        }
        return result
    }

    private var filteredChannels: [LiveChannel] {
        let base: [LiveChannel]
        if selectedGroup == favGroupName {
            base = favoritesManager.favoriteChannels
        } else {
            base = channels.filter { selectedGroup == "全部" || $0.group == selectedGroup }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(q) || $0.group.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !groups.isEmpty && (!channels.isEmpty || !favoritesManager.favoriteChannels.isEmpty) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(groups.prefix(25), id: \.self) { group in
                                let isSelected = selectedGroup == group
                                Button {
                                    selectedGroup = group
                                } label: {
                                    Text(group)
                                        .font(.caption.weight(isSelected ? .bold : .regular))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                                        .foregroundStyle(isSelected ? .white : .primary)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }
                    Divider()
                }

                if sourceManager.activeLiveSources.isEmpty && favoritesManager.favoriteChannels.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "tv.slash")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("尚未啟用任何直播源")
                            .font(.headline)
                        Text("請在「片源設定」啟用或恢復預設直播源。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isLoading && channels.isEmpty && selectedGroup != favGroupName {
                    ProgressView("載入直播頻道清單中…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = errorMessage, channels.isEmpty && selectedGroup != favGroupName {
                    VStack(spacing: 10) {
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重試") {
                            Task { await loadPlaylist() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(filteredChannels.prefix(300)) { channel in
                        HStack(spacing: 12) {
                            NavigationLink {
                                LivePlayerScreenView(channel: channel)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "play.tv.fill")
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(channel.name)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        Text(channel.group)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            let isFav = favoritesManager.isFavorite(channel)
                            Button {
                                favoritesManager.toggle(channel)
                            } label: {
                                Image(systemName: isFav ? "star.fill" : "star")
                                    .foregroundStyle(isFav ? .yellow : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("直播")
            .searchable(text: $searchText, prompt: "搜尋電視頻道名稱")
            .toolbar {
                if !sourceManager.activeLiveSources.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ForEach(sourceManager.activeLiveSources) { source in
                                Button {
                                    selectedSourceID = source.id
                                } label: {
                                    HStack {
                                        Text(source.name)
                                        if selectedSource?.id == source.id {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(selectedSource?.name ?? "選擇直播源")
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(Capsule())
                        }
                    }
                }
            }
            .task(id: selectedSource?.id) {
                await loadPlaylist()
            }
        }
    }

    private func loadPlaylist() async {
        guard let source = selectedSource, let url = URL(string: source.url) else {
            channels = []
            return
        }
        isLoading = true
        errorMessage = nil
        selectedGroup = "全部"
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AppleCMSError.httpError(http.statusCode)
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            let parsed = LivePlaylistParser.parse(text)
            if parsed.isEmpty {
                errorMessage = "此直播源暫時無法解析出頻道，請切換上方其他直播源。"
            }
            channels = parsed
        } catch {
            errorMessage = "載入「\(source.name)」失敗：\(error.localizedDescription)"
            channels = []
        }
        isLoading = false
    }
}
