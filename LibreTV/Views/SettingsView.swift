import SwiftUI

struct SettingsView: View {
    @ObservedObject private var sourceManager = SourceManager.shared
    @ObservedObject private var historyManager = HistoryManager.shared
    @ObservedObject private var downloadManager = DownloadManager.shared
    @ObservedObject private var cloudSync = CloudSyncManager.shared

    @State private var activeSheet: SourceSheetMode?
    @State private var showCloudAuthSheet = false
    @State private var statusBanner: String?
    @State private var isTestingLatency = false

    var body: some View {
        NavigationStack {
            List {
                if let banner = statusBanner {
                    Section {
                        Text(banner)
                            .font(.footnote)
                            .foregroundStyle(.green)
                    }
                }

                Section {
                    if cloudSync.isSignedIn {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cloudSync.userEmail)
                                    .font(.subheadline.weight(.semibold))
                                if let synced = cloudSync.lastSyncDate {
                                    Text("上次同步：\(synced.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("已登入，將自動同步紀錄與收藏")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if cloudSync.isSyncing {
                                ProgressView()
                            }
                        }

                        if let err = cloudSync.lastError {
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }

                        Button {
                            Task {
                                await cloudSync.syncAll(isInitialMerge: true)
                                if cloudSync.lastError == nil {
                                    showBanner("雲端同步完成")
                                }
                            }
                        } label: {
                            Label(cloudSync.isSyncing ? "同步中…" : "立即同步至雲端", systemImage: "arrow.triangle.2.circlepath.circle")
                        }
                        .disabled(cloudSync.isSyncing)

                        Button(role: .destructive) {
                            cloudSync.signOut()
                            showBanner("已登出雲端帳號（本機資料保留）")
                        } label: {
                            Label("登出帳號", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } else {
                        Button {
                            showCloudAuthSheet = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "icloud.and.arrow.up.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("登入 / 註冊雲端帳號")
                                        .font(.subheadline.weight(.semibold))
                                    Text("跨 iPhone / Android / Mac 同步觀看紀錄、集數進度與收藏")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("☁️ 雲端帳號同步")
                }

                Section("新增與匯入片源") {
                    Button {
                        Task {
                            if let res = await sourceManager.syncDailyPresetSources(force: true) {
                                showBanner("已更新每日預設片源：\(res.vodCount) 點播源、\(res.liveCount) 直播源")
                            } else {
                                showBanner("每日片源更新失敗，請檢查網路或反代設定")
                            }
                        }
                    } label: {
                        HStack {
                            Label(
                                sourceManager.isSyncingDailyPreset ? "正在更新每日片源…" : "立即更新每日預設片源",
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                            Spacer()
                            if let dt = sourceManager.lastDailyPresetSyncDate {
                                Text(dt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(sourceManager.isSyncingDailyPreset)

                    Button {
                        activeSheet = .importSubscription
                    } label: {
                        Label("訂閱遠端清單（LibreTV / TVBox）", systemImage: "link.badge.plus")
                    }

                    Button {
                        activeSheet = .importJSON
                    } label: {
                        Label("貼上 JSON 批次匯入", systemImage: "doc.text.fill")
                    }

                    Button {
                        activeSheet = .addSingle
                    } label: {
                        Label("手動新增單一 Apple CMS 接口", systemImage: "plus.circle")
                    }
                }

                if !sourceManager.subscriptions.isEmpty {
                    Section("遠端訂閱 (\(sourceManager.subscriptions.count))") {
                        ForEach(sourceManager.subscriptions) { sub in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sub.name)
                                        .font(.subheadline.weight(.medium))
                                    Text("\(sub.sourceCount) 個片源 · \(sub.url)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    Task {
                                        do {
                                            let res = try await sourceManager.refreshSubscription(sub)
                                            showBanner("已同步「\(sub.name)」，共 \(res.sources.count) 個片源")
                                        } catch {
                                            showBanner("同步失敗：\(error.localizedDescription)")
                                        }
                                    }
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                sourceManager.deleteSubscription(sourceManager.subscriptions[idx])
                            }
                        }
                    }
                }

                Section {
                    if !sourceManager.latencyMap.isEmpty {
                        HStack(spacing: 10) {
                            Button {
                                let count = sourceManager.disableTimedOutSources()
                                showBanner(count > 0 ? "已自動停用 \(count) 個逾時片源" : "目前沒有已啟用的逾時片源")
                            } label: {
                                Label("停用逾時源", systemImage: "wifi.slash")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)

                            Button {
                                sourceManager.sortSourcesByLatency()
                                showBanner("已將連線最快的片源排到最上方")
                            } label: {
                                Label("按速度排序", systemImage: "arrow.up.arrow.down")
                                    .font(.caption.bold())
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 2)
                    }

                    if sourceManager.sources.isEmpty {
                        Text("目前尚無任何點播源，請從上方匯入或手動新增。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(sourceManager.sources) { source in
                            sourceRow(source)
                        }
                        .onDelete(perform: sourceManager.deleteSources)
                    }
                } header: {
                    HStack {
                        Text("點播片源 (\(sourceManager.activeSources.count)/\(sourceManager.sources.count) 啟用)")
                        Spacer()
                        if !sourceManager.sources.isEmpty {
                            Button(isTestingLatency ? "測速中…" : "一鍵測活") {
                                isTestingLatency = true
                                Task {
                                    await sourceManager.testAllSources()
                                    isTestingLatency = false
                                }
                            }
                            .font(.caption)
                            .disabled(isTestingLatency)
                        }
                    }
                }

                Section {
                    TextField("https://你的反代網域/?url=（選填，留空直連）", text: $sourceManager.proxyPrefixURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote)
                    if !sourceManager.proxyPrefixURL.isEmpty {
                        Button("清除反代網址（改回直連）", role: .destructive) {
                            sourceManager.proxyPrefixURL = ""
                            showBanner("已切換回直連模式")
                        }
                        .font(.caption)
                    }
                } header: {
                    Text("內地直連優化 / 自訂反代中轉")
                } footer: {
                    Text("在內地網路若大部分片源逾時，可先點上方「一鍵測活 → 停用逾時源」只留可直連片源；或填入自架 Cloudflare Worker 反代前綴加速連線。")
                }

                Section("直播片源 (\(sourceManager.activeLiveSources.count)/\(sourceManager.liveSources.count) 啟用)") {
                    ForEach(sourceManager.liveSources) { live in
                        HStack {
                            Button {
                                sourceManager.toggleLiveSource(live)
                            } label: {
                                Image(systemName: live.isEnabled ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(live.isEnabled ? Color.accentColor : .secondary)
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(live.name)
                                    .font(.subheadline.weight(.medium))
                                Text(live.url)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .onDelete(perform: sourceManager.deleteLiveSources)
                }

                Section("偏好與資料管理") {
                    Toggle("自動跳過片頭／片尾", isOn: Binding(
                        get: { SkipManager.shared.globalAutoSkipEnabled },
                        set: { SkipManager.shared.globalAutoSkipEnabled = $0 }
                    ))
                    Toggle("僅限 Wi-Fi 下載影片", isOn: $downloadManager.wifiOnlyDownloads)
                    Toggle("成人內容過濾 (隱藏 18+ 片源)", isOn: $sourceManager.filterAdultContent)

                    Button {
                        sourceManager.restoreDefaultSources()
                        showBanner("已恢復內建預設片源（整合點播源 + 34 個直播源）")
                    } label: {
                        Label("恢復內建預設片源", systemImage: "arrow.counterclockwise.circle")
                    }

                    if !sourceManager.sources.isEmpty {
                        Button {
                            let json = sourceManager.exportLibreTVJSON()
                            UIPasteboard.general.string = json
                            showBanner("已將 PandaTV 片源清單 JSON 複製到剪貼簿")
                        } label: {
                            Label("匯出片源 JSON（複製到剪貼簿）", systemImage: "square.and.arrow.up")
                        }
                    }

                    Button(role: .destructive) {
                        historyManager.clearAll()
                        showBanner("已清除所有觀看紀錄")
                    } label: {
                        Label("清除觀看紀錄 (\(historyManager.items.count))", systemImage: "clock.arrow.circlepath")
                    }
                }

                Section("關於 PandaTV") {
                    LabeledContent("版本", value: "1.7.1")
                    LabeledContent("離線影片佔用", value: downloadManager.formattedTotalStorage)
                    Text("PandaTV 為開源獨立客戶端（基於 LibreTV 生態），不儲存亦不提供任何影視資源，所有內容皆來自使用者自行設定之第三方公開接口。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("片源設定")
            .sheet(item: $activeSheet) { mode in
                SourceEditorSheet(mode: mode)
            }
            .sheet(isPresented: $showCloudAuthSheet) {
                CloudAccountSheet { msg in
                    showBanner(msg)
                }
            }
        }
    }

    private func sourceRow(_ source: VideoSource) -> some View {
        HStack(spacing: 10) {
            Button {
                sourceManager.toggleSource(source)
            } label: {
                Image(systemName: source.isEnabled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(source.isEnabled ? Color.accentColor : .secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .disabled(source.isAdult && sourceManager.filterAdultContent)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.subheadline.weight(.medium))
                    if !source.backupURLs.isEmpty {
                        Text("+\(source.backupURLs.count) 備用")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                    if source.isAdult {
                        Text("18+")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.red.opacity(0.15))
                            .foregroundStyle(.red)
                            .clipShape(Capsule())
                    }
                }
                Text(source.hostDisplay)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if sourceManager.testingSourceIDs.contains(source.id) {
                ProgressView()
                    .scaleEffect(0.75)
            } else if let ms = sourceManager.latencyMap[source.id] {
                if ms < 0 {
                    Text("逾時")
                        .font(.caption2.bold())
                        .foregroundStyle(.red)
                } else {
                    Text("\(ms) ms")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(ms < 800 ? .green : .orange)
                }
            }
        }
        .opacity((source.isAdult && sourceManager.filterAdultContent) ? 0.45 : 1)
    }

    private func showBanner(_ message: String) {
        statusBanner = message
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if statusBanner == message {
                statusBanner = nil
            }
        }
    }
}

private struct CloudAccountSheet: View {
    let onSuccess: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var cloudSync = CloudSyncManager.shared

    @State private var isRegisterMode = false
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("模式", selection: $isRegisterMode) {
                        Text("登入帳號").tag(false)
                        Text("註冊新帳號").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                Section("帳號資訊") {
                    TextField("Email 地址", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密碼（至少 6 碼）", text: $password)
                    if isRegisterMode {
                        SecureField("再次輸入密碼", text: $confirmPassword)
                    }
                }

                if let err = errorMessage {
                    Section {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView()
                            } else {
                                Text(isRegisterMode ? "註冊並同步資料" : "登入並同步資料")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isLoading || email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                } footer: {
                    Text("登入後將自動透過 Google Cloud Firestore 雙向同步您的觀看紀錄、每集播放秒數、追劇收藏與跳過片頭片尾設定。")
                }
            }
            .navigationTitle(isRegisterMode ? "註冊 PandaTV 帳號" : "登入 PandaTV 帳號")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func submit() {
        errorMessage = nil
        if isRegisterMode && password != confirmPassword {
            errorMessage = "兩次輸入的密碼不一致"
            return
        }
        isLoading = true
        Task {
            do {
                if isRegisterMode {
                    try await cloudSync.signUp(email: email, password: password)
                    onSuccess("註冊成功，已同步本機紀錄至雲端")
                } else {
                    try await cloudSync.signIn(email: email, password: password)
                    onSuccess("登入成功，已完成跨裝置同步")
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}
