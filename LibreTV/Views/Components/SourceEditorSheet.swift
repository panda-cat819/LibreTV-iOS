import SwiftUI

enum SourceSheetMode: Identifiable {
    case addSingle
    case importSubscription
    case importJSON

    var id: Int {
        switch self {
        case .addSingle: return 0
        case .importSubscription: return 1
        case .importJSON: return 2
        }
    }
}

struct SourceEditorSheet: View {
    let mode: SourceSheetMode
    @ObservedObject private var sourceManager = SourceManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var urlText = ""
    @State private var detailURL = ""
    @State private var isAdult = false
    @State private var jsonText = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                switch mode {
                case .addSingle:
                    Section("Apple CMS 採集站設定") {
                        TextField("片源名稱（例如：範例影視）", text: $name)
                        TextField("API 網址（.../api.php/provide/vod）", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("詳情頁根網址（選填）", text: $detailURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Toggle("標記為成人內容 (18+)", isOn: $isAdult)
                    }

                case .importSubscription:
                    Section {
                        TextField("訂閱名稱（選填，自動讀取清單名稱）", text: $name)
                        TextField("https://example.com/sources.json", text: $urlText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("遠端訂閱連結")
                    } footer: {
                        Text("完全相容 LibreTV-SourceList JSON、TVBox 單倉配置與介面目錄 JSON。")
                    }

                case .importJSON:
                    Section {
                        TextEditor(text: $jsonText)
                            .font(.system(.caption, design: .monospaced))
                            .frame(minHeight: 200)
                        Button {
                            if let clip = UIPasteboard.general.string {
                                jsonText = clip
                            }
                        } label: {
                            Label("從剪貼簿貼上", systemImage: "doc.on.clipboard")
                        }
                    } header: {
                        Text("貼上 LibreTV 或 TVBox JSON 內容")
                    } footer: {
                        Text("支援 LibreTV-SourceList v2、裸陣列與 TVBox JSON（自動容錯註解與尾隨逗號）。")
                    }
                }

                if let error = errorMessage {
                    Section {
                        Text(error)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                if let success = successMessage {
                    Section {
                        Text(success)
                            .foregroundStyle(.green)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isLoading {
                        ProgressView()
                    } else {
                        Button("確定") { submit() }
                            .disabled(!canSubmit)
                    }
                }
            }
        }
    }

    private var sheetTitle: String {
        switch mode {
        case .addSingle: return "新增點播源"
        case .importSubscription: return "新增遠端訂閱"
        case .importJSON: return "匯入 JSON 片源"
        }
    }

    private var canSubmit: Bool {
        switch mode {
        case .addSingle:
            return !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .importSubscription:
            return !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .importJSON:
            return !jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func submit() {
        errorMessage = nil
        successMessage = nil

        switch mode {
        case .addSingle:
            let normalized = VideoSource.normalizeURL(urlText)
            guard let url = URL(string: normalized),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                errorMessage = "請輸入有效的 http:// 或 https:// API 網址"
                return
            }
            let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = displayName.isEmpty ? (url.host ?? "自訂片源") : displayName
            let trimmedDetail = detailURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = VideoSource(
                name: finalName,
                apiURL: normalized,
                detailURL: trimmedDetail.isEmpty ? nil : trimmedDetail,
                isAdult: isAdult,
                isEnabled: !isAdult
            )
            sourceManager.addSource(source)
            dismiss()

        case .importSubscription:
            isLoading = true
            Task {
                do {
                    let result = try await sourceManager.addSubscription(
                        urlString: urlText,
                        customName: name.isEmpty ? nil : name
                    )
                    successMessage = "已匯入 \(result.sources.count) 個點播源（\(result.formatLabel)）"
                    isLoading = false
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    dismiss()
                } catch {
                    errorMessage = error.localizedDescription
                    isLoading = false
                }
            }

        case .importJSON:
            do {
                let result = try sourceManager.importJSONText(jsonText)
                successMessage = "成功匯入 \(result.sources.count) 個點播源（\(result.formatLabel)）"
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
