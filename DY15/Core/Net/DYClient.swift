import Foundation

enum DYError: LocalizedError {
    case noSession
    case needLogin
    case blocked(status: Int, body: String)
    case empty
    case decode(String)
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .noSession:
            return "没有有效 Cookie，需要重新取票"
        case .needLogin:
            return "这个操作需要登录"
        case let .blocked(status, body):
            return "被风控拦截（HTTP \(status)）\(body.prefix(80))"
        case .empty:
            return "服务端返回空数据，通常是 Cookie 过期"
        case let .decode(msg):
            return "解析失败：\(msg)"
        case let .rejected(msg):
            return msg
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

    /// 登录态：抖音网页登录后会种 sessionid / sid_tt。没有这几个就只能读、不能写。
    var isLoggedIn: Bool {
        let jar = DYSessionStore.shared.cookies
        return !(jar["sessionid"] ?? jar["sid_tt"] ?? "").isEmpty
    }

    // MARK: - 推荐流

    /// `refreshIndex` 每次下拉自增，服务端据此换一批。
    func feed(refreshIndex: Int, count: Int = 10) async throws -> DYFeedPage {
        var params = Self.baseParams
        params.append(contentsOf: [
            ("count", String(count)),
            ("refresh_index", String(refreshIndex))
        ])
        return try await send(path: "/aweme/v1/web/tab/feed/", params: params, paramsInQuery: true)
    }

    // MARK: - 评论

    /// 一级评论。实测：这个接口**只认 a_bogus**，只带网页 secsdk 签名会返回 200 + 0 字节。
    func comments(awemeID: String, cursor: Int = 0, count: Int = 20) async throws -> DYCommentPage {
        var params = Self.baseParams
        params.append(contentsOf: [
            ("aweme_id", awemeID),
            ("cursor", String(cursor)),
            ("count", String(count)),
            ("item_type", "0"),
            ("whale_cut_token", ""),
            ("cut_version", "1"),
            ("rcFT", "")
        ])
        return try await send(path: "/aweme/v1/web/comment/list/", params: params,
                              paramsInQuery: true, referer: "https://www.douyin.com/video/\(awemeID)")
    }

    /// 楼中楼。v2 优先，失败回落 v1。
    func replies(awemeID: String, commentID: String, cursor: Int = 0, count: Int = 10,
                 replyID: String = "0") async throws -> DYCommentPage {
        var params = Self.baseParams
        params.append(contentsOf: [
            ("item_id", awemeID),
            ("comment_id", commentID),
            ("cut_version", "1"),
            ("cursor", String(cursor)),
            ("count", String(count)),
            ("item_type", "0")
        ])
        if replyID != "0" { params.append(("reply_id", replyID)) }
        let referer = "https://www.douyin.com/video/\(awemeID)"
        do {
            return try await send(path: "/aweme/v2/web/comment/list/reply/", params: params,
                                  paramsInQuery: true, referer: referer)
        } catch {
            return try await send(path: "/aweme/v1/web/comment/list/reply/", params: params,
                                  paramsInQuery: true, referer: referer)
        }
    }

    // MARK: - 写操作（需要登录）

    /// 点赞 / 取消点赞。
    ///
    /// 这是写接口：除了 a_bogus 还要求登录态，网页登录的会话经常被回 `status_code=8`
    /// （用户未登录），所以失败要给出人能看懂的提示，而不是静默。
    @discardableResult
    func digg(awemeID: String, like: Bool) async throws -> Bool {
        guard isLoggedIn else { throw DYError.needLogin }
        let params: [(String, String)] = [
            ("aweme_id", awemeID),
            ("type", like ? "1" : "0"),
            ("aid", "6383")
        ]
        let payload = try await sendRaw(path: "/aweme/v1/web/commit/item/digg/", params: params,
                                        paramsInQuery: false, referer: "https://www.douyin.com/video/\(awemeID)")
        guard let object = try? JSONSerialization.jsonObject(with: payload),
              let dict = object as? [String: Any] else {
            throw DYError.decode("点赞返回非 JSON")
        }
        let code = (dict["status_code"] as? Int) ?? -1
        if code == 0 { return true }
        if code == 8 { throw DYError.rejected("点赞需要登录态，请在右上角登录后重试") }
        throw DYError.rejected("点赞失败（\(code)）")
    }

    // MARK: - 传输

    private func send<T: Decodable>(path: String,
                                    params: [(String, String)],
                                    paramsInQuery: Bool,
                                    referer: String = "https://www.douyin.com/") async throws -> T {
        let data = try await sendRaw(path: path, params: params, paramsInQuery: paramsInQuery, referer: referer)

        guard !data.isEmpty else { throw DYError.empty }

        // 抖音在业务拒绝时也返回 200，真正的结果在 status_code 里。
        if let object = try? JSONSerialization.jsonObject(with: data),
           let dict = object as? [String: Any],
           let code = dict["status_code"] as? Int, code != 0 {
            if code == 8 { throw DYError.needLogin }
            throw DYError.rejected("接口返回 status_code=\(code)")
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw DYError.decode(String(describing: error))
        }
    }

    private func sendRaw(path: String,
                         params: [(String, String)],
                         paramsInQuery: Bool,
                         referer: String) async throws -> Data {
        let jar = DYSessionStore.shared
        guard let uifid = DYIdentity.uifid(in: jar.cookies) else { throw DYError.noSession }

        var request: URLRequest
        if paramsInQuery {
            let signed = Self.signQuery(pairs: params, uifid: uifid)
            guard let url = URL(string: "https://www.douyin.com" + path + "?" + signed.query) else {
                throw DYError.decode("URL 拼接失败")
            }
            request = URLRequest(url: url)
            request.httpMethod = "GET"
            for (key, value) in signed.headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
        } else {
            // POST：a_bogus 要把表单原文一起吃进签名，所以先算签名再编码 body。
            let form = DYWebSign.query(params)
            let ab = DYABogus.sign(query: "", form: form, userAgent: DYIdentity.userAgent)
            var withAB = params
            withAB.append(("a_bogus", ab))
            let signed = DYWebSign.sign(pairs: withAB, uifid: uifid)
            guard let url = URL(string: "https://www.douyin.com" + path) else {
                throw DYError.decode("URL 拼接失败")
            }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(form.utf8)
            for (key, value) in signed.headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }

        request.setValue(DYIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")
        request.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        request.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        request.setValue(jar.cookieHeader, forHTTPHeaderField: "Cookie")

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw DYError.blocked(status: status, body: String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    /// 同时带 `a_bogus` 与网页 secsdk 签名。
    ///
    /// 实测（沙箱内，真实请求）：
    /// - 只带 secsdk：`tab/feed` 通，`comment/list` 返回 0 字节；
    /// - 带 a_bogus：两类接口都通。
    /// 所以统一两套都上，代价只是多几十微秒。
    static func signQuery(pairs: [(String, String)], uifid: String) -> (query: String, headers: [String: String]) {
        let base = DYWebSign.query(pairs)
        let ab = DYABogus.sign(query: base, userAgent: DYIdentity.userAgent)
        var withAB = pairs
        withAB.append(("a_bogus", ab))
        return DYWebSign.sign(pairs: withAB, uifid: uifid)
    }
}
