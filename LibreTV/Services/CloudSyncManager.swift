import Foundation
import Network

// MARK: - Portable Cross-Platform Cloud DTOs (100% compatible with Android & macOS)

struct CloudEpisodeProgress: Codable {
    var episodeIndex: Int
    var episodeTitle: String
    var positionSeconds: Double
    var durationSeconds: Double
    var updatedAtMillis: Int64
}

struct CloudShowPlaybackRecord: Codable {
    var showTitle: String
    var lastEpisodeIndex: Int
    var lastEpisodeTitle: String
    var lastGroupName: String
    var lastPositionSeconds: Double
    var lastDurationSeconds: Double
    var episodePositions: [Int: CloudEpisodeProgress]
    var updatedAtMillis: Int64
}

struct CloudWatchHistoryItem: Codable {
    var video: VideoItem
    var groupName: String
    var episodeIndex: Int
    var episodeTitle: String
    var positionSeconds: Double
    var durationSeconds: Double
    var updatedAtMillis: Int64
}

struct CloudAuthSession: Codable {
    var uid: String
    var email: String
    var idToken: String
    var refreshToken: String
    var expiresAtEpoch: Double
}

@MainActor
final class CloudSyncManager: ObservableObject {
    static let shared = CloudSyncManager()

    private let projectID = "horizontal-symbol-04flp"
    private let databaseID = "pandatv-db"
    private let apiKey = "AIzaSyCd85Pc4faOWSDlVO7y-7BkU1UHNaZibmA"

    private let sessionKey = "pandatv_cloud_auth_session_v1"
    private let lastSyncKey = "pandatv_cloud_last_sync_v1"
    private let pendingHistorySyncKey = "pandatv_pending_history_sync_v1"

    @Published var session: CloudAuthSession?
    @Published var isSyncing: Bool = false
    @Published var lastSyncDate: Date?
    @Published var lastError: String?

    var isSignedIn: Bool { session != nil }
    var userEmail: String { session?.email ?? "" }

    private var isApplyingRemote = false
    private var historyPushTask: Task<Void, Never>?
    private var favoritesPushTask: Task<Void, Never>?
    private var skipRulesPushTask: Task<Void, Never>?
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.pandatv.cloudsync.network")

    private var firestoreBaseURL: String {
        "https://firestore.googleapis.com/v1/projects/\(projectID)/databases/\(databaseID)/documents"
    }

    init() {
        loadSession()
        startNetworkReconnectMonitor()
    }

    private func startNetworkReconnectMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isSignedIn,
                      UserDefaults.standard.bool(forKey: self.pendingHistorySyncKey) else { return }
                await self.syncAll(isInitialMerge: true)
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    // MARK: - Auth

    func signUp(email: String, password: String) async throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.contains("@"), trimmed.contains(".") else {
            throw CloudError.message("請輸入有效的 Email 地址")
        }
        guard password.count >= 6 else {
            throw CloudError.message("密碼長度至少需要 6 個字元")
        }
        let newSession = try await performAuthRequest(
            endpoint: "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=\(apiKey)",
            email: trimmed,
            password: password
        )
        saveSession(newSession)
        try? await upsertUserProfile(session: newSession)
        await syncAll(isInitialMerge: true)
    }

    func signIn(email: String, password: String) async throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, !password.isEmpty else {
            throw CloudError.message("請輸入 Email 與密碼")
        }
        let newSession = try await performAuthRequest(
            endpoint: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=\(apiKey)",
            email: trimmed,
            password: password
        )
        saveSession(newSession)
        try? await upsertUserProfile(session: newSession)
        await syncAll(isInitialMerge: true)
    }

    func signOut() {
        historyPushTask?.cancel()
        favoritesPushTask?.cancel()
        skipRulesPushTask?.cancel()
        session = nil
        lastError = nil
        UserDefaults.standard.removeObject(forKey: sessionKey)
        UserDefaults.standard.removeObject(forKey: pendingHistorySyncKey)
    }

    // MARK: - Scheduled Background Pushes

    func scheduleHistoryPush() {
        guard isSignedIn, !isApplyingRemote else { return }
        UserDefaults.standard.set(true, forKey: pendingHistorySyncKey)
        historyPushTask?.cancel()
        historyPushTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            await pushHistoryOnly()
        }
    }

    func scheduleFavoritesPush() {
        guard isSignedIn, !isApplyingRemote else { return }
        favoritesPushTask?.cancel()
        favoritesPushTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await pushFavoritesOnly()
        }
    }

    func scheduleSkipRulesPush() {
        guard isSignedIn, !isApplyingRemote else { return }
        skipRulesPushTask?.cancel()
        skipRulesPushTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await pushSkipRulesOnly()
        }
    }

    // MARK: - Full Two-Way Sync

    func syncAll(isInitialMerge: Bool = true) async {
        guard isSignedIn, !isSyncing else { return }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        do {
            let (uid, token) = try await ensureValidToken()
            async let remoteHistoryDoc = getDocument(path: "users/\(uid)/sync/history", token: token)
            async let remoteFavDoc = getDocument(path: "users/\(uid)/sync/favorites", token: token)
            async let remoteSkipDoc = getDocument(path: "users/\(uid)/sync/skipRules", token: token)

            let (histFields, favFields, skipFields) = try await (remoteHistoryDoc, remoteFavDoc, remoteSkipDoc)

            isApplyingRemote = true
            defer { isApplyingRemote = false }

            // 1. Merge History & Show Timecode Records
            if let histFields {
                mergeRemoteHistory(fields: histFields)
            }
            // 2. Merge Favorites
            if let favFields {
                mergeRemoteFavorites(fields: favFields, unionWithLocal: isInitialMerge)
            }
            // 3. Merge Skip Rules
            if let skipFields {
                mergeRemoteSkipRules(fields: skipFields)
            }

            // Push unified state back to cloud
            try await pushHistory(uid: uid, token: token)
            try await pushFavorites(uid: uid, token: token)
            try await pushSkipRules(uid: uid, token: token)

            let now = Date()
            lastSyncDate = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastSyncKey)
            UserDefaults.standard.set(false, forKey: pendingHistorySyncKey)
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Individual Pushes

    private func pushHistoryOnly() async {
        guard isSignedIn else { return }
        do {
            let (uid, token) = try await ensureValidToken()
            try await pushHistory(uid: uid, token: token)
            let now = Date()
            lastSyncDate = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastSyncKey)
            UserDefaults.standard.set(false, forKey: pendingHistorySyncKey)
            lastError = nil
        } catch {
            UserDefaults.standard.set(true, forKey: pendingHistorySyncKey)
            lastError = error.localizedDescription
        }
    }

    private func pushFavoritesOnly() async {
        guard isSignedIn else { return }
        do {
            let (uid, token) = try await ensureValidToken()
            try await pushFavorites(uid: uid, token: token)
            let now = Date()
            lastSyncDate = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastSyncKey)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func pushSkipRulesOnly() async {
        guard isSignedIn else { return }
        do {
            let (uid, token) = try await ensureValidToken()
            try await pushSkipRules(uid: uid, token: token)
            let now = Date()
            lastSyncDate = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastSyncKey)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func pushHistory(uid: String, token: String) async throws {
        let history = HistoryManager.shared
        var cloudItems: [CloudWatchHistoryItem] = history.items.prefix(80).map { item in
            CloudWatchHistoryItem(
                video: compactVideo(item.video),
                groupName: item.groupName,
                episodeIndex: item.episodeIndex,
                episodeTitle: item.episodeTitle,
                positionSeconds: item.positionSeconds,
                durationSeconds: item.durationSeconds,
                updatedAtMillis: Int64(item.updatedAt.timeIntervalSince1970 * 1000)
            )
        }
        var itemsJson = encodeJSONString(cloudItems) ?? "[]"
        if itemsJson.utf8.count > 280_000 {
            cloudItems = Array(cloudItems.prefix(40))
            itemsJson = encodeJSONString(cloudItems) ?? "[]"
        }

        var cloudRecords: [String: CloudShowPlaybackRecord] = [:]
        for (k, rec) in history.showRecords {
            var epMap: [Int: CloudEpisodeProgress] = [:]
            for (epIdx, ep) in rec.episodePositions {
                epMap[epIdx] = CloudEpisodeProgress(
                    episodeIndex: ep.episodeIndex,
                    episodeTitle: ep.episodeTitle,
                    positionSeconds: ep.positionSeconds,
                    durationSeconds: ep.durationSeconds,
                    updatedAtMillis: Int64(ep.updatedAt.timeIntervalSince1970 * 1000)
                )
            }
            cloudRecords[k] = CloudShowPlaybackRecord(
                showTitle: rec.showTitle,
                lastEpisodeIndex: rec.lastEpisodeIndex,
                lastEpisodeTitle: rec.lastEpisodeTitle,
                lastGroupName: rec.lastGroupName,
                lastPositionSeconds: rec.lastPositionSeconds,
                lastDurationSeconds: rec.lastDurationSeconds,
                episodePositions: epMap,
                updatedAtMillis: Int64(rec.updatedAt.timeIntervalSince1970 * 1000)
            )
        }
        var recordsJson = encodeJSONString(cloudRecords) ?? "{}"
        if recordsJson.utf8.count > 280_000 {
            let sortedPairs = cloudRecords.sorted { $0.value.updatedAtMillis > $1.value.updatedAtMillis }
            let trimmed = Dictionary(uniqueKeysWithValues: Array(sortedPairs.prefix(60)))
            recordsJson = encodeJSONString(trimmed) ?? "{}"
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let fields: [String: Any] = [
            "uid": ["stringValue": uid],
            "itemsJson": ["stringValue": itemsJson],
            "recordsJson": ["stringValue": recordsJson],
            "updatedAt": ["integerValue": "\(nowMs)"]
        ]
        try await patchDocument(path: "users/\(uid)/sync/history", fields: fields, token: token)
    }

    private func pushFavorites(uid: String, token: String) async throws {
        let favs = FavoritesManager.shared
        let compactVideos = favs.favoriteVideos.prefix(150).map { compactVideo($0) }
        let videosJson = encodeJSONString(compactVideos) ?? "[]"
        let channelsJson = encodeJSONString(Array(favs.favoriteChannels.prefix(150))) ?? "[]"
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let fields: [String: Any] = [
            "uid": ["stringValue": uid],
            "videosJson": ["stringValue": videosJson],
            "channelsJson": ["stringValue": channelsJson],
            "updatedAt": ["integerValue": "\(nowMs)"]
        ]
        try await patchDocument(path: "users/\(uid)/sync/favorites", fields: fields, token: token)
    }

    private func pushSkipRules(uid: String, token: String) async throws {
        let skip = SkipManager.shared
        let rulesJson = encodeJSONString(skip.rules) ?? "{}"
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let fields: [String: Any] = [
            "uid": ["stringValue": uid],
            "globalAutoSkipEnabled": ["booleanValue": skip.globalAutoSkipEnabled],
            "rulesJson": ["stringValue": rulesJson],
            "updatedAt": ["integerValue": "\(nowMs)"]
        ]
        try await patchDocument(path: "users/\(uid)/sync/skipRules", fields: fields, token: token)
    }

    // MARK: - Merge Helpers

    private func mergeRemoteHistory(fields: [String: Any]) {
        let history = HistoryManager.shared
        if let itemsStr = stringField("itemsJson", in: fields),
           let data = itemsStr.data(using: .utf8),
           let remoteItems = try? JSONDecoder().decode([CloudWatchHistoryItem].self, from: data) {
            var mergedByTitle: [String: WatchHistoryItem] = [:]
            for item in history.items {
                let key = history.normalizedKey(item.video.title)
                mergedByTitle[key] = item
            }
            for r in remoteItems {
                let converted = WatchHistoryItem(
                    video: r.video,
                    groupName: r.groupName,
                    episodeIndex: r.episodeIndex,
                    episodeTitle: r.episodeTitle,
                    positionSeconds: r.positionSeconds,
                    durationSeconds: r.durationSeconds,
                    updatedAt: Date(timeIntervalSince1970: Double(r.updatedAtMillis) / 1000.0)
                )
                let key = history.normalizedKey(converted.video.title)
                if let existing = mergedByTitle[key] {
                    if converted.updatedAt > existing.updatedAt {
                        mergedByTitle[key] = converted
                    }
                } else {
                    mergedByTitle[key] = converted
                }
            }
            let sorted = mergedByTitle.values.sorted { $0.updatedAt > $1.updatedAt }
            history.applyCloudMerge(items: Array(sorted.prefix(100)), showRecords: nil)
        }

        if let recStr = stringField("recordsJson", in: fields),
           let data = recStr.data(using: .utf8),
           let remoteRecs = try? JSONDecoder().decode([String: CloudShowPlaybackRecord].self, from: data) {
            var merged = history.showRecords
            for (key, r) in remoteRecs {
                let remoteDate = Date(timeIntervalSince1970: Double(r.updatedAtMillis) / 1000.0)
                var epPositions: [Int: EpisodeProgress] = [:]
                for (epIdx, ep) in r.episodePositions {
                    epPositions[epIdx] = EpisodeProgress(
                        episodeIndex: ep.episodeIndex,
                        episodeTitle: ep.episodeTitle,
                        positionSeconds: ep.positionSeconds,
                        durationSeconds: ep.durationSeconds,
                        updatedAt: Date(timeIntervalSince1970: Double(ep.updatedAtMillis) / 1000.0)
                    )
                }
                let converted = ShowPlaybackRecord(
                    showTitle: r.showTitle,
                    lastEpisodeIndex: r.lastEpisodeIndex,
                    lastEpisodeTitle: r.lastEpisodeTitle,
                    lastGroupName: r.lastGroupName,
                    lastPositionSeconds: r.lastPositionSeconds,
                    lastDurationSeconds: r.lastDurationSeconds,
                    episodePositions: epPositions,
                    updatedAt: remoteDate
                )
                if var local = merged[key] {
                    for (epIdx, rEp) in converted.episodePositions {
                        if let lEp = local.episodePositions[epIdx] {
                            if rEp.updatedAt > lEp.updatedAt {
                                local.episodePositions[epIdx] = rEp
                            }
                        } else {
                            local.episodePositions[epIdx] = rEp
                        }
                    }
                    if converted.updatedAt > local.updatedAt {
                        local.lastEpisodeIndex = converted.lastEpisodeIndex
                        local.lastEpisodeTitle = converted.lastEpisodeTitle
                        if !converted.lastGroupName.isEmpty {
                            local.lastGroupName = converted.lastGroupName
                        }
                        local.lastPositionSeconds = converted.lastPositionSeconds
                        local.lastDurationSeconds = converted.lastDurationSeconds
                        local.updatedAt = converted.updatedAt
                    }
                    merged[key] = local
                } else {
                    merged[key] = converted
                }
            }
            history.applyCloudMerge(items: nil, showRecords: merged)
        }
    }

    private func mergeRemoteFavorites(fields: [String: Any], unionWithLocal: Bool) {
        let favs = FavoritesManager.shared
        var mergedVideos = favs.favoriteVideos
        var mergedChannels = favs.favoriteChannels

        if let vStr = stringField("videosJson", in: fields),
           let data = vStr.data(using: .utf8),
           let remoteVideos = try? JSONDecoder().decode([VideoItem].self, from: data) {
            if unionWithLocal {
                var seen = Set(mergedVideos.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
                for rv in remoteVideos {
                    let key = rv.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if seen.insert(key).inserted {
                        mergedVideos.append(rv)
                    }
                }
            } else {
                mergedVideos = remoteVideos
            }
        }

        if let cStr = stringField("channelsJson", in: fields),
           let data = cStr.data(using: .utf8),
           let remoteChannels = try? JSONDecoder().decode([LiveChannel].self, from: data) {
            if unionWithLocal {
                var seen = Set(mergedChannels.map { $0.streamURL })
                for rc in remoteChannels {
                    if seen.insert(rc.streamURL).inserted {
                        mergedChannels.append(rc)
                    }
                }
            } else {
                mergedChannels = remoteChannels
            }
        }
        favs.applyCloudMerge(videos: mergedVideos, channels: mergedChannels)
    }

    private func mergeRemoteSkipRules(fields: [String: Any]) {
        let skip = SkipManager.shared
        var globalEnabled = skip.globalAutoSkipEnabled
        if let val = (fields["globalAutoSkipEnabled"] as? [String: Any])?["booleanValue"] as? Bool {
            globalEnabled = val
        }
        var merged = skip.rules
        if let rStr = stringField("rulesJson", in: fields),
           let data = rStr.data(using: .utf8),
           let remoteRules = try? JSONDecoder().decode([String: SkipRule].self, from: data) {
            for (k, v) in remoteRules where merged[k] == nil {
                merged[k] = v
            }
        }
        skip.applyCloudMerge(globalEnabled: globalEnabled, rules: merged)
    }

    // MARK: - REST Plumbing

    private func performAuthRequest(endpoint: String, email: String, password: String) async throws -> CloudAuthSession {
        guard let url = URL(string: endpoint) else { throw CloudError.message("無效的驗證網址") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        let payload: [String: Any] = [
            "email": email,
            "password": password,
            "returnSecureToken": true
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if status >= 400 {
            let errCode = ((obj["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \(status)"
            throw CloudError.message(friendlyAuthError(errCode))
        }
        guard let idToken = obj["idToken"] as? String,
              let refreshToken = obj["refreshToken"] as? String,
              let uid = obj["localId"] as? String else {
            throw CloudError.message("登入回應格式異常")
        }
        let expiresIn = Double((obj["expiresIn"] as? String) ?? "3600") ?? 3600
        return CloudAuthSession(
            uid: uid,
            email: (obj["email"] as? String) ?? email,
            idToken: idToken,
            refreshToken: refreshToken,
            expiresAtEpoch: Date().timeIntervalSince1970 + expiresIn
        )
    }

    private func ensureValidToken() async throws -> (String, String) {
        guard var current = session else { throw CloudError.message("尚未登入帳號") }
        if current.expiresAtEpoch - Date().timeIntervalSince1970 > 120 {
            return (current.uid, current.idToken)
        }
        guard let url = URL(string: "https://securetoken.googleapis.com/v1/token?key=\(apiKey)") else {
            throw CloudError.message("無效的權杖網址")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        let body: [String: Any] = [
            "grant_type": "refresh_token",
            "refresh_token": current.refreshToken
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if status >= 400 {
            throw CloudError.message("登入工作階段已過期，請重新登入")
        }
        guard let newToken = obj["id_token"] as? String else {
            throw CloudError.message("無法更新登入權杖")
        }
        let newRefresh = (obj["refresh_token"] as? String) ?? current.refreshToken
        let expiresIn = Double((obj["expires_in"] as? String) ?? "3600") ?? 3600
        current.idToken = newToken
        current.refreshToken = newRefresh
        current.expiresAtEpoch = Date().timeIntervalSince1970 + expiresIn
        saveSession(current)
        return (current.uid, current.idToken)
    }

    private func upsertUserProfile(session: CloudAuthSession) async throws {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let fields: [String: Any] = [
            "uid": ["stringValue": session.uid],
            "email": ["stringValue": session.email],
            "updatedAt": ["integerValue": "\(nowMs)"]
        ]
        try await patchDocument(path: "users/\(session.uid)", fields: fields, token: session.idToken)
    }

    private func getDocument(path: String, token: String) async throws -> [String: Any]? {
        guard let url = URL(string: "\(firestoreBaseURL)/\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        if status >= 400 {
            throw CloudError.message("雲端讀取失敗 (HTTP \(status))")
        }
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return obj["fields"] as? [String: Any]
    }

    private func patchDocument(path: String, fields: [String: Any], token: String) async throws {
        guard let url = URL(string: "\(firestoreBaseURL)/\(path)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "PATCH"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        req.httpBody = try JSONSerialization.data(withJSONObject: ["fields": fields])
        let (_, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 400 {
            throw CloudError.message("雲端寫入失敗 (HTTP \(status))")
        }
    }

    private func compactVideo(_ video: VideoItem) -> VideoItem {
        VideoItem(
            vodID: video.vodID,
            sourceID: video.sourceID,
            sourceName: video.sourceName,
            title: video.title,
            posterURL: video.posterURL,
            remarks: video.remarks,
            year: video.year,
            area: video.area,
            category: video.category,
            actors: video.actors,
            director: video.director,
            synopsis: video.synopsis.map { String($0.prefix(200)) },
            hits: video.hits,
            score: video.score,
            playGroups: []
        )
    }

    private func stringField(_ key: String, in fields: [String: Any]) -> String? {
        (fields[key] as? [String: Any])?["stringValue"] as? String
    }

    private func encodeJSONString<T: Encodable>(_ value: T) -> String? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func friendlyAuthError(_ code: String) -> String {
        if code.contains("EMAIL_EXISTS") { return "此 Email 已被註冊，請直接登入" }
        if code.contains("INVALID_LOGIN_CREDENTIALS") || code.contains("EMAIL_NOT_FOUND") || code.contains("INVALID_PASSWORD") {
            return "Email 或密碼不正確"
        }
        if code.contains("WEAK_PASSWORD") { return "密碼長度至少需要 6 個字元" }
        if code.contains("INVALID_EMAIL") { return "Email 格式不正確" }
        if code.contains("TOO_MANY_ATTEMPTS") { return "嘗試次數過多，請稍後再試" }
        return "操作失敗：\(code)"
    }

    private func loadSession() {
        if let data = UserDefaults.standard.data(forKey: sessionKey),
           let decoded = try? JSONDecoder().decode(CloudAuthSession.self, from: data) {
            session = decoded
        }
        let ts = UserDefaults.standard.double(forKey: lastSyncKey)
        if ts > 0 {
            lastSyncDate = Date(timeIntervalSince1970: ts)
        }
    }

    private func saveSession(_ newSession: CloudAuthSession) {
        session = newSession
        if let data = try? JSONEncoder().encode(newSession) {
            UserDefaults.standard.set(data, forKey: sessionKey)
        }
    }

    enum CloudError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self {
            case .message(let msg): return msg
            }
        }
    }
}
