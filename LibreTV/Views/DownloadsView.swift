import SwiftUI

struct DownloadsView: View {
    @ObservedObject private var downloadManager = DownloadManager.shared
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            List {
                storageAndWiFiSection

                if let warning = downloadManager.wifiWarningMessage {
                    Section {
                        Label(warning, systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                if !downloadManager.activeDownloads.isEmpty {
                    Section("下載佇列 (\(downloadManager.activeDownloads.count))") {
                        ForEach(downloadManager.activeDownloads) { item in
                            activeDownloadRow(item)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                downloadManager.delete(downloadManager.activeDownloads[idx])
                            }
                        }
                    }
                }

                Section("已下載劇集資料夾（離線自動連播）") {
                    if downloadManager.completedFolders.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "folder.badge.arrow.down")
                                .font(.system(size: 36))
                                .foregroundStyle(.secondary)
                            Text("尚無已下載的影片")
                                .font(.subheadline.bold())
                            Text("在影片詳情頁或播放器點選下載按鈕，同部劇的各集會自動歸類成資料夾，無網路時也能連續播放一整季。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(downloadManager.completedFolders) { folder in
                            NavigationLink {
                                DownloadFolderDetailView(folderID: folder.id)
                            } label: {
                                folderRow(folder)
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                downloadManager.deleteFolder(downloadManager.completedFolders[idx])
                            }
                        }
                    }
                }
            }
            .navigationTitle("離線下載")
            .toolbar {
                if !downloadManager.completedDownloads.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空已下載", role: .destructive) {
                            showClearConfirm = true
                        }
                        .font(.subheadline)
                    }
                }
            }
            .confirmationDialog("確定要刪除所有已下載的離線影片嗎？", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("全部刪除並釋放空間", role: .destructive) {
                    downloadManager.deleteAllCompleted()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var storageAndWiFiSection: some View {
        Section {
            HStack {
                Label("本機已使用空間", systemImage: "internaldrive.fill")
                    .font(.subheadline)
                Spacer()
                Text(downloadManager.formattedTotalStorage)
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(Color.accentColor)
            }

            Toggle(isOn: $downloadManager.wifiOnlyDownloads) {
                HStack(spacing: 8) {
                    Label("僅限 Wi-Fi 下載", systemImage: downloadManager.isOnWiFi ? "wifi" : "antenna.radiowaves.left.and.right")
                        .font(.subheadline)
                    Text(downloadManager.isOnWiFi ? "Wi-Fi" : "行動網路")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((downloadManager.isOnWiFi ? Color.green : Color.orange).opacity(0.15))
                        .foregroundStyle(downloadManager.isOnWiFi ? .green : .orange)
                        .clipShape(Capsule())
                }
            }
        }
    }

    private func folderRow(_ folder: DownloadFolder) -> some View {
        HStack(spacing: 12) {
            Color(.secondarySystemBackground)
                .frame(width: 52, height: 74)
                .overlay {
                    if let urlStr = folder.posterURL, let url = URL(string: urlStr) {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Image(systemName: "folder.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(folder.videoTitle)
                    .font(.subheadline.bold())
                    .lineLimit(1)

                Text("已下載 \(folder.episodes.count) 集 · \(folder.sourceName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Label("離線可連播", systemImage: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                    if folder.totalSizeBytes > 0 {
                        Text(folder.formattedSize)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func activeDownloadRow(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayTitle)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text("\(item.sourceName) · \(item.state.displayLabel)")
                        .font(.caption)
                        .foregroundStyle(item.state == .failed ? .red : .secondary)
                }

                Spacer()

                HStack(spacing: 12) {
                    if item.state == .downloading {
                        Button {
                            downloadManager.pause(item)
                        } label: {
                            Image(systemName: "pause.circle.fill")
                                .font(.title3)
                        }
                        .buttonStyle(.plain)
                    } else if item.state == .paused {
                        Button {
                            downloadManager.resume(item)
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                        }
                        .buttonStyle(.plain)
                    } else if item.state == .failed {
                        Button {
                            downloadManager.retry(item)
                        } label: {
                            Image(systemName: "arrow.clockwise.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ProgressView(value: item.progress)
                .tint(item.state == .failed ? .red : .accentColor)

            HStack {
                Text("\(Int(item.progress * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if let err = item.errorMessage, !err.isEmpty {
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct DownloadFolderDetailView: View {
    let folderID: String
    @ObservedObject private var downloadManager = DownloadManager.shared
    @ObservedObject private var historyManager = HistoryManager.shared

    private var folder: DownloadFolder? {
        downloadManager.completedFolders.first { $0.id == folderID }
    }

    var body: some View {
        Group {
            if let folder = folder {
                let record = historyManager.showRecord(for: folder.videoTitle)
                let resumeListIdx: Int = {
                    if let rec = record,
                       let match = folder.episodes.firstIndex(where: { $0.episodeIndex == rec.lastEpisodeIndex }) {
                        return match
                    }
                    return 0
                }()

                List {
                    Section {
                        NavigationLink {
                            PlayerScreenView(offlineEpisodes: folder.episodes, startIndex: resumeListIdx)
                        } label: {
                            HStack {
                                Image(systemName: "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    if let rec = record {
                                        Text("繼續離線觀看 \(rec.lastEpisodeTitle) · \(rec.formattedLastTimecode)")
                                            .font(.subheadline.bold())
                                    } else {
                                        Text("離線連續播放全部 (\(folder.episodes.count) 集)")
                                            .font(.subheadline.bold())
                                    }
                                    Text("總計 \(folder.formattedSize)，播完自動連播下一集")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section("已下載集數") {
                        ForEach(Array(folder.episodes.enumerated()), id: \.element.id) { idx, ep in
                            let epProg = historyManager.episodeProgress(for: folder.videoTitle, episodeIndex: ep.episodeIndex)
                            let isLast = record?.lastEpisodeIndex == ep.episodeIndex

                            NavigationLink {
                                PlayerScreenView(offlineEpisodes: folder.episodes, startIndex: idx)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(ep.episodeTitle)
                                                .font(.subheadline.weight(isLast ? .bold : .medium))
                                                .foregroundStyle(isLast ? Color.accentColor : .primary)
                                            if isLast {
                                                Text("上次看到")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Color.accentColor.opacity(0.15))
                                                    .foregroundStyle(Color.accentColor)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        HStack(spacing: 8) {
                                            Label("已離線", systemImage: "checkmark.circle.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.green)
                                            if let prog = epProg, prog.positionSeconds > 5 {
                                                Text("進度 \(prog.formattedPosition)")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(Color.accentColor)
                                            }
                                            if !ep.formattedSize.isEmpty {
                                                Text(ep.formattedSize)
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }

                                    Spacer()

                                    if ep.mediaKind == .directFile, let localURL = ep.resolveLocalURL() {
                                        ShareLink(item: localURL) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.subheadline)
                                                .foregroundStyle(Color.accentColor)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                downloadManager.delete(folder.episodes[idx])
                            }
                        }
                    }
                }
                .navigationTitle(folder.videoTitle)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                Text("此資料夾已清空")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
