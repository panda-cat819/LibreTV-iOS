import Foundation
import SwiftUI

@MainActor
final class SourceManager: ObservableObject {
    static let shared = SourceManager()

    @Published var sources: [VideoSource] = []
    @Published var liveSources: [LiveSource] = []
    @Published var subscriptions: [SourceSubscription] = []
    @Published var filterAdultContent: Bool = true {
        didSet {
            UserDefaults.standard.set(filterAdultContent, forKey: Keys.filterAdult)
        }
    }
    @Published var latencyMap: [String: Int] = [:]
    @Published var testingSourceIDs: Set<String> = []

    private enum Keys {
        static let sources = "libretv_sources_v1"
        static let liveSources = "pandatv_live_sources_v1"
        static let subscriptions = "libretv_subscriptions_v1"
        static let filterAdult = "libretv_filter_adult_v1"
        static let seededDefaultsV12 = "pandatv_seeded_defaults_v1_2"
    }

    static let defaultVODSources: [VideoSource] = [
        VideoSource(name: "红牛资源", apiURL: "https://www.hongniuzy2.com/api.php/provide/vod"),
        VideoSource(name: "红牛资源(hls)", apiURL: "https://www.hongniuzy2.com/api.php/provide/vod/from/hnm3u8"),
        VideoSource(name: "极速资源", apiURL: "https://jszyapi.com/api.php/provide/vod"),
        VideoSource(name: "虎牙资源", apiURL: "https://www.huyaapi.com/api.php/provide/vod"),
        VideoSource(name: "无尽资源", apiURL: "https://api.wujinapi.com/api.php/provide/vod"),
        VideoSource(name: "无尽资源(镜像)", apiURL: "https://api.wujinapi.me/api.php/provide/vod"),
        VideoSource(name: "最大资源", apiURL: "http://api.zuidapi.com/api.php/provide/vod"),
        VideoSource(name: "最大资源(镜像)", apiURL: "http://zuidazy.me/api.php/provide/vod"),
        VideoSource(name: "豪华资源", apiURL: "https://hhzyapi.com/api.php/provide/vod"),
        VideoSource(name: "光速资源", apiURL: "https://api.guangsuapi.com/api.php/provide/vod"),
        VideoSource(name: "光速资源(hls)", apiURL: "http://api.guangsuapi.com/api.php/provide/vod/from/gsm3u8"),
        VideoSource(name: "金鹰点播", apiURL: "https://jyzyapi.com/provide/vod/from/jinyingyun/at/json"),
        VideoSource(name: "金鹰资源(hls)", apiURL: "http://jyzyapi.com/provide/vod/from/jinyingm3u8"),
        VideoSource(name: "茅台资源", apiURL: "https://caiji.maotaizy.cc/api.php/provide/vod"),
        VideoSource(name: "猫眼资源", apiURL: "https://api.maoyanapi.top/api.php/provide/vod"),
        VideoSource(name: "非凡资源", apiURL: "https://api.ffzyapi.com/api.php/provide/vod"),
        VideoSource(name: "爱奇艺资源", apiURL: "https://iqiyizyapi.com/api.php/provide/vod"),
        VideoSource(name: "魔都资源", apiURL: "https://www.mdzyapi.com/api.php/provide/vod"),
        VideoSource(name: "魔都资源(b)", apiURL: "https://mdzyapi.com/api.php/provide/vod"),
        VideoSource(name: "魔都资源(c)", apiURL: "https://caiji.moduapi.cc/api.php/provide/vod"),
        VideoSource(name: "魔都动漫", apiURL: "https://caiji.moduapi.cc/api.php/provide/vod/from/mdm3u8"),
        VideoSource(name: "360资源", apiURL: "https://360zy.com/api.php/provide/vod"),
        VideoSource(name: "360资源(镜像)", apiURL: "https://360zyzz.com/api.php/provide/vod"),
        VideoSource(name: "U酷影视", apiURL: "https://api.ukuapi88.com/api.php/provide/vod"),
        VideoSource(name: "百度云资源", apiURL: "https://api.apibdzy.com/api.php/provide/vod"),
        VideoSource(name: "母鸡资源", apiURL: "https://mujiziyuan00.com/api.php/provide/vod"),
        VideoSource(name: "母鸡资源(镜像)", apiURL: "https://mujiziyuan01.com/api.php/provide/vod"),
        VideoSource(name: "母鸡资源(主站)", apiURL: "https://mujiziyuan.com/api.php/provide/vod"),
        VideoSource(name: "牛牛资源", apiURL: "https://api.niuniuzy.me/api.php/provide/vod"),
        VideoSource(name: "鸭鸭资源", apiURL: "https://cj.yayazy.net/api.php/provide/vod"),
        VideoSource(name: "闪电资源", apiURL: "https://sdzyapi.com/api.php/provide/vod"),
        VideoSource(name: "天涯资源", apiURL: "https://tyyszy.com/api.php/provide/vod"),
        VideoSource(name: "天涯资源②", apiURL: "https://tyyszyapi.com/api.php/provide/vod"),
        VideoSource(name: "非凡资源②", apiURL: "https://ffzy5.tv/api.php/provide/vod"),
        VideoSource(name: "红牛资源③", apiURL: "https://www.hongniuzy3.com/api.php/provide/vod"),
        VideoSource(name: "金鹰点播②", apiURL: "https://jinyingzy.com/api.php/provide/vod"),
        VideoSource(name: "金鹰点播③", apiURL: "https://jyzyapi.com/provide/vod"),
        VideoSource(name: "无尽资源②", apiURL: "https://api.wujinapi.cc/api.php/provide/vod"),
        VideoSource(name: "无尽资源③", apiURL: "https://api.wujinapi.net/api.php/provide/vod")
    ]

    static let defaultLiveSources: [LiveSource] = [
        LiveSource(name: "Guovin · 国内IPv4", url: "https://cdn.jsdelivr.net/gh/Guovin/iptv-api@gd/output/ipv4/result.m3u"),
        LiveSource(name: "Guovin · 全量(含IPv6)", url: "https://cdn.jsdelivr.net/gh/Guovin/iptv-api@gd/output/result.m3u"),
        LiveSource(name: "suxuang · 国内IPv4", url: "https://cdn.jsdelivr.net/gh/suxuang/myIPTV@main/ipv4.m3u"),
        LiveSource(name: "YueChan · 港澳台海外", url: "https://cdn.jsdelivr.net/gh/YueChan/Live@main/GNTV.m3u"),
        LiveSource(name: "aptv · 综合直播", url: "https://cdn.jsdelivr.net/gh/Kimentanm/aptv@master/m3u/iptv.m3u"),
        LiveSource(name: "IPTV-org · 中国大陆", url: "https://iptv-org.github.io/iptv/countries/cn.m3u"),
        LiveSource(name: "fanmingming · IPv6专用", url: "https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/m3u/ipv6.m3u"),
        LiveSource(name: "zbds · IPv4备用(txt)", url: "https://live.zbds.top/tv/iptv4.txt")
    ]

    var activeSources: [VideoSource] {
        sources.filter { source in
            source.isEnabled && (!filterAdultContent || !source.isAdult)
        }
    }

    var activeLiveSources: [LiveSource] {
        liveSources.filter { $0.isEnabled }
    }

    init() {
        if UserDefaults.standard.object(forKey: Keys.filterAdult) != nil {
            filterAdultContent = UserDefaults.standard.bool(forKey: Keys.filterAdult)
        }
        load()
        seedDefaultsIfNeeded()
    }

    func seedDefaultsIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Keys.seededDefaultsV12) else { return }
        restoreDefaultSources()
        UserDefaults.standard.set(true, forKey: Keys.seededDefaultsV12)
    }

    func restoreDefaultSources() {
        mergeSources(Self.defaultVODSources)
        mergeLiveSources(Self.defaultLiveSources)
    }

    func addSource(_ source: VideoSource) {
        if let idx = sources.firstIndex(where: { $0.apiURL == source.apiURL }) {
            sources[idx].name = source.name
            sources[idx].detailURL = source.detailURL
            sources[idx].isAdult = source.isAdult
            sources[idx].isEnabled = source.isEnabled
        } else {
            sources.append(source)
        }
        save()
    }

    func updateSource(_ source: VideoSource) {
        guard let idx = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[idx] = source
        save()
    }

    func toggleSource(_ source: VideoSource) {
        guard let idx = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[idx].isEnabled.toggle()
        save()
    }

    func deleteSources(at offsets: IndexSet) {
        sources.remove(atOffsets: offsets)
        save()
    }

    func deleteSource(_ source: VideoSource) {
        sources.removeAll { $0.id == source.id }
        save()
    }

    func toggleLiveSource(_ source: LiveSource) {
        guard let idx = liveSources.firstIndex(where: { $0.id == source.id }) else { return }
        liveSources[idx].isEnabled.toggle()
        save()
    }

    func deleteLiveSources(at offsets: IndexSet) {
        liveSources.remove(atOffsets: offsets)
        save()
    }

    /// Imports raw JSON text (LibreTV-SourceList, bare array, source-catalog, or TVBox).
    func importJSONText(_ text: String) throws -> ParsedSourceImport {
        let parsed = try SourceListParser.parse(jsonString: text, subscriptionID: nil)
        mergeSources(parsed.sources)
        return parsed
    }

    /// Subscribes to a remote JSON URL and syncs its sources.
    func addSubscription(urlString: String, customName: String? = nil) async throws -> ParsedSourceImport {
        let normalized = VideoSource.normalizeURL(urlString)
        guard let url = URL(string: normalized) else {
            throw AppleCMSError.invalidURL
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AppleCMSError.httpError(http.statusCode)
        }

        let subID = subscriptions.first(where: { $0.url == normalized })?.id ?? UUID().uuidString
        let parsed = try SourceListParser.parse(data: data, subscriptionID: subID)

        sources.removeAll { $0.subscriptionID == subID }
        mergeSources(parsed.sources)

        let resolvedName = [customName, parsed.listName, url.host]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "遠端訂閱"

        let sub = SourceSubscription(
            id: subID,
            name: resolvedName,
            url: normalized,
            lastSyncedAt: Date(),
            sourceCount: parsed.sources.count
        )

        if let idx = subscriptions.firstIndex(where: { $0.id == subID }) {
            subscriptions[idx] = sub
        } else {
            subscriptions.append(sub)
        }
        save()
        return parsed
    }

    func refreshSubscription(_ subscription: SourceSubscription) async throws -> ParsedSourceImport {
        try await addSubscription(urlString: subscription.url, customName: subscription.name)
    }

    func deleteSubscription(_ subscription: SourceSubscription) {
        subscriptions.removeAll { $0.id == subscription.id }
        sources.removeAll { $0.subscriptionID == subscription.id }
        save()
    }

    /// Exports current sources in LibreTV-SourceList v2 JSON format.
    func exportLibreTVJSON() -> String {
        let exportItems: [[String: Any]] = sources.map { source in
            var dict: [String: Any] = [
                "name": source.name,
                "url": source.apiURL,
                "isAdult": source.isAdult
            ]
            if let detail = source.detailURL, !detail.isEmpty {
                dict["detail"] = detail
            }
            return dict
        }
        let exportLive: [[String: Any]] = liveSources.map { live in
            ["name": live.name, "url": live.url]
        }
        let payload: [String: Any] = [
            "name": "PandaTV 匯出清單",
            "version": 2,
            "sources": exportItems,
            "liveSources": exportLive
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    func testAllSources() async {
        for source in sources {
            testingSourceIDs.insert(source.id)
        }
        await withTaskGroup(of: (String, Int?).self) { group in
            for source in sources {
                group.addTask {
                    let ms = await AppleCMSClient.shared.ping(source: source)
                    return (source.id, ms)
                }
            }
            for await (id, ms) in group {
                testingSourceIDs.remove(id)
                if let ms = ms {
                    latencyMap[id] = ms
                } else {
                    latencyMap[id] = -1
                }
            }
        }
    }

    private func mergeSources(_ newSources: [VideoSource]) {
        var existingURLs = Set(sources.map { $0.apiURL })
        for item in newSources {
            if existingURLs.insert(item.apiURL).inserted {
                sources.append(item)
            }
        }
        save()
    }

    private func mergeLiveSources(_ newSources: [LiveSource]) {
        var existingURLs = Set(liveSources.map { $0.url })
        for item in newSources {
            if existingURLs.insert(item.url).inserted {
                liveSources.append(item)
            }
        }
        save()
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Keys.sources),
           let decoded = try? JSONDecoder().decode([VideoSource].self, from: data) {
            sources = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Keys.liveSources),
           let decoded = try? JSONDecoder().decode([LiveSource].self, from: data) {
            liveSources = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Keys.subscriptions),
           let decoded = try? JSONDecoder().decode([SourceSubscription].self, from: data) {
            subscriptions = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: Keys.sources)
        }
        if let data = try? JSONEncoder().encode(liveSources) {
            UserDefaults.standard.set(data, forKey: Keys.liveSources)
        }
        if let data = try? JSONEncoder().encode(subscriptions) {
            UserDefaults.standard.set(data, forKey: Keys.subscriptions)
        }
    }
}
