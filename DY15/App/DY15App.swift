import SwiftUI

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
    @State private var feedToken = UUID()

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
            DYLoginView {
                showLogin = false
                feedToken = UUID()
            }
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

    /// 右上角常驻：点一下 = 重新取票并刷新信息流（Cookie 过期时用）；
    /// 长按 = 打开登录页。
    private var overlayButton: some View {
        Image(systemName: refreshing ? "arrow.triangle.2.circlepath" : "person.crop.circle")
            .font(.system(size: 20, weight: .semibold))
            .foregroundColor(.white.opacity(0.78))
            .padding(9)
            .background(Color.black.opacity(0.28))
            .clipShape(Circle())
            .rotationEffect(.degrees(refreshing ? 360 : 0))
            .animation(refreshing ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: refreshing)
            .padding(.top, 54)
            .padding(.trailing, 14)
            .contentShape(Circle())
            .onTapGesture { refresh() }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.55).onEnded { _ in showLogin = true }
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
                feedToken = UUID()
            }
        }
    }
}
