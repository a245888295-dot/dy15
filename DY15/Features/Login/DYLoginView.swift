import SwiftUI
import WebKit

struct DYWebView: UIViewRepresentable {
    let url: URL
    var userAgent: String? = DYIdentity.userAgent

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = userAgent
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    /// 抖音网页是桌面版布局（最小宽度约 1200px），在手机上直接打开会只看到左上角一小块。
    /// 这里手动塞一个 viewport，把整页缩放到屏宽，用户还能双指放大看细节。
    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let screenWidth = UIScreen.main.bounds.width
            let contentWidth = max(1200, Int(screenWidth * 3))
            let scale = String(format: "%.3f", screenWidth / CGFloat(contentWidth))
            let js = """
            (function(){
              var m = document.querySelector('meta[name=viewport]');
              if (!m) { m = document.createElement('meta'); m.name = 'viewport'; document.head.appendChild(m); }
              m.setAttribute('content',
                'width=\(contentWidth), initial-scale=\(scale), minimum-scale=\(scale), maximum-scale=3.0, user-scalable=yes');
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}

/// 登录页：把官方网页登录流程借过来（扫码 / 验证码都走官方页面），
/// 完成后只做一件事——把 Cookie 池捞出来存好，之后全部原生请求。
///
/// 注意：刷推荐流**不需要登录**，这里只是可选入口。所以左上角始终有"跳过"。
struct DYLoginView: View {
    var onDone: () -> Void

    @State private var harvesting = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            DYWebView(url: DYIdentity.homeURL)
                .ignoresSafeArea(edges: .bottom)

            topBar
        }
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button(action: harvest) {
                    Text("跳过")
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.8))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.15))
                        .clipShape(Capsule())
                }
                .disabled(harvesting)

                Spacer(minLength: 0)

                Text("登录后可点赞、评论")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))

                Spacer(minLength: 0)

                Button(action: harvest) {
                    Text(harvesting ? "读取中…" : "完成")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Color.red)
                        .clipShape(Capsule())
                }
                .disabled(harvesting)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial.opacity(0.95))

            Spacer()
        }
        .ignoresSafeArea(edges: .top)
    }

    private func harvest() {
        harvesting = true
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            var jar: [String: String] = [:]
            for cookie in cookies where cookie.domain.contains("douyin.com") || cookie.domain.contains("bytedance.com") {
                jar[cookie.name] = cookie.value
            }
            DispatchQueue.main.async {
                DYSessionStore.shared.update(jar)
                harvesting = false
                onDone()
            }
        }
    }
}
