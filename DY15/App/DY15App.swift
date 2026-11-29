import SwiftUI
import WebKit

@main
struct DY15App: App {
    var body: some Scene {
        WindowGroup {
            DYRootView()
        }
    }
}

struct DYRootView: View {
    private enum Phase {
        case booting
        case ready
    }

    @State private var phase: Phase = .booting
    @State private var refreshing = false
    @State private var showLogin = false
    @State private var showMe = false
    @State private var showMenu = false
    @State private var feedToken = UUID()
    @State private var loggedIn = DYClient.shared.isLoggedIn

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            switch phase {
            case .booting:
                bootView
            case .ready:
                DYFeedView()
                    .id(feedToken)
                overlayButton
            }
        }
        .preferredColorScheme(.dark)
        .statusBar(hidden: phase == .ready)
        .task { await boot() }
        .sheet(isPresented: $showLogin) {
            DYWebScreen(title: "登录抖音",
                        url: DYWebKernel.loginPage,
                        mode: .desktop,
                        minWidth: 560,
                        watchLogin: true) {
                loggedIn = DYClient.shared.isLoggedIn
                feedToken = UUID()
            }
        }
        .sheet(isPresented: $showMe) {
            DYWebScreen(title: "我的主页", url: DYWebKernel.selfPage, mode: .desktop)
        }
        .confirmationDialog("账号", isPresented: $showMenu, titleVisibility: .hidden) {
            Button("我的主页") { showMe = true }
            Button("重新登录") { showLogin = true }
            Button("刷新推荐") { refresh() }
            Button("退出登录", role: .destructive) { logout() }
            Button("取消", role: .cancel) {}
        }
    }

    private var bootView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.white)
            Text("正在准备…")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.6))
        }
    }

    /// 右上角常驻：点一下 = 打开登录页（已登录时就是个人状态页，可以刷新）；
    /// 长按 = 直接重新取票并刷新信息流。
    private var overlayButton: some View {
        Image(systemName: refreshing ? "arrow.triangle.2.circlepath"
                                     : (loggedIn ? "person.crop.circle.fill" : "person.crop.circle"))
            .font(.system(size: 21, weight: .semibold))
            .foregroundColor(loggedIn ? .white : .white.opacity(0.72))
            .padding(9)
            .background(Color.black.opacity(0.3))
            .clipShape(Circle())
            .rotationEffect(.degrees(refreshing ? 360 : 0))
            .animation(refreshing ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: refreshing)
            .padding(.top, 54)
            .padding(.trailing, 14)
            .contentShape(Circle())
            .onTapGesture {
                if loggedIn { showMenu = true } else { showLogin = true }
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.55).onEnded { _ in refresh() }
            )
    }

    private func boot() async {
        if DYSessionStore.shared.hasSession {
            phase = .ready
            return
        }
        _ = await DYCookieMinter().mint(timeout: 12)
        phase = .ready
    }

    private func refresh() {
        guard !refreshing else { return }
        refreshing = true
        Task {
            _ = await DYCookieMinter().mint(timeout: 12)
            await MainActor.run {
                refreshing = false
                loggedIn = DYClient.shared.isLoggedIn
                feedToken = UUID()
            }
        }
    }

    /// 退出登录：把抖音域的 Cookie 全删掉，原生池一起清空。
    /// 之后仍能刷推荐流（访客态），只是点赞/评论要重新登录。
    private func logout() {
        let store = WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { list in
            for cookie in list where cookie.domain.contains("douyin") {
                store.httpCookieStore.delete(cookie)
            }
            DYSessionStore.shared.clear()
            DispatchQueue.main.async {
                loggedIn = false
                feedToken = UUID()
            }
        }
    }
}
