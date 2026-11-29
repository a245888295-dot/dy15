import SwiftUI
import AVFoundation

/// 一个播放器实例的薄封装：负责循环、进度、暂停。
/// AVPlayer 用在 iOS 15 上没有任何兼容问题，抖音下发的是标准 mp4（H.264/H.265），不需要 VLC。
final class DYPlayerBox: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var isPlaying = false

    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?
    @Published private(set) var progress: Double = 0

    init() {
        player.actionAtItemEnd = .none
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
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }

    func load(url: URL) {
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        player.replaceCurrentItem(with: item)
        player.play()
        isPlaying = true
    }

    func toggle() {
        if isPlaying {
            player.pause()
        } else {
            player.play()
        }
        isPlaying.toggle()
    }

    func pause() {
        player.pause()
        isPlaying = false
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
