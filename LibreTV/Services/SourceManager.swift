import Foundation
import SwiftUI

@MainActor
final class SourceManager: ObservableObject {
    static let shared = SourceManager()

    @Published var sources: [VideoSource] = []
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
        static let subscriptions = "libretv_subscriptions_v1"
        static let filterAdult = "libretv_filter_adult_v1"
    }

    var activeSources: [VideoSource] {
        sources.filter { source in
            source.isEnabled && (!filterAdultContent || !source.isAdult)
        }
    }

    init() {
        if UserDefaults.standard.object(forKey: Keys.filterAdult) != nil {
            filterAdultContent = UserDefaults.standard.bool(forKey: Keys.filterAdult)
        }
        load()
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

        // Replace old sources belonging to this subscription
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
        let payload: [String: Any] = [
            "name": "LibreTV iOS 匯出清單",
            "version": 2,
            "sources": exportItems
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

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Keys.sources),
           let decoded = try? JSONDecoder().decode([VideoSource].self, from: data) {
            sources = decoded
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
        if let data = try? JSONEncoder().encode(subscriptions) {
            UserDefaults.standard.set(data, forKey: Keys.subscriptions)
        }
    }
}
