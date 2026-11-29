import SwiftUI
import AVFoundation

/// 全局只配一次音频会话：不配的话静音键一开就没声音，熄屏也会断。
enum DYAudio {
    private static var configured = false

    static func configure() {
        guard !configured else { return }
        configured = true
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }
}

/// 一个播放器实例的薄封装：多候选地址 + 失败自动换源 + 循环播放。
///
/// 之所以要"多候选"：抖音同一批 `url_list` 里既有 403 的 CDN 直链，
/// 也有能 302 到可播地址的官方跳转链接，顺序不可靠，只能试。
final class DYPlayerBox: ObservableObject {
    let player = AVPlayer()

    /// 真正出画面了才为 true，UI 靠它决定要不要露出播放层。
    @Published private(set) var isReady = false
    @Published private(set) var isPlaying = false
    @Published private(set) var isFailed = false
    @Published private(set) var progress: Double = 0
    /// 最近一次失败原因，直接显示在页面上，用户反馈时不用猜。
    @Published private(set) var lastError: String?

    private var candidates: [URL] = []
    private var currentURL: URL?
    private var cursor = 0
    private var attempts = 0
    private var useProxy = false
    private var wantsPlay = false

    private var currentItem: AVPlayerItem?
    /// 切清晰度时记住原播放位置，等新地址 ready 后跳回去。
    private var pendingSeek: CMTime?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?
    private var watchdog: DispatchWorkItem?

    /// 每个候选最多等这么久，超时就当作不可用换下一个。
    private let perCandidateTimeout: TimeInterval = 6
    /// 每个通道（直连 / 代理）最多试几个候选，避免一路试到底把用户等睡着。
    private let maxAttemptsPerPass = 3

    init() {
        DYAudio.configure()
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = true

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.player.seek(to: .zero)
            self.player.play()
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self, let item = self.player.currentItem else { return }
            let total = CMTimeGetSeconds(item.duration)
            guard total.isFinite, total > 0 else { return }
            self.progress = min(1, max(0, CMTimeGetSeconds(time) / total))
        }
    }

    deinit {
        watchdog?.cancel()
        statusObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }

    // MARK: - 装载

    func load(urls: [URL]) {
        guard !urls.isEmpty else {
            isFailed = true
            return
        }
        candidates = urls
        cursor = 0
        attempts = 0
        useProxy = false
        wantsPlay = true
        isFailed = false
        isReady = false
        attempt()
    }

    private func attempt() {
        watchdog?.cancel()
        statusObservation = nil

        guard cursor < candidates.count, attempts < maxAttemptsPerPass else {
            // 直连这一轮没成，换本地代理再来一轮
            if !useProxy {
                useProxy = true
                cursor = 0
                attempts = 0
                attempt()
            } else {
                isReady = false
                isPlaying = false
                isFailed = true
            }
            return
        }

        attempts += 1
        let url = candidates[cursor]
        cursor += 1
        currentURL = url

        let asset = useProxy ? DYMedia.proxiedAsset(url) : DYMedia.asset(url)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 3
        currentItem = item

        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, self.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.watchdog?.cancel()
                    self.isReady = true
                    self.isFailed = false
                    if let seek = self.pendingSeek {
                        self.player.seek(to: seek, toleranceBefore: .zero, toleranceAfter: .zero)
                        self.pendingSeek = nil
                    }
                    if self.wantsPlay {
                        self.player.play()
                        self.isPlaying = true
                    }
                case .failed:
                    self.lastError = item.error?.localizedDescription ?? "解码失败"
                    self.advance()
                default:
                    break
                }
            }
        }

        player.replaceCurrentItem(with: item)
        if wantsPlay { player.play(); isPlaying = true }

        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isReady, self.currentItem === item else { return }
            self.lastError = "连接超时（\(url.host ?? "未知域名")）"
            self.advance()
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + perCandidateTimeout, execute: work)
    }

    private func advance() {
        watchdog?.cancel()
        watchdog = nil
        attempt()
    }

    // MARK: - 控制

    /// 长按加速：按住 2 倍速，松手恢复。暂停状态下不动。
    func boost(_ on: Bool) {
        guard isReady, isPlaying else { return }
        player.rate = on ? 2.0 : 1.0
    }

    /// 切清晰度：换一条地址重新起播，位置保持不变。
    func switchQuality(to url: URL) {
        guard isReady else { return }
        pendingSeek = player.currentTime()
        candidates = [url]
        cursor = 0
        attempts = 0
        useProxy = false
        isReady = false
        isFailed = false
        lastError = nil
        wantsPlay = true
        attempt()
    }

    func toggle() {
        guard isReady else { return }
        if isPlaying {
            player.pause()
            wantsPlay = false
        } else {
            player.play()
            wantsPlay = true
        }
        isPlaying.toggle()
    }

    func pause() {
        wantsPlay = false
        player.pause()
        isPlaying = false
    }

    func resume() {
        // 先记下"想播"，否则还没 ready 时切回来，等 ready 了也不会自动开始。
        wantsPlay = true
        guard isReady else { return }
        player.play()
        isPlaying = true
    }

    func retry() {
        cursor = 0
        attempts = 0
        useProxy = false
        isFailed = false
        isReady = false
        wantsPlay = true
        attempt()
    }
}

/// AVPlayerLayer 的 SwiftUI 桥。用 UIView 承载而不是 VideoPlayer，
/// 是为了拿到 `resizeAspect` 与无控制条的纯净画面。
struct DYPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> DYPlayerContainerView {
        let view = DYPlayerContainerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: DYPlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

final class DYPlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // layerClass 已经保证类型，这里的强转不会失败。
        layer as! AVPlayerLayer
    }
}
