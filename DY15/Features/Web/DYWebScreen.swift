import SwiftUI
import WebKit

/// 共享 WKWebView 的 SwiftUI 宿主。WKWebView 只能有一个父视图，
/// 切页面时把旧宿主摘掉再挂新的，登录态和数据都在同一个实例里，不会重来。
struct DYWebContainer: UIViewRepresentable {
    let web: WKWebView

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .black
        attach(to: host)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if web.superview !== uiView { attach(to: uiView) }
    }

    private func attach(to host: UIView) {
        web.removeFromSuperview()
        web.frame = host.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(web)
    }
}

/// 全屏网页：登录、个人主页、私信都走它。
/// 进来自动开始盯登录态，网页里登录成功立刻把 Cookie 灌回原生并关闭。
struct DYWebScreen: View {
    let title: String
    let url: URL
    var mode: DYWebMode = .desktop
    /// 布局最小宽度：登录页窄一点，登录框才不会被压成一条缝
    var minWidth: CGFloat = 760
    /// 登录页为 true：一登进去就自动关，并把登录态交回给上层
    var watchLogin: Bool = false
    var onLogin: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1.0
    @State private var loggedIn = DYSessionStore.shared.hasLoginCookie
    @State private var hint: String?

    private var kernel: DYWebKernel { DYWebKernel.shared }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            DYWebContainer(web: kernel.webView)
                .ignoresSafeArea(edges: .bottom)

            topBar

            if let hint {
                VStack {
                    Text(hint)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.72))
                        .clipShape(Capsule())
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(.opacity)
            }
        }
        .onAppear {
            kernel.open(url, mode: mode, minWidth: minWidth)
            kernel.onSessionChange = { now in
                loggedIn = now
                guard watchLogin else { return }
                if now {
                    showHint("登录成功")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        onLogin?()
                        dismiss()
                    }
                }
            }
            if watchLogin { kernel.startWatchingSession() }
        }
        .onDisappear {
            kernel.stopWatchingSession()
            kernel.onSessionChange = nil
            Task { await kernel.syncCookies() }   // 离开时再兜一次，防漏
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.black.opacity(0.55)))
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)

            if loggedIn && watchLogin {
                Text("已登录")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Color.green.opacity(0.65)))
            }

            Spacer()

            if mode == .desktop {
                Menu {
                    ForEach([CGFloat(0.8), 1.0, 1.25, 1.5], id: \.self) { value in
                        Button("\(Int(value * 100))%") {
                            zoom = value
                            kernel.setZoom(value)
                        }
                    }
                    Button("刷新") { kernel.reload() }
                    if kernel.webView.canGoBack {
                        Button("网页后退") { kernel.webView.goBack() }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
            } else {
                Button {
                    kernel.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .background(
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 96)
                .ignoresSafeArea()
                .allowsHitTesting(false),
            alignment: .top
        )
    }

    private func showHint(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { hint = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(.easeIn(duration: 0.2)) { hint = nil }
        }
    }
}
