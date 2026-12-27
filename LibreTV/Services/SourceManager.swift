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
    @Published var proxyPrefixURL: String = "" {
        didSet {
            UserDefaults.standard.set(proxyPrefixURL, forKey: Keys.proxyPrefix)
        }
    }
    @Published var isSyncingDailyPreset: Bool = false
    @Published var lastDailyPresetSyncDate: Date?

    static let dailyPresetSubscriptionID = "pandatv_daily_preset_erxuw196"
    static let dailyPresetFeedURLs: [String] = [
        "https://raw.githubusercontent.com/erxuw196/libretv-sources/main/libretv-sources.json",
        "https://cdn.jsdelivr.net/gh/erxuw196/libretv-sources@main/libretv-sources.json"
    ]

    private enum Keys {
        static let sources = "libretv_sources_v1"
        static let liveSources = "pandatv_live_sources_v1"
        static let subscriptions = "libretv_subscriptions_v1"
        static let filterAdult = "libretv_filter_adult_v1"
        static let seededDefaultsV13 = "pandatv_seeded_defaults_v1_3"
        static let proxyPrefix = "pandatv_proxy_prefix_url_v1"
        static let lastDailyPresetSync = "pandatv_last_daily_preset_sync_v1"
    }

    /// Pinned Top 4 first (牛牛资源, 无尽资源, 爱奇艺资源, 魔都动漫), followed by deduplicated & consolidated sources.
    static let defaultVODSources: [VideoSource] = [
        // --- Pinned Top 4 ---
        VideoSource(
            name: "牛牛资源",
            apiURL: "https://api.niuniuzy.me/api.php/provide/vod"
        ),
        VideoSource(
            name: "无尽资源",
            apiURL: "https://api.wujinapi.com/api.php/provide/vod",
            backupURLs: [
                "https://api.wujinapi.net/api.php/provide/vod",
                "https://api.wujinapi.me/api.php/provide/vod",
                "https://api.wujinapi.cc/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "爱奇艺资源",
            apiURL: "https://iqiyizyapi.com/api.php/provide/vod"
        ),
        VideoSource(
            name: "魔都动漫",
            apiURL: "https://caiji.moduapi.cc/api.php/provide/vod/from/mdm3u8"
        ),

        // --- Consolidated General VOD Sources ---
        VideoSource(
            name: "红牛资源",
            apiURL: "https://www.hongniuzy2.com/api.php/provide/vod",
            backupURLs: [
                "https://www.hongniuzy2.com/api.php/provide/vod/from/hnm3u8",
                "https://www.hongniuzy3.com/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "非凡资源",
            apiURL: "https://api.ffzyapi.com/api.php/provide/vod",
            backupURLs: [
                "https://ffzy5.tv/api.php/provide/vod",
                "http://ffzy1.tv/api.php/provide/vod",
                "https://cj.ffzyapi.com/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "量子资源",
            apiURL: "https://cj.lziapi.com/api.php/provide/vod",
            backupURLs: [
                "https://lzizy8.com/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "暴风资源",
            apiURL: "https://bfzyapi.com/api.php/provide/vod",
            backupURLs: [
                "https://bfzy2.tv/api.php/provide/vod",
                "https://app.bfzyapi.com/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "魔都资源",
            apiURL: "https://www.mdzyapi.com/api.php/provide/vod",
            backupURLs: [
                "https://mdzyapi.com/api.php/provide/vod",
                "https://caiji.moduapi.cc/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "最大资源",
            apiURL: "https://api.zuidapi.com/api.php/provide/vod",
            backupURLs: [
                "http://zuidazy.me/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "光速资源",
            apiURL: "https://api.guangsuapi.com/api.php/provide/vod",
            backupURLs: [
                "https://api.guangsuapi.com/api.php/provide/vod/from/gsm3u8"
            ]
        ),
        VideoSource(
            name: "极速资源",
            apiURL: "https://jszyapi.com/api.php/provide/vod",
            backupURLs: [
                "http://www.jisuziyuan.com/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "虎牙资源",
            apiURL: "https://www.huyaapi.com/api.php/provide/vod",
            backupURLs: [
                "https://www.huyaapi.com/api.php/provide/vod/from/hym3u8",
                "https://huyazy.net/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "豪华资源",
            apiURL: "https://hhzyapi.com/api.php/provide/vod"
        ),
        VideoSource(
            name: "金鹰资源",
            apiURL: "https://jyzyapi.com/api.php/provide/vod",
            backupURLs: [
                "https://jinyingzy.com/api.php/provide/vod",
                "https://jyzyapi.com/provide/vod",
                "https://jyzyapi.com/provide/vod/from/jinyingm3u8/at/json",
                "https://jyzyapi.com/provide/vod/from/jinyingyun/at/json"
            ]
        ),
        VideoSource(
            name: "360资源",
            apiURL: "https://360zy.com/api.php/provide/vod",
            backupURLs: [
                "https://360zyzz.com/api.php/provide/vod",
                "https://360zy.com/api.php/seaxml/vod"
            ]
        ),
        VideoSource(
            name: "U酷影视",
            apiURL: "https://api.ukuapi88.com/api.php/provide/vod",
            backupURLs: [
                "https://api.ukuapi88.com/api.php/provide/vod/from/ukm3u8"
            ]
        ),
        VideoSource(
            name: "ikun资源",
            apiURL: "https://ikunzyapi.com/api.php/provide/vod",
            backupURLs: [
                "https://ikunzyapi.com/api.php/provide/vod/from/ikm3u8/at/json"
            ]
        ),
        VideoSource(
            name: "电影天堂",
            apiURL: "http://caiji.dyttzyapi.com/api.php/provide/vod",
            backupURLs: [
                "http://dyttzy5.tv/api.php/provide/vod",
                "http://caiji.dyttzyapi.com/api.php/provide/vod/from/dyttm3u8/at/json"
            ]
        ),
        VideoSource(
            name: "速播资源",
            apiURL: "https://subocaiji.com/api.php/provide/vod",
            backupURLs: [
                "https://subocj.com/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "新浪资源",
            apiURL: "http://api.xinlangapi.com/xinlangapi.php/provide/vod",
            backupURLs: [
                "https://api.xinlangapi.com/xinlangapi.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "天涯资源",
            apiURL: "https://tyyszy.com/api.php/provide/vod",
            backupURLs: [
                "https://tyyszyapi.com/api.php/provide/vod"
            ]
        ),
        VideoSource(
            name: "母鸡资源",
            apiURL: "https://mujiziyuan.com/api.php/provide/vod",
            backupURLs: [
                "https://mujiziyuan00.com/api.php/provide/vod",
                "https://mujiziyuan01.com/api.php/provide/vod"
            ]
        ),
        VideoSource(name: "茅台资源", apiURL: "https://caiji.maotaizy.cc/api.php/provide/vod"),
        VideoSource(name: "猫眼资源", apiURL: "https://api.maoyanapi.top/api.php/provide/vod"),
        VideoSource(name: "百度云资源", apiURL: "https://api.apibdzy.com/api.php/provide/vod"),
        VideoSource(name: "鸭鸭资源", apiURL: "https://cj.yayazy.net/api.php/provide/vod"),
        VideoSource(name: "闪电资源", apiURL: "https://sdzyapi.com/api.php/provide/vod"),
        VideoSource(name: "如意资源", apiURL: "http://cj.rycjapi.com/api.php/provide/vod"),
        VideoSource(
            name: "优质资源",
            apiURL: "https://api.yyzy-tv.vip/inc/apijson.php",
            backupURLs: [
                "https://api.1080zyku.com/inc/api_mac10.php"
            ]
        ),
        VideoSource(name: "高清资源", apiURL: "https://api.yzzy-api.com/inc/apijson.php"),
        VideoSource(name: "巨量资源", apiURL: "https://api.juliang.live/api/provide/vod"),
        VideoSource(name: "厂长资源", apiURL: "https://api.changzhang.tv/api.php/provide/vod"),
        VideoSource(name: "奇乐影视", apiURL: "https://www.qlys.cc/api.php/provide/vod"),
        VideoSource(name: "极剧资源", apiURL: "http://caiji.jjzyapi.com/api.php/provide/vod"),
        VideoSource(name: "嘀嘀影视", apiURL: "https://dd.jzcbed.xyz/api.php/provide/vod")
    ]

    private static let removedAdultURLKeys: Set<String> = Set([
        "http://apilj.com/api.php/provide/vod",
        "https://shayuapi.com/api.php/provide/vod",
        "https://155api.com/api.php/provide/vod",
        "https://fqzy.me/api.php/provide/vod",
        "https://www.jingpinx.com/api.php/provide/vod",
        "https://apiyutu.com/api.php/provide/vod",
        "https://apilsbzy1.com/api.php/provide/vod",
        "https://api.zeqaht.com/api.php/provide/vod",
        "https://api.ddapi.cc/api.php/provide/vod",
        "https://lbapi9.com/api.php/provide/vod"
    ].map(canonicalURLKey))

    static let defaultLiveSources: [LiveSource] = [
        LiveSource(name: "聚合直播（每日自动更新）", url: "https://raw.githubusercontent.com/erxuw196/libretv-sources/main/live/merged.m3u"),
        LiveSource(name: "YueChan · 港澳台海外", url: "https://cdn.jsdelivr.net/gh/YueChan/Live@main/GNTV.m3u"),
        LiveSource(name: "Guovin · 国内IPv4", url: "https://cdn.jsdelivr.net/gh/Guovin/iptv-api@gd/output/ipv4/result.m3u"),
        LiveSource(name: "Guovin · 全量(含IPv6)", url: "https://cdn.jsdelivr.net/gh/Guovin/iptv-api@gd/output/result.m3u"),
        LiveSource(name: "suxuang · 国内IPv4", url: "https://cdn.jsdelivr.net/gh/suxuang/myIPTV@main/ipv4.m3u"),
        LiveSource(name: "aptv · 综合直播", url: "https://cdn.jsdelivr.net/gh/Kimentanm/aptv@master/m3u/iptv.m3u"),
        LiveSource(name: "裤佬直播", url: "https://iptv.445569.xyz/live.m3u"),
        LiveSource(name: "mzky checklist", url: "https://raw.githubusercontent.com/mzky/checklist/refs/heads/master/itvlist.m3u"),
        LiveSource(name: "YanG 集合", url: "https://iptv.yang-1989.xyz/playlist.m3u"),
        LiveSource(name: "虎牙一起看", url: "https://cdn.jsdelivr.net/gh/Kimentanm/aptv@refs/heads/master/m3u/yqk.m3u"),
        LiveSource(name: "斗鱼一起看", url: "https://sub.ottiptv.cc/douyuyqk.m3u"),
        LiveSource(name: "B站直播", url: "https://sub.ottiptv.cc/bililive.m3u"),
        LiveSource(name: "YY轮播", url: "https://sub.ottiptv.cc/yylunbo.m3u"),
        LiveSource(name: "咪咕TV", url: "https://eastscreen.tv/iptvlist.php?token=N1pcBwAGHwkCAx8OTFhABgEFAA"),
        LiveSource(name: "综合直播1线", url: "http://193.123.86.190:14888/TV/iptv.php"),
        LiveSource(name: "PPV体育", url: "https://jsnzkpg4.pages.dev/https://www.korice.eu.org/ppv_m3u.php"),
        LiveSource(name: "世界杯", url: "https://ztha.top/TVBox/lib/fwc.m3u"),
        LiveSource(name: "广播电台", url: "https://cdn.jsdelivr.net/gh/Kimentanm/aptv@master/m3u/radio.m3u"),
        LiveSource(name: "fanmingming · IPv6专用", url: "https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/m3u/ipv6.m3u"),
        LiveSource(name: "zbds · IPv4备用(txt)", url: "https://live.zbds.top/tv/iptv4.txt"),
        LiveSource(name: "iptv-org 香港", url: "https://iptv-org.github.io/iptv/countries/hk.m3u"),
        LiveSource(name: "iptv-org 台湾", url: "https://iptv-org.github.io/iptv/countries/tw.m3u"),
        LiveSource(name: "iptv-org 中国", url: "https://iptv-org.github.io/iptv/countries/cn.m3u"),
        LiveSource(name: "iptv-org 中文", url: "https://iptv-org.github.io/iptv/languages/zho.m3u"),
        LiveSource(name: "iptv-org 日本", url: "https://iptv-org.github.io/iptv/countries/jp.m3u"),
        LiveSource(name: "iptv-org 韩国", url: "https://iptv-org.github.io/iptv/countries/kr.m3u"),
        LiveSource(name: "iptv-org 美国", url: "https://iptv-org.github.io/iptv/countries/us.m3u"),
        LiveSource(name: "iptv-org 德国", url: "https://iptv-org.github.io/iptv/countries/de.m3u"),
        LiveSource(name: "iptv-org 法国", url: "https://iptv-org.github.io/iptv/countries/fr.m3u"),
        LiveSource(name: "iptv-org 加拿大", url: "https://iptv-org.github.io/iptv/countries/ca.m3u"),
        LiveSource(name: "iptv-org 澳大利亚", url: "https://iptv-org.github.io/iptv/countries/au.m3u"),
        LiveSource(name: "iptv-org 俄罗斯", url: "https://iptv-org.github.io/iptv/countries/ru.m3u"),
        LiveSource(name: "裤佬 Twitch", url: "https://twitch.445569.xyz/live.m3u"),
        LiveSource(name: "裤佬 TikTok", url: "https://tiktok.445569.xyz/live.m3u")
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
        proxyPrefixURL = UserDefaults.standard.string(forKey: Keys.proxyPrefix) ?? ""
        load()
        seedDefaultsIfNeeded()
        removeLegacyAdultPresetsIfNeeded()
    }

    private func removeLegacyAdultPresetsIfNeeded() {
        let before = sources.count
        sources.removeAll { Self.removedAdultURLKeys.contains(Self.canonicalURLKey($0.apiURL)) }
        if sources.count != before {
            save()
        }
    }

    /// Disables all sources that timed out (-1) in the latest latency test; returns count disabled.
    @discardableResult
    func disableTimedOutSources() -> Int {
        var count = 0
        for idx in sources.indices {
            if let ms = latencyMap[sources[idx].id], ms < 0, sources[idx].isEnabled {
                sources[idx].isEnabled = false
                count += 1
            }
        }
        if count > 0 { save() }
        return count
    }

    /// Sorts sources so fastest reachable sources appear at the top (timed-out & untested at bottom).
    func sortSourcesByLatency() {
        sources.sort { lhs, rhs in
            let l = latencyMap[lhs.id] ?? Int.max
            let r = latencyMap[rhs.id] ?? Int.max
            let lScore = l >= 0 ? l : (Int.max - 1)
            let rScore = r >= 0 ? r : (Int.max - 1)
            if lScore != rScore {
                return lScore < rScore
            }
            return lhs.isEnabled && !rhs.isEnabled
        }
        save()
    }

    func seedDefaultsIfNeeded() {
        let lastSyncTs = UserDefaults.standard.double(forKey: Keys.lastDailyPresetSync)
        if lastSyncTs > 0 {
            lastDailyPresetSyncDate = Date(timeIntervalSince1970: lastSyncTs)
        }
        guard !UserDefaults.standard.bool(forKey: Keys.seededDefaultsV13) else { return }
        restoreDefaultSources()
        UserDefaults.standard.set(true, forKey: Keys.seededDefaultsV13)
    }

    /// Automatically fetches daily updated preset sources from erxuw196/libretv-sources (every 24h, or immediately when force == true).
    @discardableResult
    func syncDailyPresetSources(force: Bool = false) async -> (vodCount: Int, liveCount: Int)? {
        guard !isSyncingDailyPreset else { return nil }
        if !force, let last = lastDailyPresetSyncDate,
           Date().timeIntervalSince(last) < 86_400,
           !sources.isEmpty {
            return nil
        }

        isSyncingDailyPreset = true
        defer { isSyncingDailyPreset = false }

        var fetchedData: Data?
        for rawURLString in Self.dailyPresetFeedURLs {
            guard let baseURL = URL(string: rawURLString) else { continue }
            var reqURL = baseURL
            let prefix = proxyPrefixURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty,
               let encoded = rawURLString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let proxied = URL(string: prefix + encoded) {
                reqURL = proxied
            }
            var req = URLRequest(url: reqURL)
            req.timeoutInterval = 12
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
               !data.isEmpty {
                fetchedData = data
                break
            }
        }

        guard let data = fetchedData,
              let parsed = try? SourceListParser.parse(data: data, subscriptionID: Self.dailyPresetSubscriptionID) else {
            return nil
        }

        // Filter out adult 18+ sources and deduplicate by canonical URL
        var seenVod = Set<String>()
        let cleanVod: [VideoSource] = parsed.sources.compactMap { src in
            let key = Self.canonicalURLKey(src.apiURL)
            if src.isAdult || Self.removedAdultURLKeys.contains(key) { return nil }
            guard seenVod.insert(key).inserted else { return nil }
            var tagged = src
            tagged.subscriptionID = Self.dailyPresetSubscriptionID
            tagged.isEnabled = true
            return tagged
        }

        var seenLive = Set<String>()
        var cleanLive: [LiveSource] = []
        if let rootObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rawLives = rootObj["liveSources"] as? [[String: Any]] {
            for item in rawLives {
                guard let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let url = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty, !url.isEmpty else { continue }
                let key = Self.canonicalURLKey(url)
                if seenLive.insert(key).inserted {
                    cleanLive.append(LiveSource(name: name, url: url))
                }
            }
        }

        guard !cleanVod.isEmpty else { return nil }

        // Preserve any custom user-added sources while replacing legacy & previous daily presets
        let legacyPresetURLs = Set(Self.defaultVODSources.flatMap { $0.allCandidateURLs.map(Self.canonicalURLKey) })
        let customVOD = sources.filter { src in
            src.subscriptionID != Self.dailyPresetSubscriptionID
                && !legacyPresetURLs.contains(Self.canonicalURLKey(src.apiURL))
                && !seenVod.contains(Self.canonicalURLKey(src.apiURL))
        }
        sources = cleanVod + customVOD

        if !cleanLive.isEmpty {
            let legacyLiveURLs = Set(Self.defaultLiveSources.map { Self.canonicalURLKey($0.url) })
            let customLive = liveSources.filter { live in
                let key = Self.canonicalURLKey(live.url)
                return !legacyLiveURLs.contains(key) && !seenLive.contains(key)
            }
            liveSources = cleanLive + customLive
        }

        let now = Date()
        lastDailyPresetSyncDate = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Keys.lastDailyPresetSync)
        save()
        return (cleanVod.count, cleanLive.count)
    }

    /// Replaces preset entries with the clean consolidated & pinned v1.3 list while preserving custom user sources.
    func restoreDefaultSources() {
        let allPresetURLs = Set(Self.defaultVODSources.flatMap { $0.allCandidateURLs.map(Self.canonicalURLKey) })
        let customVOD = sources.filter { !allPresetURLs.contains(Self.canonicalURLKey($0.apiURL)) }
        sources = Self.defaultVODSources + customVOD

        let allPresetLiveURLs = Set(Self.defaultLiveSources.map { Self.canonicalURLKey($0.url) })
        let customLive = liveSources.filter { !allPresetLiveURLs.contains(Self.canonicalURLKey($0.url)) }
        liveSources = Self.defaultLiveSources + customLive

        save()
    }

    func addSource(_ source: VideoSource) {
        let key = Self.canonicalURLKey(source.apiURL)
        if let idx = sources.firstIndex(where: { Self.canonicalURLKey($0.apiURL) == key }) {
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
        var existingKeys = Set(sources.flatMap { $0.allCandidateURLs.map(Self.canonicalURLKey) })
        for item in newSources {
            let key = Self.canonicalURLKey(item.apiURL)
            if existingKeys.insert(key).inserted {
                sources.append(item)
            }
        }
        save()
    }

    private static func canonicalURLKey(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let q = s.firstIndex(of: "?") {
            s = String(s[..<q])
        }
        s = s.replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "//", with: "/")
        while s.hasSuffix("/") {
            s.removeLast()
        }
        return s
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
