import SwiftUI

struct DownloadsView: View {
    @ObservedObject private var downloadManager = DownloadManager.shared
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            List {
                storageHeaderSection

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

                Section("已下載影片（離線隨時看）") {
                    if downloadManager.completedDownloads.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "arrow.down.doc")
                                .font(.system(size: 36))
                                .foregroundStyle(.secondary)
                            Text("尚無已下載的影片")
                                .font(.subheadline.bold())
                            Text("在影片詳情頁或播放器點選下載按鈕，即可將 HLS / MP4 影片快取至 iPhone 本機，無網路時也能流暢觀看。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(downloadManager.completedDownloads) { item in
                            completedDownloadRow(item)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                downloadManager.delete(downloadManager.completedDownloads[idx])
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

    private var storageHeaderSection: some View {
        Section {
            HStack {
                Label("本機已使用空間", systemImage: "internaldrive.fill")
                    .font(.subheadline)
                Spacer()
                Text(downloadManager.formattedTotalStorage)
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(Color.accentColor)
            }
        }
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

    private func completedDownloadRow(_ item: DownloadItem) -> some View {
        NavigationLink {
            PlayerScreenView(offlineDownload: item)
        } label: {
            HStack(spacing: 12) {
                if let urlStr = item.posterURL, let url = URL(string: urlStr) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color(.secondarySystemBackground)
                    }
                    .frame(width: 48, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    ZStack {
                        Color(.secondarySystemBackground)
                        Image(systemName: "play.rectangle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 48, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.videoTitle)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Text(item.episodeTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Label("離線可播", systemImage: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                        if !item.formattedSize.isEmpty {
                            Text(item.formattedSize)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if item.mediaKind == .directFile, let localURL = item.resolveLocalURL() {
                    ShareLink(item: localURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }
}
