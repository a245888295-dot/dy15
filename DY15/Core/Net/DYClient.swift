import Foundation

enum DYError: LocalizedError {
    case noSession
    case blocked(status: Int, body: String)
    case empty
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .noSession:
            return "没有有效 Cookie，需要先登录"
        case let .blocked(status, body):
            return "被风控拦截（HTTP \(status)）\(body.prefix(80))"
        case .empty:
            return "服务端返回空数据，通常是 Cookie 过期"
        case let .decode(msg):
            return "解析失败：\(msg)"
        }
    }
}

final class DYClient {
    static let shared = DYClient()

    /// 固定参数：与网页端一致。改动这里等于换一个客户端身份，签名也要跟着重算。
    private static let baseParams: [(String, String)] = [
        ("device_platform", "webapp"),
        ("aid", "6383"),
        ("channel", "channel_pc_web"),
        ("pc_client_type", "1"),
        ("pc_libra_divert", "Mac"),
        ("support_h265", "1"),
        ("support_dash", "1"),
        ("cpu_core_num", "8"),
        ("version_code", "170400"),
        ("version_name", "17.4.0"),
        ("cookie_enabled", "true"),
        ("screen_width", "1440"),
        ("screen_height", "900"),
        ("browser_language", "zh-CN"),
        ("browser_platform", "MacIntel"),
        ("browser_name", "Chrome"),
        ("browser_version", "131.0.0.0"),
        ("browser_online", "true"),
        ("engine_name", "Blink"),
        ("engine_version", "131.0.0.0"),
        ("os_name", "Mac OS"),
        ("os_version", "10.15.7"),
        ("device_memory", "8"),
        ("platform", "PC"),
        ("downlink", "10"),
        ("effective_type", "4g"),
        ("round_trip_time", "50")
    ]

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = ["Accept-Language": "zh-CN,zh;q=0.9"]
        return URLSession(configuration: config)
    }()

    // MARK: - 业务接口

    /// 推荐流。`refreshIndex` 每次下拉自增，服务端据此换一批。
    func feed(refreshIndex: Int, count: Int = 10) async throws -> DYFeedPage {
        var params = Self.baseParams
        params.append(contentsOf: [
            ("count", String(count)),
            ("refresh_index", String(refreshIndex))
        ])
        return try await get(path: "/aweme/v1/web/tab/feed/", params: params)
    }

    // MARK: - 传输

    private func get<T: Decodable>(path: String, params: [(String, String)]) async throws -> T {
        let jar = DYSessionStore.shared
        guard let uifid = DYIdentity.uifid(in: jar.cookies) else { throw DYError.noSession }

        let signed = DYWebSign.sign(pairs: params, uifid: uifid)
        guard let url = URL(string: "https://www.douyin.com" + path + "?" + signed.query) else {
            throw DYError.decode("URL 拼接失败")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(DYIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.douyin.com/", forHTTPHeaderField: "Referer")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(jar.cookieHeader, forHTTPHeaderField: "Cookie")
        for (key, value) in signed.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard status == 200 else {
            throw DYError.blocked(status: status, body: String(data: data, encoding: .utf8) ?? "")
        }
        guard !data.isEmpty else { throw DYError.empty }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw DYError.decode(String(describing: error))
        }
    }
}
