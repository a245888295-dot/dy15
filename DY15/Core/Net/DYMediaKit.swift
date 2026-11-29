import Foundation
import AVFoundation

/// 抖音 CDN 的取流规则，集中在这里，其他文件不要再自己拼 URLRequest。
///
/// 实测结论（沙箱内，真机同款行为）：
/// - `v26-web-prime.douyinvod.com` 的直链即使带 UA + Referer 也是 403；
/// - `https://www.douyin.com/aweme/v1/play/?video_id=...` 会 302 到
///   `v26-web.douyinvod.com`，带 UA + Referer 返回 200 / video/mp4。
/// - 播放器默认的 CoreMedia UA 一定 403，必须手动覆盖。
enum DYMedia {
    /// 与抓 Cookie 的 WebView 用同一个 UA，避免"网页发我的票、我换个身份去用"。
    static let userAgent = DYIdentity.userAgent

    static var headers: [String: String] {
        [
            "User-Agent": userAgent,
            "Referer": "https://www.douyin.com/",
            "Accept": "*/*",
            "Accept-Language": "zh-CN,zh;q=0.9",
        ]
    }

    /// 方案 A：AVURLAsset 的请求头字段。代码最少，绝大多数情况下够用。
    static func asset(_ url: URL) -> AVURLAsset {
        AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
    }

    /// 方案 B：本地资源代理。不依赖上面那个未公开的 key，
    /// 由我们自己带 header 去拉，Range 原样转发。放在 A 失败后兜底。
    static func proxiedAsset(_ url: URL) -> AVURLAsset {
        let loader = DYStreamLoader(remote: url, headers: headers)
        let asset = AVURLAsset(url: loader.proxyURL)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        DYStreamRegistry.shared.keep(loader, key: loader.proxyURL.absoluteString)
        return asset
    }
}

/// AVAssetResourceLoader 的 delegate 是弱引用，必须有人把 loader 留住。
final class DYStreamRegistry {
    static let shared = DYStreamRegistry()

    private var storage: [(String, DYStreamLoader)] = []
    private let lock = NSLock()
    private let capacity = 40

    func keep(_ loader: DYStreamLoader, key: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll { $0.0 == key }
        storage.append((key, loader))
        if storage.count > capacity {
            storage.removeFirst(storage.count - capacity)
        }
    }
}

/// 把 https 流量伪装成自定义 scheme，AVPlayer 就会把每个请求交给这里，
/// 我们再补上 Referer / UA 去请求真正的地址。
final class DYStreamLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {
    static let scheme = "dyproxy"

    let queue = DispatchQueue(label: "me.dy15.stream-loader", qos: .userInitiated)

    private let remote: URL
    private let headers: [String: String]
    private var loadingRequests: [Int: AVAssetResourceLoadingRequest] = [:]
    /// AVFoundation 会在不同线程上回调 shouldWait / didCancel，而数据回调在自己的串行队列上，
    /// 对同一张表的读写必须加锁，否则就是偶发崩溃。
    private let lock = NSLock()

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 6
        let opQueue = OperationQueue()
        opQueue.maxConcurrentOperationCount = 1
        opQueue.underlyingQueue = queue
        return URLSession(configuration: config, delegate: self, delegateQueue: opQueue)
    }()

    init(remote: URL, headers: [String: String]) {
        self.remote = remote
        self.headers = headers
        super.init()
    }

    var proxyURL: URL {
        var components = URLComponents(url: remote, resolvingAgainstBaseURL: false)
        components?.scheme = Self.scheme
        return components?.url ?? remote
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let proxy = loadingRequest.request.url else { return false }
        var components = URLComponents(url: proxy, resolvingAgainstBaseURL: false)
        components?.scheme = remote.scheme
        guard let realURL = components?.url else { return false }

        var request = URLRequest(url: realURL)
        request.timeoutInterval = 20
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        // AVPlayer 靠 Range 做边下边播，必须原样带过去
        if let range = loadingRequest.request.value(forHTTPHeaderField: "Range") {
            request.setValue(range, forHTTPHeaderField: "Range")
        }
        if let ifRange = loadingRequest.request.value(forHTTPHeaderField: "If-Range") {
            request.setValue(ifRange, forHTTPHeaderField: "If-Range")
        }

        let task = session.dataTask(with: request)
        store(loadingRequest, for: task.taskIdentifier)
        task.resume()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        guard let identifier = take(for: loadingRequest) else { return }
        session.getAllTasks { tasks in
            tasks.first { $0.taskIdentifier == identifier }?.cancel()
        }
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let loadingRequest = peek(dataTask.taskIdentifier),
           let info = loadingRequest.contentInformationRequest {
            info.contentType = response.mimeType ?? "video/mp4"
            info.isByteRangeAccessSupported = true
            var total = response.expectedContentLength
            if let http = response as? HTTPURLResponse,
               let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
               let value = contentRange.split(separator: "/").last.flatMap({ Int64($0) }) {
                total = value
            }
            if total > 0 { info.contentLength = total }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        peek(dataTask.taskIdentifier)?.dataRequest?.respond(with: data)
    }

    /// `aweme/v1/play` 会 302 到 CDN，跨域后系统会重建请求。
    /// 不手动贴回去，跳转后的请求就丢了 Referer，直接 403。
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var forwarded = request
        for (key, value) in headers {
            forwarded.setValue(value, forHTTPHeaderField: key)
        }
        if let range = task.originalRequest?.value(forHTTPHeaderField: "Range") {
            forwarded.setValue(range, forHTTPHeaderField: "Range")
        }
        completionHandler(forwarded)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let loadingRequest = take(task.taskIdentifier) else { return }
        if let error {
            loadingRequest.finishLoading(with: error)
        } else {
            loadingRequest.finishLoading()
        }
    }

    // MARK: - 表操作（全部加锁）

    private func store(_ request: AVAssetResourceLoadingRequest, for identifier: Int) {
        lock.lock()
        loadingRequests[identifier] = request
        lock.unlock()
    }

    private func peek(_ identifier: Int) -> AVAssetResourceLoadingRequest? {
        lock.lock()
        defer { lock.unlock() }
        return loadingRequests[identifier]
    }

    private func take(_ identifier: Int) -> AVAssetResourceLoadingRequest? {
        lock.lock()
        defer { lock.unlock() }
        return loadingRequests.removeValue(forKey: identifier)
    }

    private func take(for request: AVAssetResourceLoadingRequest) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard let identifier = loadingRequests.first(where: { $0.value === request })?.key else { return nil }
        loadingRequests.removeValue(forKey: identifier)
        return identifier
    }
}
