import SwiftUI
import Combine

@MainActor
final class DYCommentStore: ObservableObject {
    @Published private(set) var items: [DYComment] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var errorText: String?
    @Published private(set) var total = 0

    private var cursor = 0
    private var hasMore = true
    private var awemeID = ""
    private var started = false

    func loadIfNeeded(awemeID: String) async {
        guard !started else { return }
        started = true
        self.awemeID = awemeID
        await loadPage(reset: true)
    }

    func loadMoreIfNeeded(current item: DYComment) async {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        guard index >= items.count - 3, hasMore, !isLoadingMore, !isLoading else { return }
        isLoadingMore = true
        await loadPage(reset: false)
        isLoadingMore = false
    }

    func retry() async {
        await loadPage(reset: true)
    }

    private func loadPage(reset: Bool) async {
        isLoading = reset
        if reset {
            errorText = nil
            cursor = 0
            hasMore = true
        }
        defer { isLoading = false }

        do {
            let page = try await DYClient.shared.comments(awemeID: awemeID, cursor: cursor, count: 20)
            if reset {
                items = page.comments
            } else {
                let existing = Set(items.map { $0.id })
                items += page.comments.filter { !existing.contains($0.id) }
            }
            cursor = page.cursor
            hasMore = page.hasMore
            total = page.total
            if items.isEmpty {
                errorText = "还没有评论"
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// 半屏评论面板。iOS 15 没有 `presentationDetents`，所以自己画一个能从底部拖走的卡片。
struct DYCommentsView: View {
    let awemeID: String
    var onClose: () -> Void

    @StateObject private var store = DYCommentStore()
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { onClose() }

                VStack(spacing: 0) {
                    grabber
                    header
                    Divider().background(Color.white.opacity(0.08))
                    content
                }
                .frame(height: min(geo.size.height * 0.66, 620))
                .background(Color(red: 0.09, green: 0.09, blue: 0.10))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .offset(y: max(0, dragOffset))
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            dragOffset = max(0, value.translation.height)
                        }
                        .onEnded { value in
                            if value.translation.height > 110 {
                                onClose()
                            } else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    dragOffset = 0
                                }
                            }
                        }
                )
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .task { await store.loadIfNeeded(awemeID: awemeID) }
    }

    private var grabber: some View {
        Capsule()
            .fill(Color.white.opacity(0.22))
            .frame(width: 38, height: 4)
            .padding(.top, 8)
            .padding(.bottom, 6)
    }

    private var header: some View {
        HStack {
            Text(store.total > 0 ? "\(format(store.total)) 条评论" : "评论")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
                    .padding(7)
                    .background(Color.white.opacity(0.1))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.items.isEmpty {
            VStack {
                Spacer()
                ProgressView().progressViewStyle(.circular).tint(.white)
                Spacer()
            }
        } else if let error = store.errorText, store.items.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Text(error)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
                Button("重试") { Task { await store.retry() } }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Capsule())
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(store.items) { comment in
                        row(comment)
                            .onAppear {
                                Task { await store.loadMoreIfNeeded(current: comment) }
                            }
                    }
                    if store.isLoadingMore {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .padding(.vertical, 14)
                    }
                }
                .padding(.bottom, 30)
            }
        }
    }

    private func row(_ comment: DYComment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            avatar(comment)
            VStack(alignment: .leading, spacing: 4) {
                Text(comment.user?.nickname ?? "抖音用户")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.55))
                Text(comment.text)
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.95))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(comment.relativeTime)
                    if let ip = comment.ipLabel, !ip.isEmpty {
                        Text(ip)
                    }
                    if comment.replyTotal > 0 {
                        Text("\(comment.replyTotal) 条回复")
                    }
                }
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.4))
            }
            Spacer(minLength: 6)
            VStack(spacing: 2) {
                Image(systemName: "heart")
                    .font(.system(size: 13))
                Text(comment.diggCount > 0 ? format(comment.diggCount) : "")
                    .font(.system(size: 10))
            }
            .foregroundColor(.white.opacity(0.35))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func avatar(_ comment: DYComment) -> some View {
        Group {
            if let raw = comment.user?.avatar, let url = URL(string: raw) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.1)
                    }
                }
            } else {
                Color.white.opacity(0.1)
            }
        }
        .frame(width: 32, height: 32)
        .clipShape(Circle())
    }

    private func format(_ value: Int) -> String {
        if value >= 10_000 { return String(format: "%.1fw", Double(value) / 10_000) }
        return String(value)
    }
}
