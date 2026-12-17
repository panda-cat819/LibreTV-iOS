import Foundation

struct VideoSource: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var apiURL: String
    var backupURLs: [String]
    var detailURL: String?
    var isAdult: Bool
    var isEnabled: Bool
    var subscriptionID: String?

    init(
        id: String = UUID().uuidString,
        name: String,
        apiURL: String,
        backupURLs: [String] = [],
        detailURL: String? = nil,
        isAdult: Bool = false,
        isEnabled: Bool = true,
        subscriptionID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.apiURL = Self.normalizeURL(apiURL)
        self.backupURLs = backupURLs.map { Self.normalizeURL($0) }
        self.detailURL = detailURL.map { Self.normalizeURL($0) }
        self.isAdult = isAdult
        self.isEnabled = isEnabled
        self.subscriptionID = subscriptionID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.name = try c.decode(String.self, forKey: .name)
        self.apiURL = try c.decode(String.self, forKey: .apiURL)
        self.backupURLs = try c.decodeIfPresent([String].self, forKey: .backupURLs) ?? []
        self.detailURL = try c.decodeIfPresent(String.self, forKey: .detailURL)
        self.isAdult = try c.decodeIfPresent(Bool.self, forKey: .isAdult) ?? false
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.subscriptionID = try c.decodeIfPresent(String.self, forKey: .subscriptionID)
    }

    var allCandidateURLs: [String] {
        [apiURL] + backupURLs
    }

    static func normalizeURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") || trimmed.hasSuffix("?") || trimmed.hasSuffix("#") {
            trimmed.removeLast()
        }
        return trimmed
    }

    var hostDisplay: String {
        URL(string: apiURL)?.host ?? apiURL
    }
}

struct SourceSubscription: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var url: String
    var lastSyncedAt: Date?
    var sourceCount: Int = 0
}

struct ParsedSourceImport {
    let listName: String?
    let sources: [VideoSource]
    let skippedCount: Int
    let formatLabel: String
}

enum SourceListParserError: LocalizedError {
    case invalidEncoding
    case invalidJSON(String)
    case noSupportedSources

    var errorDescription: String? {
        switch self {
        case .invalidEncoding:
            return "無法解析文字編碼（請確認為 UTF-8 JSON）"
        case .invalidJSON(let detail):
            return "JSON 格式錯誤：\(detail)"
        case .noSupportedSources:
            return "找不到可用的 Apple CMS 點播源"
        }
    }
}

/// Parses LibreTV-SourceList JSON (v1/v2), bare arrays, source-catalog arrays, and TVBox single-repo configs.
enum SourceListParser {
    static func parse(data: Data, subscriptionID: String? = nil) throws -> ParsedSourceImport {
        guard let rawText = String(data: data, encoding: .utf8) else {
            throw SourceListParserError.invalidEncoding
        }
        return try parse(jsonString: rawText, subscriptionID: subscriptionID)
    }

    static func parse(jsonString: String, subscriptionID: String? = nil) throws -> ParsedSourceImport {
        let cleaned = sanitizeRelaxedJSON(jsonString)
        guard let data = cleaned.data(using: .utf8) else {
            throw SourceListParserError.invalidEncoding
        }

        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw SourceListParserError.invalidJSON(error.localizedDescription)
        }

        // 1. Bare array: LibreTV bare sources OR source-catalog ({ baseUrl })
        if let array = jsonObject as? [[String: Any]] {
            return try parseBareArray(array, subscriptionID: subscriptionID)
        }

        // 2. Object: LibreTV-SourceList OR TVBox config ({ sites })
        if let dict = jsonObject as? [String: Any] {
            if let sites = dict["sites"] as? [[String: Any]] {
                return try parseTVBox(dict: dict, sites: sites, subscriptionID: subscriptionID)
            }
            if let rawSources = dict["sources"] as? [[String: Any]] {
                let listName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsed = parseLibreTVSourceItems(rawSources, subscriptionID: subscriptionID)
                guard !parsed.sources.isEmpty else {
                    throw SourceListParserError.noSupportedSources
                }
                return ParsedSourceImport(
                    listName: listName?.isEmpty == true ? nil : listName,
                    sources: parsed.sources,
                    skippedCount: parsed.skipped,
                    formatLabel: "LibreTV 源列表"
                )
            }
        }

        throw SourceListParserError.noSupportedSources
    }

    private static func parseBareArray(
        _ items: [[String: Any]],
        subscriptionID: String?
    ) throws -> ParsedSourceImport {
        let isCatalog = !items.isEmpty && items.allSatisfy { $0["baseUrl"] is String }
        var result: [VideoSource] = []
        var seen = Set<String>()
        var skipped = 0

        for item in items {
            if isCatalog {
                if let enabled = item["enabled"] as? Bool, !enabled {
                    skipped += 1
                    continue
                }
                guard let rawURL = item["baseUrl"] as? String,
                      let normalized = validateHTTPURL(rawURL),
                      seen.insert(normalized).inserted else {
                    skipped += 1
                    continue
                }
                let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                result.append(VideoSource(
                    name: (name?.isEmpty == false ? name! : hostFallback(normalized)),
                    apiURL: normalized,
                    isAdult: (item["isAdult"] as? Bool) ?? false,
                    isEnabled: true,
                    subscriptionID: subscriptionID
                ))
            } else {
                guard let rawURL = item["url"] as? String,
                      let normalized = validateHTTPURL(rawURL),
                      seen.insert(normalized).inserted else {
                    skipped += 1
                    continue
                }
                let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let detail = (item["detail"] as? String).flatMap { validateHTTPURL($0) }
                result.append(VideoSource(
                    name: (name?.isEmpty == false ? name! : hostFallback(normalized)),
                    apiURL: normalized,
                    detailURL: detail,
                    isAdult: (item["isAdult"] as? Bool) ?? false,
                    isEnabled: true,
                    subscriptionID: subscriptionID
                ))
            }
            if result.count >= 100 { break }
        }

        guard !result.isEmpty else {
            throw SourceListParserError.noSupportedSources
        }
        return ParsedSourceImport(
            listName: nil,
            sources: result,
            skippedCount: skipped,
            formatLabel: isCatalog ? "介面目錄 (source-catalog)" : "LibreTV 源陣列"
        )
    }

    private static func parseLibreTVSourceItems(
        _ items: [[String: Any]],
        subscriptionID: String?
    ) -> (sources: [VideoSource], skipped: Int) {
        var result: [VideoSource] = []
        var seen = Set<String>()
        var skipped = 0

        for item in items {
            guard let rawURL = item["url"] as? String,
                  let normalized = validateHTTPURL(rawURL),
                  seen.insert(normalized).inserted else {
                skipped += 1
                continue
            }
            let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (item["detail"] as? String).flatMap { validateHTTPURL($0) }
            let isAdult = (item["isAdult"] as? Bool) ?? false
            result.append(VideoSource(
                name: (name?.isEmpty == false ? name! : hostFallback(normalized)),
                apiURL: normalized,
                detailURL: detail,
                isAdult: isAdult,
                isEnabled: !isAdult,
                subscriptionID: subscriptionID
            ))
            if result.count >= 100 { break }
        }
        return (result, skipped)
    }

    private static func parseTVBox(
        dict: [String: Any],
        sites: [[String: Any]],
        subscriptionID: String?
    ) throws -> ParsedSourceImport {
        var result: [VideoSource] = []
        var seen = Set<String>()
        var skipped = 0

        for site in sites {
            if let searchable = site["searchable"] as? Int, searchable == 0 {
                skipped += 1
                continue
            }
            guard let api = site["api"] as? String,
                  let normalized = validateHTTPURL(api) else {
                skipped += 1
                continue
            }
            let typeVal = site["type"] as? Int
            let isCMSJSON = (typeVal == 1) ||
                ((typeVal == nil || typeVal == 0) && normalized.localizedCaseInsensitiveContains("api.php/provide/vod"))

            guard isCMSJSON else {
                skipped += 1
                continue
            }
            guard seen.insert(normalized).inserted else { continue }

            let name = (site["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(VideoSource(
                name: (name?.isEmpty == false ? name! : hostFallback(normalized)),
                apiURL: normalized,
                isAdult: false,
                isEnabled: true,
                subscriptionID: subscriptionID
            ))
            if result.count >= 100 { break }
        }

        guard !result.isEmpty else {
            throw SourceListParserError.noSupportedSources
        }

        let listName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedSourceImport(
            listName: listName?.isEmpty == true ? nil : listName,
            sources: result,
            skippedCount: skipped,
            formatLabel: "TVBox 配置"
        )
    }

    private static func validateHTTPURL(_ raw: String) -> String? {
        let normalized = VideoSource.normalizeURL(raw)
        guard let url = URL(string: normalized),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            return nil
        }
        return normalized
    }

    private static func hostFallback(_ urlString: String) -> String {
        URL(string: urlString)?.host ?? "未命名片源"
    }

    /// Removes `//` full-line or inline comments outside strings and trailing commas common in TVBox JSON.
    private static func sanitizeRelaxedJSON(_ input: String) -> String {
        var output = ""
        output.reserveCapacity(input.count)
        let chars = Array(input)
        var i = 0
        var inString = false
        var escaped = false

        while i < chars.count {
            let c = chars[i]
            if inString {
                if escaped {
                    output.append(c)
                    escaped = false
                } else if c == "\\" {
                    output.append(c)
                    escaped = true
                } else if c == "\"" {
                    output.append(c)
                    inString = false
                } else if c == "\n" || c == "\r" {
                    output.append(" ")
                } else {
                    output.append(c)
                }
                i += 1
            } else {
                if c == "\"" {
                    inString = true
                    output.append(c)
                    i += 1
                } else if c == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                    i += 2
                    while i < chars.count && chars[i] != "\n" && chars[i] != "\r" {
                        i += 1
                    }
                } else if c == "/" && i + 1 < chars.count && chars[i + 1] == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") {
                        i += 1
                    }
                    i += 2
                } else {
                    output.append(c)
                    i += 1
                }
            }
        }

        // Remove trailing commas before } or ]
        if let regex = try? NSRegularExpression(pattern: ",\\s*([}\\]])", options: []) {
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = regex.stringByReplacingMatches(in: output, options: [], range: range, withTemplate: "$1")
        }

        return output
    }
}
