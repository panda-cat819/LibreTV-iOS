import Foundation

/// Flexible decoder for Apple CMS APIs that inconsistently return numbers or strings.
struct FlexibleString: Codable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self) {
            value = str
        } else if let intVal = try? container.decode(Int.self) {
            value = String(intVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            value = String(doubleVal)
        } else {
            value = ""
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

enum ExplorePlatform: String, CaseIterable, Identifiable {
    case all = "全部"
    case netflix = "Netflix"
    case disney = "Disney"
    case hbo = "HBO"
    case hongguo = "紅果"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .netflix: return "play.rectangle.fill"
        case .disney: return "star.circle.fill"
        case .hbo: return "crown.fill"
        case .hongguo: return "flame.circle.fill"
        }
    }
}

enum ExploreCategory: String, CaseIterable, Identifiable {
    case latest = "最新上架"
    case anime = "動漫"
    case movie = "電影"
    case drama = "電視劇"
    case variety = "綜藝"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .latest: return "sparkles"
        case .anime: return "wand.and.stars"
        case .movie: return "film"
        case .drama: return "tv"
        case .variety: return "music.mic"
        }
    }
}

enum ExploreSortOrder: String, CaseIterable, Identifiable {
    case latest = "最近更新"
    case popular = "最熱門"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .latest: return "clock"
        case .popular: return "flame.fill"
        }
    }
}

struct CMSCategory: Identifiable, Hashable {
    let id: String
    let parentID: String
    let name: String
}

private struct CMSCategoryRaw: Decodable {
    let type_id: FlexibleString
    let type_pid: FlexibleString?
    let type_name: String?
}

private struct CMSResponse: Decodable {
    let code: FlexibleString?
    let list: [CMSVodItem]?
    let classes: [CMSCategoryRaw]?

    enum CodingKeys: String, CodingKey {
        case code
        case list
        case classes = "class"
    }
}

private struct CMSVodItem: Decodable {
    let vod_id: FlexibleString
    let vod_name: String?
    let vod_pic: String?
    let vod_remarks: String?
    let vod_year: FlexibleString?
    let vod_area: String?
    let type_name: String?
    let vod_actor: String?
    let vod_director: String?
    let vod_content: String?
    let vod_play_from: String?
    let vod_play_url: String?
    let vod_hits: FlexibleString?
    let vod_hits_month: FlexibleString?
    let vod_score: FlexibleString?
    let vod_douban_score: FlexibleString?
    let vod_time: String?
    let vod_pubdate: String?
}

enum AppleCMSError: LocalizedError {
    case invalidURL
    case httpError(Int)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "無效的片源 API 網址"
        case .httpError(let code): return "片源回應錯誤 (HTTP \(code))"
        case .decodingFailed: return "無法解析片源回傳的資料格式"
        }
    }
}

final class AppleCMSClient {
    static let shared = AppleCMSClient()

    private let session: URLSession
    private let fastSession: URLSession
    private var categoryCache: [String: [CMSCategory]] = [:]

    init() {
        let headers = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Accept": "application/json, text/plain, */*"
        ]

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 16
        config.httpAdditionalHeaders = headers
        self.session = URLSession(configuration: config)

        let fastConfig = URLSessionConfiguration.default
        fastConfig.timeoutIntervalForRequest = 6
        fastConfig.timeoutIntervalForResource = 8
        fastConfig.httpAdditionalHeaders = headers
        self.fastSession = URLSession(configuration: fastConfig)
    }

    /// Optionally routes API URLs through a user-configured reverse proxy / Cloudflare Worker prefix.
    private func resolveRequestURL(_ targetURL: URL) -> URL {
        let rawPrefix = (UserDefaults.standard.string(forKey: "pandatv_proxy_prefix_url_v1") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPrefix.isEmpty,
              let encoded = targetURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let proxied = URL(string: rawPrefix + encoded) else {
            return targetURL
        }
        return proxied
    }

    func search(source: VideoSource, query: String, page: Int = 1) async throws -> [VideoItem] {
        var lastError: Error = AppleCMSError.invalidURL
        // Limit to primary + first backup during search so dead mirrors never stall results
        for candidate in source.allCandidateURLs.prefix(2) {
            var components = URLComponents(string: candidate)
            var items = components?.queryItems ?? []
            items.append(URLQueryItem(name: "ac", value: "detail"))
            items.append(URLQueryItem(name: "wd", value: query))
            items.append(URLQueryItem(name: "pg", value: String(page)))
            components?.queryItems = items
            guard let url = components?.url else { continue }
            do {
                return try await fetchVideos(from: url, source: source, useFastSession: true)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Streams search results incrementally as each source finishes (instant UI results even if some sources are blocked).
    func searchStream(sources: [VideoSource], query: String) -> AsyncStream<(String, [VideoItem])> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return AsyncStream { continuation in
            guard !trimmed.isEmpty, !sources.isEmpty else {
                continuation.finish()
                return
            }
            let task = Task {
                await withTaskGroup(of: (String, [VideoItem]).self) { group in
                    for source in sources {
                        group.addTask {
                            let items = (try? await self.search(source: source, query: trimmed)) ?? []
                            return (source.name, items)
                        }
                    }
                    for await batch in group {
                        continuation.yield(batch)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func fetchLatest(
        source: VideoSource,
        page: Int = 1,
        typeID: String? = nil,
        sort: ExploreSortOrder = .latest
    ) async throws -> [VideoItem] {
        var lastError: Error = AppleCMSError.invalidURL
        for candidate in source.allCandidateURLs {
            var components = URLComponents(string: candidate)
            var items = components?.queryItems ?? []
            items.append(URLQueryItem(name: "ac", value: "detail"))
            items.append(URLQueryItem(name: "pg", value: String(page)))
            if let typeID = typeID, !typeID.isEmpty {
                items.append(URLQueryItem(name: "t", value: typeID))
            }
            if sort == .popular {
                items.append(URLQueryItem(name: "by", value: "hits"))
            }
            components?.queryItems = items
            guard let url = components?.url else { continue }
            do {
                return try await fetchVideos(from: url, source: source)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Fetches and caches the Apple CMS category table (`?ac=list`).
    func fetchCategories(source: VideoSource) async throws -> [CMSCategory] {
        if let cached = categoryCache[source.id], !cached.isEmpty {
            return cached
        }
        var lastError: Error = AppleCMSError.invalidURL
        for candidate in source.allCandidateURLs {
            var components = URLComponents(string: candidate)
            var items = components?.queryItems ?? []
            items.append(URLQueryItem(name: "ac", value: "list"))
            items.append(URLQueryItem(name: "pg", value: "1"))
            components?.queryItems = items
            guard let url = components?.url else { continue }
            do {
                let (data, response) = try await session.data(from: resolveRequestURL(url))
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw AppleCMSError.httpError(http.statusCode)
                }
                guard let decoded = try? JSONDecoder().decode(CMSResponse.self, from: data) else {
                    throw AppleCMSError.decodingFailed
                }
                let parsed: [CMSCategory] = (decoded.classes ?? []).compactMap { raw in
                    let name = (raw.type_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.type_id.value.isEmpty, !name.isEmpty else { return nil }
                    return CMSCategory(
                        id: raw.type_id.value,
                        parentID: raw.type_pid?.value ?? "0",
                        name: name
                    )
                }
                if !parsed.isEmpty {
                    categoryCache[source.id] = parsed
                    return parsed
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Unified Explore query supporting both "全部資源" (multi-source aggregated) and single source,
    /// with 2-level hierarchy: ExplorePlatform (全部/Netflix/Disney/HBO/紅果) × ExploreCategory (最新上架/動漫/電影/電視劇/綜藝).
    /// Prioritizes newer release year (e.g. 2026 before 2025) and latest update date.
    func fetchExplore(
        sources: [VideoSource],
        platform: ExplorePlatform,
        category: ExploreCategory,
        sort: ExploreSortOrder = .latest,
        page: Int = 1
    ) async throws -> [AggregatedVideo] {
        guard !sources.isEmpty else { return [] }
        let targetSources = Array(sources.prefix(6))

        let rawVideos: [VideoItem]
        if targetSources.count == 1, let single = targetSources.first {
            rawVideos = try await fetchByPlatformAndCategory(
                source: single,
                platform: platform,
                category: category,
                sort: sort,
                page: page
            )
        } else {
            rawVideos = await withTaskGroup(of: [VideoItem].self) { group in
                for src in targetSources {
                    group.addTask {
                        (try? await self.fetchByPlatformAndCategory(
                            source: src,
                            platform: platform,
                            category: category,
                            sort: sort,
                            page: page
                        )) ?? []
                    }
                }
                var combined: [VideoItem] = []
                for await batch in group {
                    combined.append(contentsOf: batch)
                }
                return combined
            }
        }

        let aggregated = Self.aggregate(rawVideos)
        return Self.sortAggregated(aggregated, by: sort)
    }

    /// Fetches videos for ExplorePlatform × ExploreCategory + ExploreSortOrder on a single source.
    func fetchByPlatformAndCategory(
        source: VideoSource,
        platform: ExplorePlatform,
        category: ExploreCategory,
        sort: ExploreSortOrder = .latest,
        page: Int = 1
    ) async throws -> [VideoItem] {
        let fetched: [VideoItem]
        if platform == .all {
            if category == .latest {
                let raw = try await fetchLatest(source: source, page: page, sort: sort)
                var filtered = raw.filter { isAllowedInLatest($0) }
                if filtered.count < 8,
                   let nextRaw = try? await fetchLatest(source: source, page: page + 1, sort: sort) {
                    var seen = Set(filtered.map { $0.id })
                    for item in nextRaw where isAllowedInLatest(item) && seen.insert(item.id).inserted {
                        filtered.append(item)
                    }
                }
                fetched = filtered
            } else {
                fetched = try await fetchFilteredCategory(source: source, category: category, sort: sort, page: page)
            }
        } else {
            fetched = try await fetchPlatformVideos(
                source: source,
                platform: platform,
                subCategory: category,
                sort: sort,
                page: page
            )
        }
        return Self.sortVideos(fetched, by: sort)
    }

    private func fetchPlatformVideos(
        source: VideoSource,
        platform: ExplorePlatform,
        subCategory: ExploreCategory,
        sort: ExploreSortOrder,
        page: Int
    ) async throws -> [VideoItem] {
        let allCategories = (try? await fetchCategories(source: source)) ?? []
        let platformMatched = allCategories.filter { matchesPlatformKeyword($0.name, for: platform) }

        // 1. Native CMS platform category (e.g. 短剧/红果 for 紅果, or Netflix/迪士尼/HBO if the CMS provides one)
        if !platformMatched.isEmpty {
            let targetIDs = Array(platformMatched.prefix(3)).map { $0.id }
            let combined: [VideoItem] = await withTaskGroup(of: [VideoItem].self) { group in
                for tid in targetIDs {
                    group.addTask {
                        (try? await self.fetchLatest(source: source, page: page, typeID: tid, sort: sort)) ?? []
                    }
                }
                var seen = Set<String>()
                var merged: [VideoItem] = []
                for await batch in group {
                    for item in batch where seen.insert(item.id).inserted {
                        merged.append(item)
                    }
                }
                return merged
            }
            if !combined.isEmpty {
                return applySubCategoryFilter(combined, subCategory: subCategory)
            }
        }

        // 2. Curated platform × subCategory keyword search
        let keywords = platformSearchKeywords(for: platform, subCategory: subCategory, page: page)
        if !keywords.isEmpty {
            let searched: [VideoItem] = await withTaskGroup(of: [VideoItem].self) { group in
                for kw in keywords {
                    group.addTask {
                        (try? await self.search(source: source, query: kw, page: 1)) ?? []
                    }
                }
                var seen = Set<String>()
                var merged: [VideoItem] = []
                for await batch in group {
                    for item in batch {
                        let norm = item.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if seen.insert(norm).inserted {
                            merged.append(item)
                        }
                    }
                }
                return merged
            }
            if !searched.isEmpty {
                return applySubCategoryFilter(searched, subCategory: subCategory)
            }
        }

        // 3. Fallback for page 3+ or sources without hits -> related CMS category
        let fallbackCat: ExploreCategory = subCategory == .latest
            ? (platform == .disney ? .anime : .drama)
            : subCategory
        let relatedMatches = matchCategories(allCategories, for: fallbackCat)
        let preferredSub = relatedMatches.first(where: {
            $0.name.contains("欧美") || $0.name.contains("歐美") || $0.name.contains("美剧") || $0.name.contains("短剧")
        }) ?? relatedMatches.first
        if let cat = preferredSub,
           let videos = try? await fetchLatest(source: source, page: page, typeID: cat.id, sort: sort),
           !videos.isEmpty {
            return videos
        }
        return []
    }

    private func applySubCategoryFilter(_ items: [VideoItem], subCategory: ExploreCategory) -> [VideoItem] {
        switch subCategory {
        case .latest:
            let filtered = items.filter { isAllowedInLatest($0) }
            return filtered.isEmpty ? items : filtered
        default:
            let filtered = items.filter { matchesKeyword($0.category ?? "", for: subCategory) }
            return filtered.isEmpty ? items : filtered
        }
    }

    private func fetchFilteredCategory(
        source: VideoSource,
        category: ExploreCategory,
        sort: ExploreSortOrder,
        page: Int
    ) async throws -> [VideoItem] {
        let allCategories = (try? await fetchCategories(source: source)) ?? []
        let matched = matchCategories(allCategories, for: category)

        // 1. Try top-level parent category first (if available)
        if let parent = matched.first(where: { $0.parentID == "0" || $0.parentID.isEmpty }) {
            if let videos = try? await fetchLatest(source: source, page: page, typeID: parent.id, sort: sort), !videos.isEmpty {
                return videos
            }
        }

        // 2. Fallback: query up to 3 matching subcategories in parallel
        let subCandidates = matched.filter { $0.parentID != "0" && !$0.parentID.isEmpty }
        let targetIDs = Array((subCandidates.isEmpty ? matched : subCandidates).prefix(3)).map { $0.id }

        if !targetIDs.isEmpty {
            let combined: [VideoItem] = await withTaskGroup(of: [VideoItem].self) { group in
                for tid in targetIDs {
                    group.addTask {
                        (try? await self.fetchLatest(source: source, page: page, typeID: tid, sort: sort)) ?? []
                    }
                }
                var seen = Set<String>()
                var merged: [VideoItem] = []
                for await batch in group {
                    for item in batch where seen.insert(item.id).inserted {
                        merged.append(item)
                    }
                }
                return merged
            }
            if !combined.isEmpty {
                return combined
            }
        }

        // 3. Final fallback: filter latest feed by category name
        let fallback = try await fetchLatest(source: source, page: page, sort: sort)
        let filtered = fallback.filter { item in
            matchesKeyword(item.category ?? "", for: category)
        }
        return filtered.isEmpty ? fallback : filtered
    }

    private func platformSearchKeywords(for platform: ExplorePlatform, subCategory: ExploreCategory, page: Int) -> [String] {
        switch platform {
        case .netflix:
            switch (subCategory, page) {
            case (.anime, 1): return ["赛博朋克", "恶魔城", "刃牙", "终末的女武神", "鬼武者", "冥王"]
            case (.movie, 1): return ["红色通缉令", "惊天营救", "灰影人", "不要抬头", "利刃出鞘", "爱尔兰人"]
            case (.variety, 1): return ["体能之巅", "黑白大厨", "单身即地狱", "魔鬼的计谋", "璀璨帝国"]
            case (_, 1): return ["Netflix", "奈飞", "鱿鱼游戏", "怪奇物语", "黑镜", "猎魔人"]
            case (_, 2): return ["星期三", "纸钞屋", "王冠", "三体", "黑暗荣耀", "海贼王"]
            default: return []
            }
        case .disney:
            switch (subCategory, page) {
            case (.anime, 1): return ["疯狂动物城", "冰雪奇缘", "头脑特工队", "寻梦环游记", "玩具总动员", "超能陆战队"]
            case (.movie, 1): return ["复仇者联盟", "阿凡达", "加勒比海盗", "银河护卫队", "死侍", "漫威"]
            case (.drama, 1): return ["曼达洛人", "洛基", "幕府将军", "超异能族", "熊家餐馆", "星球大战"]
            case (.variety, 1): return ["迪士尼", "国家地理", "米老鼠", "皮克斯"]
            case (_, 1): return ["迪士尼", "Disney", "漫威", "皮克斯", "复仇者", "疯狂动物城"]
            case (_, 2): return ["冰雪奇缘", "星球大战", "玩具总动员", "加勒比海盗", "阿凡达", "头脑特工队"]
            default: return []
            }
        case .hbo:
            switch (subCategory, page) {
            case (.movie, 1): return ["沙丘", "蝙蝠侠", "小丑", "黑客帝国", "指环王", "哈利波特"]
            case (.anime, 1): return ["瑞克和莫蒂", "哈莉奎茵", "蝙蝠侠", "正义联盟", "探险活宝"]
            case (.variety, 1): return ["上周今夜秀", "HBO", "脱口秀", "纪录片"]
            case (_, 1): return ["HBO", "权力的游戏", "龙之家族", "最后生还者", "白莲花", "真探"]
            case (_, 2): return ["西部世界", "继承之战", "亢奋", "企鹅人", "黑道家族", "切尔诺贝利"]
            default: return []
            }
        case .hongguo:
            switch page {
            case 1: return ["红果", "短剧", "霸总", "闪婚", "重生", "战神"]
            case 2: return ["甜宠", "逆袭", "穿越", "古装", "豪门", "神医"]
            default: return []
            }
        case .all:
            return []
        }
    }

    private func matchesPlatformKeyword(_ name: String, for platform: ExplorePlatform) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        switch platform {
        case .all:
            return true
        case .netflix:
            return ["netflix", "奈飞", "奈飛", "网飞", "網飛"].contains { lower.contains($0) }
        case .disney:
            return ["disney", "迪士尼", "迪斯尼", "皮克斯", "漫威"].contains { lower.contains($0) }
        case .hbo:
            return ["hbo", "hbomax"].contains { lower.contains($0) }
        case .hongguo:
            return ["红果", "紅果", "短剧", "短劇", "爽文短剧", "爽文短劇", "微短剧", "微短劇", "反转爽剧", "女频恋爱", "脑洞悬疑", "现代都市", "古装仙侠", "重生民国"].contains { trimmed.contains($0) }
        }
    }

    private func isAllowedInLatest(_ item: VideoItem) -> Bool {
        let cat = (item.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cat.isEmpty else { return true }
        let excluded = [
            "体育", "體育", "足球", "篮球", "籃球", "网球", "網球", "斯诺克", "赛事", "賽事",
            "综艺", "綜藝", "真人秀", "脱口秀", "脫口秀", "晚会", "晚會",
            "解说", "解說", "预告", "預告", "资讯", "資訊", "新闻", "新聞",
            "伦理", "倫理", "福利", "写真", "寫真", "音乐", "音樂", "演唱会", "演唱會"
        ]
        if excluded.contains(where: { cat.contains($0) }) {
            return false
        }
        return matchesKeyword(cat, for: .movie)
            || matchesKeyword(cat, for: .drama)
            || matchesKeyword(cat, for: .anime)
    }

    private func matchCategories(_ categories: [CMSCategory], for category: ExploreCategory) -> [CMSCategory] {
        categories.filter { cat in
            matchesKeyword(cat.name, for: category)
        }
    }

    private func matchesKeyword(_ name: String, for category: ExploreCategory) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        switch category {
        case .latest:
            return true
        case .movie:
            if trimmed.contains("解说") || trimmed.contains("解說") || trimmed.contains("预告") || trimmed.contains("預告") {
                return false
            }
            let keys = ["电影", "電影", "动作片", "動作片", "喜剧片", "喜劇片", "爱情片", "愛情片", "科幻片", "恐怖片", "剧情片", "劇情片", "战争片", "戰爭片", "纪录片", "紀錄片", "动画片", "動畫片", "悬疑片", "犯罪片", "奇幻片", "惊悚片", "灾难片", "电影片"]
            return keys.contains { trimmed.contains($0) }
        case .drama:
            let keys = ["连续剧", "連續劇", "电视剧", "電視劇", "国产剧", "國產劇", "大陆剧", "大陸劇", "港台剧", "港台劇", "香港剧", "台湾剧", "日韩剧", "日韓劇", "欧美剧", "歐美劇", "海外剧", "海外劇", "韩剧", "韓劇", "美剧", "美劇", "日剧", "日劇", "台剧", "台劇", "泰剧", "泰劇", "短剧", "短劇", "剧集", "劇集"]
            return keys.contains { trimmed.contains($0) }
        case .variety:
            let keys = ["综艺", "綜藝", "大陆综艺", "大陸綜藝", "内地综艺", "港台综艺", "港台綜藝", "日韩综艺", "日韓綜藝", "欧美综艺", "歐美綜藝", "真人秀", "脱口秀", "脫口秀", "晚会", "晚會"]
            return keys.contains { trimmed.contains($0) }
        case .anime:
            let keys = ["动漫", "動漫", "动画", "動畫", "番剧", "番劇", "国漫", "國漫", "日漫", "欧美动漫", "日本动漫", "国产动漫", "港台动漫", "海外动漫", "里番", "新番"]
            return keys.contains { trimmed.contains($0) }
        }
    }

    static func sortVideos(_ videos: [VideoItem], by sort: ExploreSortOrder) -> [VideoItem] {
        switch sort {
        case .latest:
            return videos.sorted { lhs, rhs in
                if lhs.releaseYearInt != rhs.releaseYearInt {
                    return lhs.releaseYearInt > rhs.releaseYearInt
                }
                return (lhs.updatedTime ?? "") > (rhs.updatedTime ?? "")
            }
        case .popular:
            return videos.sorted { lhs, rhs in
                if lhs.hits != rhs.hits { return lhs.hits > rhs.hits }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.releaseYearInt != rhs.releaseYearInt { return lhs.releaseYearInt > rhs.releaseYearInt }
                return (lhs.updatedTime ?? "") > (rhs.updatedTime ?? "")
            }
        }
    }

    static func sortAggregated(_ items: [AggregatedVideo], by sort: ExploreSortOrder) -> [AggregatedVideo] {
        switch sort {
        case .latest:
            return items.sorted { lhs, rhs in
                let ly = lhs.variants.map { $0.releaseYearInt }.max() ?? lhs.primary.releaseYearInt
                let ry = rhs.variants.map { $0.releaseYearInt }.max() ?? rhs.primary.releaseYearInt
                if ly != ry { return ly > ry }
                let lt = lhs.variants.compactMap { $0.updatedTime }.max() ?? ""
                let rt = rhs.variants.compactMap { $0.updatedTime }.max() ?? ""
                return lt > rt
            }
        case .popular:
            return items.sorted { lhs, rhs in
                let lh = lhs.variants.map { $0.hits }.max() ?? 0
                let rh = rhs.variants.map { $0.hits }.max() ?? 0
                if lh != rh { return lh > rh }
                let ls = lhs.variants.map { $0.score }.max() ?? 0
                let rs = rhs.variants.map { $0.score }.max() ?? 0
                if ls != rs { return ls > rs }
                let ly = lhs.variants.map { $0.releaseYearInt }.max() ?? 0
                let ry = rhs.variants.map { $0.releaseYearInt }.max() ?? 0
                return ly > ry
            }
        }
    }

    func fetchDetail(source: VideoSource, vodID: String) async throws -> VideoItem? {
        for candidate in source.allCandidateURLs {
            var components = URLComponents(string: candidate)
            var items = components?.queryItems ?? []
            items.append(URLQueryItem(name: "ac", value: "detail"))
            items.append(URLQueryItem(name: "ids", value: vodID))
            components?.queryItems = items
            guard let url = components?.url else { continue }
            if let item = try? await fetchVideos(from: url, source: source).first {
                return item
            }
        }
        return nil
    }

    /// Parallel multi-source search; individual source failures are gracefully ignored.
    func searchAll(sources: [VideoSource], query: String) async -> [VideoItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sources.isEmpty else { return [] }

        return await withTaskGroup(of: [VideoItem].self) { group in
            for source in sources {
                group.addTask {
                    do {
                        return try await self.search(source: source, query: trimmed)
                    } catch {
                        return []
                    }
                }
            }
            var combined: [VideoItem] = []
            for await batch in group {
                combined.append(contentsOf: batch)
            }
            return combined
        }
    }

    /// Measures response latency in milliseconds for a given source; checks backup URLs if primary fails.
    func ping(source: VideoSource) async -> Int? {
        for candidate in source.allCandidateURLs {
            var components = URLComponents(string: candidate)
            var items = components?.queryItems ?? []
            items.append(URLQueryItem(name: "ac", value: "list"))
            items.append(URLQueryItem(name: "pg", value: "1"))
            components?.queryItems = items
            guard let url = components?.url else { continue }

            let start = Date()
            do {
                let (data, response) = try await fastSession.data(from: resolveRequestURL(url))
                if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty {
                    return Int(Date().timeIntervalSince(start) * 1000)
                }
            } catch {
                continue
            }
        }
        return nil
    }

    private func fetchVideos(from url: URL, source: VideoSource, useFastSession: Bool = false) async throws -> [VideoItem] {
        let activeSession = useFastSession ? fastSession : session
        let (data, response) = try await activeSession.data(from: resolveRequestURL(url))
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AppleCMSError.httpError(http.statusCode)
        }

        guard let decoded = try? JSONDecoder().decode(CMSResponse.self, from: data) else {
            throw AppleCMSError.decodingFailed
        }

        return (decoded.list ?? []).compactMap { item in
            let title = (item.vod_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let groups = Self.parsePlayGroups(
                playFrom: item.vod_play_from ?? "",
                playURL: item.vod_play_url ?? ""
            )
            let hitsVal = Int(item.vod_hits?.value ?? "") ?? Int(item.vod_hits_month?.value ?? "") ?? 0
            let scoreVal = Double(item.vod_douban_score?.value ?? "") ?? Double(item.vod_score?.value ?? "") ?? 0
            let updatedStr = Self.cleanOptionalString(item.vod_time) ?? Self.cleanOptionalString(item.vod_pubdate)
            return VideoItem(
                vodID: item.vod_id.value,
                sourceID: source.id,
                sourceName: source.name,
                title: title,
                posterURL: Self.cleanOptionalString(item.vod_pic),
                remarks: Self.cleanOptionalString(item.vod_remarks),
                year: Self.cleanOptionalString(item.vod_year?.value),
                area: Self.cleanOptionalString(item.vod_area),
                category: Self.cleanOptionalString(item.type_name),
                actors: Self.cleanOptionalString(item.vod_actor),
                director: Self.cleanOptionalString(item.vod_director),
                synopsis: Self.stripHTML(item.vod_content),
                hits: hitsVal,
                score: scoreVal,
                updatedTime: updatedStr,
                playGroups: groups
            )
        }
    }

    /// Parses Apple CMS `vod_play_from` and `vod_play_url` (separated by `$$$`, `#`, `$`).
    static func parsePlayGroups(playFrom: String, playURL: String) -> [PlaySourceGroup] {
        let fromParts = playFrom.components(separatedBy: "$$$")
        let urlParts = playURL.components(separatedBy: "$$$")

        var groups: [PlaySourceGroup] = []
        for (idx, rawGroupURLs) in urlParts.enumerated() {
            let groupName = idx < fromParts.count && !fromParts[idx].trimmingCharacters(in: .whitespaces).isEmpty
                ? fromParts[idx].trimmingCharacters(in: .whitespaces)
                : "線路 \(idx + 1)"

            let episodeTokens = rawGroupURLs
                .components(separatedBy: "#")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            var episodes: [Episode] = []
            for (epIdx, token) in episodeTokens.enumerated() {
                let parts = token.components(separatedBy: "$")
                let epTitle: String
                let epURL: String
                if parts.count >= 2 {
                    epTitle = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    epURL = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    epTitle = "第 \(epIdx + 1) 集"
                    epURL = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                }
                guard let url = URL(string: epURL),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https" else {
                    continue
                }
                episodes.append(Episode(
                    title: epTitle.isEmpty ? "第 \(epIdx + 1) 集" : epTitle,
                    url: epURL,
                    index: epIdx
                ))
            }

            if !episodes.isEmpty {
                groups.append(PlaySourceGroup(name: groupName, episodes: episodes))
            }
        }

        return groups.sorted { lhs, rhs in
            if lhs.isDirectPlayable != rhs.isDirectPlayable {
                return lhs.isDirectPlayable
            }
            return false
        }
    }

    static func aggregate(_ videos: [VideoItem]) -> [AggregatedVideo] {
        var map: [String: [VideoItem]] = [:]
        var order: [String] = []

        for video in videos {
            let key = video.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if map[key] == nil {
                order.append(key)
                map[key] = [video]
            } else {
                map[key]?.append(video)
            }
        }

        let aggregated: [AggregatedVideo] = order.compactMap { key in
            guard let variants = map[key], let first = variants.first else { return nil }
            let primary = variants.first(where: { $0.preferredPlayGroup?.isDirectPlayable == true && $0.posterURL != nil })
                ?? variants.first(where: { $0.preferredPlayGroup?.isDirectPlayable == true })
                ?? first
            return AggregatedVideo(normalizedTitle: key, primary: primary, variants: variants)
        }
        return sortAggregated(aggregated, by: .latest)
    }

    private static func cleanOptionalString(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func stripHTML(_ html: String?) -> String? {
        guard let html = html, !html.isEmpty else { return nil }
        var text = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
