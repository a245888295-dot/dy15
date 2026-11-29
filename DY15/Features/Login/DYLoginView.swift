import SwiftUI
import WebKit

struct DYWebView: UIViewRepresentable {
    let url: URL
    var userAgent: String? = DYIdentity.userAgent

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = userAgent
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}

/// 登录页：直接把网页登录流程借过来（扫码 / 验证码都走官方页面），
/// 登录成功后只做一件事——把 Cookie 池捞出来存好，之后全部原生请求。
struct DYLoginView: View {
    var onDone: () -> Void

    @State private var harvesting = false

    var body: some View {
        ZStack(alignment: .top) {
            DYWebView(url: DYIdentity.homeURL)
                .ignoresSafeArea()

            HStack {
                Text("登录后点右侧完成")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.85))
                Spacer()
                Button(action: harvest) {
                    Text(harvesting ? "读取中…" : "完成")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.red)
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
                .disabled(harvesting)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
        }
        .preferredColorScheme(.dark)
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
