import Foundation

struct LiveSource: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var url: String
    var isEnabled: Bool

    init(
        id: String = UUID().uuidString,
        name: String,
        url: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.url = VideoSource.normalizeURL(url)
        self.isEnabled = isEnabled
    }
}

struct LiveChannel: Identifiable, Codable, Hashable {
    var id: String { "\(group)_\(name)_\(streamURL)" }
    let name: String
    let group: String
    let logoURL: String?
    let streamURL: String
}

/// Parses both standard M3U/M3U8 playlists and TVBox-style `group,#genre#` TXT playlists.
enum LivePlaylistParser {
    static func parse(_ content: String) -> [LiveChannel] {
        let lines = content.components(separatedBy: .newlines)
        if content.contains("#EXTM3U") || content.contains("#EXTINF") {
            return parseM3U(lines)
        }
        return parseTXT(lines)
    }

    private static func parseM3U(_ lines: [String]) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var pendingName = ""
        var pendingGroup = "未分類"
        var pendingLogo: String?

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("#EXTINF:") {
                pendingGroup = extractAttribute(named: "group-title", from: line) ?? "未分類"
                pendingLogo = extractAttribute(named: "tvg-logo", from: line)
                if let commaIdx = line.lastIndex(of: ",") {
                    pendingName = String(line[line.index(after: commaIdx)...]).trimmingCharacters(in: .whitespaces)
                } else {
                    pendingName = extractAttribute(named: "tvg-name", from: line) ?? "未知頻道"
                }
            } else if !line.hasPrefix("#"), isHTTPURL(line) {
                let name = pendingName.isEmpty ? "頻道 \(channels.count + 1)" : pendingName
                channels.append(LiveChannel(
                    name: name,
                    group: pendingGroup.isEmpty ? "未分類" : pendingGroup,
                    logoURL: pendingLogo,
                    streamURL: line
                ))
                pendingName = ""
                pendingLogo = nil
            }
        }
        return channels
    }

    private static func parseTXT(_ lines: [String]) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var currentGroup = "預設頻道"

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            if line.contains(",#genre#") {
                let groupName = line.replacingOccurrences(of: ",#genre#", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if !groupName.isEmpty {
                    currentGroup = groupName
                }
                continue
            }

            guard let commaIdx = line.firstIndex(of: ",") else { continue }
            let name = String(line[..<commaIdx]).trimmingCharacters(in: .whitespaces)
            let urlsPart = String(line[line.index(after: commaIdx)...]).trimmingCharacters(in: .whitespaces)

            // Some TXT lines separate fallback URLs with '#'
            let candidateURLs = urlsPart.components(separatedBy: "#")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { isHTTPURL($0) }

            if let firstURL = candidateURLs.first, !name.isEmpty {
                channels.append(LiveChannel(
                    name: name,
                    group: currentGroup,
                    logoURL: nil,
                    streamURL: firstURL
                ))
            }
        }
        return channels
    }

    private static func extractAttribute(named key: String, from line: String) -> String? {
        let pattern = "\(key)=\"([^\"]*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, options: [], range: range),
              match.numberOfRanges >= 2,
              let swiftRange = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let val = String(line[swiftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return val.isEmpty ? nil : val
    }

    private static func isHTTPURL(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }
}
