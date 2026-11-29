// 照 DouDuo 的框架：把抖音网页版当「后端内核」。
// 原生只负责两件事：播视频（AVPlayer，性能好、能控速率和清晰度），以及把网页登录态捞回 Cookie 池。
// 登录 / 个人主页 / 私信 / 点赞这些写操作，网页自己有安全 SDK，比我们硬算 a_bogus 靠谱得多。
//
// 与 DouDuo 的差异（都是 iOS 15 兼容处理，逻辑不变）：
// - 不注入「触摸→方向键」：我们不拿网页当播放器，只当后台。
// - WebView 全局单例，登录后去个人主页不用重新加载，登录态天然延续。
import Foundation
import WebKit
import UIKit

/// 页面形态：登录走桌面版（抖音退出手机版会往 App 里导），个人主页也走桌面版。
enum DYWebMode {
    case desktop
    case mobile

    var userAgent: String {
        switch self {
        case .desktop: return DYIdentity.userAgent
        case .mobile:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 15_3 like Mac OS X) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.3 Mobile/15E148 Safari/604.1"
        }
    }
}

final class DYWebKernel: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = DYWebKernel()

    static let home = URL(string: "https://www.douyin.com/?recommend=1")!
    /// 独立登录组件页：只有登录框，没有信息流。必须用这个，用首页会看到整个桌面版布局。
    /// service 参数是 DouDuo 同款：告诉登录组件登录成功后回跳到 douyin.com，缺了它会走另一套校验。
    static let loginPage = URL(string: "https://www.douyin.com/login_page?service=https%3A%2F%2Fwww.douyin.com")!
    static let selfPage = URL(string: "https://www.douyin.com/user/self")!

    /// 当前页面缩放档（DouDuo 同款：桌面版布局按屏宽等比塞满）
    private(set) var zoom: CGFloat = 1.0
    /// 布局最小宽度。登录页用窄一点（登录框不被压成一条），个人主页用桌面版原宽。
    private(set) var minWidth: CGFloat = 760
    private(set) var currentMode: DYWebMode = .desktop

    private(set) lazy var webView: WKWebView = makeWebView()

    /// 登录态变化回调：网页里不管是扫码、验证码还是退出，都会立刻反映到 Cookie 池。
    var onSessionChange: ((Bool) -> Void)?

    private var watchTimer: Timer?
    private var lastLoggedIn = false

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addUserScript(
            WKUserScript(source: Self.bootstrapJS, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
        )

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        web.customUserAgent = DYIdentity.userAgent
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.maximumZoomScale = 3.0
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        return web
    }

    // MARK: - 导航

    func open(_ url: URL, mode: DYWebMode, minWidth: CGFloat = 760) {
        currentMode = mode
        self.minWidth = minWidth
        webView.customUserAgent = mode.userAgent
        if webView.url?.absoluteString == url.absoluteString {
            applyViewport()
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    func reload() {
        webView.reload()
    }

    func setZoom(_ value: CGFloat) {
        zoom = value
        pushViewport()
    }

    private func applyViewport() {
        pushViewport()
    }

    private func pushViewport() {
        let js = "window.__dy15Zoom = \(zoom); window.__dy15Min = \(minWidth); window.__dy15Fix && window.__dy15Fix(\(zoom), \(minWidth))"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - Cookie 回灌

    /// 把网页里的 Cookie 全量同步进原生 Cookie 池。登录、退出都靠它。
    @discardableResult
    func syncCookies() async -> [String: String] {
        await withCheckedContinuation { continuation in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { list in
                var jar: [String: String] = [:]
                for cookie in list {
                    let domain = cookie.domain
                    guard domain.contains("douyin.com") || domain.contains("bytedance.com") else { continue }
                    if !cookie.value.isEmpty { jar[cookie.name] = cookie.value }
                }
                if !jar.isEmpty { DYSessionStore.shared.update(jar) }
                let loggedIn = !(jar["sessionid"] ?? jar["sid_tt"] ?? "").isEmpty
                DYSessionStore.shared.setLoggedInFlag(loggedIn)
                continuation.resume(returning: jar)
            }
        }
    }

    /// 盯着登录态：网页里登录成功（出现 sessionid）就回调一次。
    func startWatchingSession() {
        stopWatchingSession()
        lastLoggedIn = DYSessionStore.shared.hasLoginCookie
        watchTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                await self.syncCookies()
                let now = DYSessionStore.shared.hasLoginCookie
                if now != self.lastLoggedIn {
                    self.lastLoggedIn = now
                    self.onSessionChange?(now)
                }
            }
        }
    }

    func stopWatchingSession() {
        watchTimer?.invalidate()
        watchTimer = nil
    }

    // MARK: - WKNavigationDelegate

    private static func isDouyinHost(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return ["douyin.com", "douyinpic.com", "douyinvod.com", "iesdouyin.com", "amemv.com",
                "snssdk.com", "bytedance.com", "zijieapi.com"]
            .contains { h == $0 || h.hasSuffix("." + $0) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.cancel); return
        }
        // snssdk1128:// / itms-apps:// / aweme:// 一律拦掉：不唤起抖音 App，也不去 App Store
        guard ["http", "https", "about", "blob", "data"].contains(scheme) else {
            decisionHandler(.cancel); return
        }
        // 抖音域名：允许，但不尝试 Universal Link（否则一点就跳出 App）
        if Self.isDouyinHost(url.host),
           let noAppLink = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) {
            decisionHandler(noAppLink); return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        applyViewport()
    }

    // MARK: - WKUIDelegate

    /// 网页里的 target=_blank 也留在同一个 WebView 里开
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    // MARK: - 注入脚本

    /// 桌面版抖音自带 initial-scale=0.5，手机上字小一半。这里按屏宽重写 viewport：
    /// 布局宽 L = max(屏宽 / 缩放档, 760)，scale = 屏宽 / L。
    private static let bootstrapJS = #"""
    (() => {
      if (window.__dy15Boot) return; window.__dy15Boot = true;
      // 手机 UA 下抖音给的是移动版布局，自带 viewport，再去改会整体错位
      const mobile = /iPhone|iPod|Android/.test(navigator.userAgent) && !/Macintosh/.test(navigator.userAgent);
      window.__dy15Fix = (zoom, minW) => {
        if (mobile) return;
        if (!document.head) return;
        const vw = window.innerWidth || 390;
        const uz = zoom || 1;
        const floor = minW || 760;
        const L = Math.round(Math.max(vw / uz, floor));
        const sc = (vw / L).toFixed(4);
        const want = `width=${L},initial-scale=${sc},minimum-scale=${sc},maximum-scale=3,user-scalable=yes,viewport-fit=cover`;
        let m = document.querySelector('meta[name=viewport]');
        if (!m) { m = document.createElement('meta'); m.name = 'viewport'; document.head.appendChild(m); }
        if (m.getAttribute('content') !== want) {
          m.setAttribute('content', want);
          clearTimeout(window.__dy15Rz);
          window.__dy15Rz = setTimeout(() => window.dispatchEvent(new Event('resize')), 60);
        }
      };
      window.__dy15Fix(1, 760);
      new MutationObserver(() => window.__dy15Fix(window.__dy15Zoom || 1, window.__dy15Min || 760))
        .observe(document.documentElement, { childList: true, subtree: true });
      // 视频一律内联播，不弹系统全屏播放器
      document.addEventListener('play', e => {
        const v = e.target;
        if (v && v.tagName === 'VIDEO') { try { v.setAttribute('playsinline', ''); v.setAttribute('webkit-playsinline', ''); } catch (_) {} }
      }, true);
      // 风控拦截页「使用原设备扫码」：自动点掉左上角「返回」，退回手机号验证码登录。
      // 真必须扫码的账号点几次还是会弹回来，所以最多试 3 次就停手，不跟它死磕。
      window.__dy15Esc = 0;
      setInterval(() => {
        if (window.__dy15Esc >= 3 || !document.body) return;
        const text = document.body.innerText || '';
        if (!text.includes('使用原设备扫码')) return;
        const hit = [...document.querySelectorAll('div,span,a,button')].find(e => {
          const s = (e.innerText || '').trim();
          return s === '返回' && e.childElementCount <= 1;
        });
        if (!hit) return;
        window.__dy15Esc++;
        try { (hit.closest('button') || hit.parentElement || hit).click(); } catch (_) {}
        try { hit.click(); } catch (_) {}
      }, 1200);
    })();
    """#
}
