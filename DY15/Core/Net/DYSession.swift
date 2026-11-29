import Foundation
import WebKit
import UIKit

/// 桌面 UA：抓 Cookie、发请求、算签名必须用同一个身份，否则会被判成"换了个客户端"。
enum DYIdentity {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    static let homeURL = URL(string: "https://www.douyin.com/")!

    /// SDK 认可的访客 ID，按优先级取第一个非空的。
    static let uifidNames = ["uifid", "uifid_temp", "uifidtemp", "UIFID", "UIFID_TEMP", "UIFIDTEMP"]

    static func uifid(in cookies: [String: String]) -> String? {
        for name in uifidNames {
            if let value = cookies[name], !value.isEmpty { return value }
        }
        return nil
    }
}

/// Cookie 池的持久化。抖音的 ttwid / UIFID_TEMP 一般能活几天到几周，
/// 失效后再让 WebView 重新 mint 一次即可，不必每次都开网页。
final class DYSessionStore {
    static let shared = DYSessionStore()
    private let key = "dy.cookies.v1"
    private let uaKey = "dy.ua.v1"

    private(set) var cookies: [String: String] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let dict = try? JSONDecoder().decode([String: String].self, from: data) {
            cookies = dict
        }
    }

    var hasSession: Bool {
        DYIdentity.uifid(in: cookies) != nil && cookies["ttwid"] != nil
    }

    /// 真登录（不是访客）：sessionid 只有走完登录流程才会下发。
    var hasLoginCookie: Bool {
        !(cookies["sessionid"] ?? cookies["sid_tt"] ?? "").isEmpty
    }

    func setLoggedInFlag(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: "dy.loggedIn")
    }

    var cookieHeader: String {
        cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    func update(_ new: [String: String]) {
        for (k, v) in new where !v.isEmpty { cookies[k] = v }
        if let data = try? JSONEncoder().encode(cookies) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func clear() {
        cookies = [:]
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// 用一次离屏 WKWebView 打开 douyin.com，让页面自己的 SDK 把 ttwid / UIFID_TEMP 种进 Cookie 池。
/// 这一步是整个 App 里唯一需要 WebView 的地方；签名与请求全部原生完成。
final class DYCookieMinter: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var finished = false

    func mint(timeout: TimeInterval = 25) async -> [String: String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                let config = WKWebViewConfiguration()
                config.websiteDataStore = .default()
                let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
                web.customUserAgent = DYIdentity.userAgent
                web.navigationDelegate = self
                self.webView = web
                web.load(URLRequest(url: DYIdentity.homeURL))
            }

            // 页面 JS 种 Cookie 是异步的，轮询到 uifid 出现或超时为止。
            let deadline = Date().addingTimeInterval(timeout)
            func poll() {
                WKWebsiteDataStore.default().httpCookieStore.getAllCookies { list in
                    var jar: [String: String] = [:]
                    for cookie in list where cookie.domain.contains("douyin.com") || cookie.domain.contains("bytedance.com") {
                        jar[cookie.name] = cookie.value
                    }
                    if DYIdentity.uifid(in: jar) != nil || Date() > deadline {
                        DYSessionStore.shared.update(jar)
                        self.webView?.stopLoading()
                        self.webView = nil
                        continuation.resume(returning: jar)
                        return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { poll() }
                }
            }
            poll()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 只用来触发一次页面加载，取 Cookie 的逻辑在轮询里，这里不做事。
    }
}
