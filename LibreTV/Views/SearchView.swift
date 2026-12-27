import SwiftUI

struct SearchView: View {
    @ObservedObject private var sourceManager = SourceManager.shared

    @State private var query = ""
    @State private var rawResults: [VideoItem] = []
    @State private var results: [AggregatedVideo] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var completedSourceCount = 0
    @State private var totalSourceCount = 0
    @State private var searchTask: Task<Void, Never>?
    @State private var recentQueries: [String] = []

    private let recentKey = "libretv_recent_searches_v1"

    var body: some View {
        NavigationStack {
            Group {
                if sourceManager.activeSources.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass.circle")
                            .font(.system(size: 44))
                            .foregroundStyle(.secondary)
                        Text("請先在「片源設定」新增至少一個點播源")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if !hasSearched {
                    recentSearchesView
                } else if isSearching && results.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在並行搜尋 \(totalSourceCount) 個片源（已完成 \(completedSourceCount)/\(totalSourceCount)）…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("有結果會立即顯示，無需等待逾時片源")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding()
                } else if !isSearching && results.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("找不到與「\(query)」相符的影片")
                            .font(.headline)
                        Text("若在內地直連網路，建議至「片源設定」點「一鍵測活」並停用逾時源，或設定反代中轉網址。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                if isSearching {
                                    ProgressView()
                                        .scaleEffect(0.75)
                                    Text("搜尋中 \(completedSourceCount)/\(totalSourceCount) · 已找到 \(results.count) 部")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("找到 \(results.count) 部相關作品（已自動聚合同名片源）")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 16)

                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3),
                                spacing: 18
                            ) {
                                ForEach(results) { aggregated in
                                    NavigationLink {
                                        VideoDetailView(
                                            video: aggregated.primary,
                                            variants: aggregated.variants
                                        )
                                    } label: {
                                        VideoCardView(
                                            video: aggregated.primary,
                                            sourceCountBadge: aggregated.sourceCount
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .padding(.vertical)
                    }
                }
            }
            .navigationTitle("聚合搜尋")
            .searchable(text: $query, prompt: "輸入電影、影集或動漫名稱")
            .onSubmit(of: .search) {
                performSearch()
            }
            .onChange(of: query) { newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    searchTask?.cancel()
                    hasSearched = false
                    isSearching = false
                    rawResults = []
                    results = []
                }
            }
            .onAppear {
                recentQueries = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
            }
            .onDisappear {
                searchTask?.cancel()
            }
        }
    }

    private var recentSearchesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !recentQueries.isEmpty {
                    HStack {
                        Text("搜尋紀錄")
                            .font(.headline)
                        Spacer()
                        Button("清除") {
                            recentQueries = []
                            UserDefaults.standard.removeObject(forKey: recentKey)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(recentQueries, id: \.self) { term in
                            Button {
                                query = term
                                performSearch()
                            } label: {
                                Text(term)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles.tv")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("已啟用 \(sourceManager.activeSources.count) 個點播片源")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("輸入片名即可並行搜尋並即時回傳結果")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                }
            }
            .padding()
        }
    }

    private func performSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        searchTask?.cancel()

        recentQueries.removeAll { $0 == trimmed }
        recentQueries.insert(trimmed, at: 0)
        if recentQueries.count > 12 {
            recentQueries = Array(recentQueries.prefix(12))
        }
        UserDefaults.standard.set(recentQueries, forKey: recentKey)

        let active = sourceManager.activeSources
        rawResults = []
        results = []
        completedSourceCount = 0
        totalSourceCount = active.count
        isSearching = true
        hasSearched = true

        searchTask = Task {
            let stream = AppleCMSClient.shared.searchStream(sources: active, query: trimmed)
            for await (_, batch) in stream {
                if Task.isCancelled { break }
                completedSourceCount += 1
                if !batch.isEmpty {
                    rawResults.append(contentsOf: batch)
                    results = AppleCMSClient.aggregateSearchResults(rawResults, query: trimmed)
                }
            }
            if !Task.isCancelled {
                isSearching = false
            }
        }
    }
}
