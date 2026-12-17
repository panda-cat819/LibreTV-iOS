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

private struct CMSResponse: Decodable {
    let code: FlexibleString?
    let list: [CMSVodItem]?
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

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Accept": "application/json, text/plain, */*"
        ]
        self.session = URLSession(configuration: config)
    }

    func search(source: VideoSource, query: String, page: Int = 1) async throws -> [VideoItem] {
        var components = URLComponents(string: source.apiURL)
        var items = components?.queryItems ?? []
        items.append(URLQueryItem(name: "ac", value: "detail"))
        items.append(URLQueryItem(name: "wd", value: query))
        items.append(URLQueryItem(name: "pg", value: String(page)))
        components?.queryItems = items

        guard let url = components?.url else {
            throw AppleCMSError.invalidURL
        }
        return try await fetchVideos(from: url, source: source)
    }

    func fetchLatest(source: VideoSource, page: Int = 1) async throws -> [VideoItem] {
        var components = URLComponents(string: source.apiURL)
        var items = components?.queryItems ?? []
        items.append(URLQueryItem(name: "ac", value: "detail"))
        items.append(URLQueryItem(name: "pg", value: String(page)))
        components?.queryItems = items

        guard let url = components?.url else {
            throw AppleCMSError.invalidURL
        }
        return try await fetchVideos(from: url, source: source)
    }

    func fetchDetail(source: VideoSource, vodID: String) async throws -> VideoItem? {
        var components = URLComponents(string: source.apiURL)
        var items = components?.queryItems ?? []
        items.append(URLQueryItem(name: "ac", value: "detail"))
        items.append(URLQueryItem(name: "ids", value: vodID))
        components?.queryItems = items

        guard let url = components?.url else {
            throw AppleCMSError.invalidURL
        }
        return try await fetchVideos(from: url, source: source).first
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

    /// Measures response latency in milliseconds for a given source; returns nil on failure.
    func ping(source: VideoSource) async -> Int? {
        var components = URLComponents(string: source.apiURL)
        var items = components?.queryItems ?? []
        items.append(URLQueryItem(name: "ac", value: "list"))
        items.append(URLQueryItem(name: "pg", value: "1"))
        components?.queryItems = items
        guard let url = components?.url else { return nil }

        let start = Date()
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                return nil
            }
            return Int(Date().timeIntervalSince(start) * 1000)
        } catch {
            return nil
        }
    }

    private func fetchVideos(from url: URL, source: VideoSource) async throws -> [VideoItem] {
        let (data, response) = try await session.data(from: url)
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

        // Prioritize direct HLS (.m3u8) / MP4 streams over web-embed links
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

        return order.compactMap { key in
            guard let variants = map[key], let first = variants.first else { return nil }
            let primary = variants.first(where: { $0.preferredPlayGroup?.isDirectPlayable == true }) ?? first
            return AggregatedVideo(normalizedTitle: key, primary: primary, variants: variants)
        }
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
