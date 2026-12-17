import SwiftUI

struct MainTabView: View {
    @ObservedObject private var downloadManager = DownloadManager.shared
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(onOpenSettings: { selectedTab = 4 })
                .tabItem {
                    Label("探索", systemImage: "film.stack")
                }
                .tag(0)

            LiveView()
                .tabItem {
                    Label("直播", systemImage: "tv.fill")
                }
                .tag(1)

            SearchView()
                .tabItem {
                    Label("搜尋", systemImage: "magnifyingglass")
                }
                .tag(2)

            DownloadsView()
                .tabItem {
                    Label("離線下載", systemImage: "arrow.down.circle.fill")
                }
                .badge(downloadManager.activeDownloads.count)
                .tag(3)

            SettingsView()
                .tabItem {
                    Label("片源設定", systemImage: "slider.horizontal.3")
                }
                .tag(4)
        }
    }
}
