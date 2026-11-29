import Foundation
import Combine

/// 推荐流的翻页状态机。
/// 抖音一次只给 1~3 条，所以「还剩不到 3 条就预拉下一页」比按页数判断更合适。
@MainActor
final class DYFeedStore: ObservableObject {
    @Published private(set) var items: [DYAweme] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorText: String?

    private var refreshIndex = 0
    private var isLoadingMore = false
    private let lookahead = 3

    func loadFirstIfNeeded() async {
        guard items.isEmpty, !isLoading else { return }
        isLoading = true
        errorText = nil
        do {
            refreshIndex += 1
            let page = try await DYClient.shared.feed(refreshIndex: refreshIndex)
            items = dedupe(page.awemeList)
            if items.isEmpty { errorText = "没有拿到内容，可能是 Cookie 失效" }
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    /// 滑到倒数第几条时触发。
    func loadMoreIfNeeded(current index: Int) async {
        guard index >= items.count - lookahead, !isLoadingMore, !isLoading else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            refreshIndex += 1
            let page = try await DYClient.shared.feed(refreshIndex: refreshIndex)
            let merged = dedupe(items + page.awemeList)
            if merged.count > items.count { items = merged }
        } catch {
            // 预拉失败不打扰用户，下次滑动会重试。
            errorText = nil
        }
    }

    func refresh() async {
        items = []
        refreshIndex = 0
        await loadFirstIfNeeded()
    }

    private func dedupe(_ list: [DYAweme]) -> [DYAweme] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.awemeId).inserted }
    }
}
