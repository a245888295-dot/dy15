import SwiftUI
import UIKit
import AVFoundation

/// 单条视频页：画面 + 手势 + 右侧操作栏 + 底部文案。
struct DYVideoPage: View {
    let aweme: DYAweme
    let isActive: Bool

    @StateObject private var box = DYPlayerBox()
    @State private var loaded = false

    @State private var showComments = false
    @State private var showQuality = false
    @State private var toast: String?
    @State private var toastToken = 0

    @State private var liked = false
    @State private var likeDelta = 0
    @State private var heartBurst = false

    @State private var boosting = false
    @State private var heartPoint = CGPoint.zero

    @State private var qualityLabel: String?
    @State private var showAuthor = false

    var body: some View {
        ZStack {
            Color.black

            coverLayer

            DYPlayerLayerView(player: box.player)
                .opacity(box.isReady ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: box.isReady)

            gestureLayer

            statusOverlay

            if boosting {
                boostBadge
            }

            if heartBurst {
                Image(systemName: "heart.fill")
                    .font(.system(size: 96))
                    .foregroundColor(.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.35), radius: 12)
                    .position(x: heartPoint.x, y: heartPoint.y)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }

            VStack {
                Spacer()
                bottomInfo
            }

            HStack {
                Spacer()
                actionRail
            }
            .padding(.trailing, 10)
            .padding(.bottom, 128)

            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.black.opacity(0.7))
                        .clipShape(Capsule())
                        .padding(.bottom, 170)
                    Spacer()
                }
                .transition(.opacity)
            }

            if showComments {
                DYCommentsView(awemeID: aweme.awemeId) {
                    showComments = false
                }
                .transition(.move(edge: .bottom))
                .zIndex(20)
            }
        }
        .confirmationDialog("清晰度", isPresented: $showQuality, titleVisibility: .visible) {
            ForEach(qualities) { quality in
                Button(quality.label) { switchQuality(to: quality) }
            }
            Button("取消", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showAuthor) {
            if let sec = aweme.author?.secUid,
               let url = URL(string: "https://www.douyin.com/user/\(sec)") {
                DYWebScreen(title: aweme.author?.nickname ?? "作者主页",
                            url: url,
                            mode: .mobile)
            }
        }
        .onChange(of: isActive) { active in
            if active {
                startIfNeeded()
                box.resume()
            } else {
                cancelBoost()
                box.pause()
            }
        }
        .onAppear {
            if isActive { startIfNeeded() }
        }
    }

    // MARK: - 画面

    private var coverLayer: some View {
        Group {
            if let cover = aweme.video?.coverURL {
                AsyncImage(url: cover) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        Color.black
                    }
                }
            } else {
                Color.black
            }
        }
    }

    /// 手势交给 UIKit 仲裁：单击暂停、双击点赞（红心落在手指处）、长按 2 倍速。
    private var gestureLayer: some View {
        DYGestureHost(
            onSingleTap: { box.toggle() },
            onDoubleTap: { point in
                heartPoint = point
                doubleTapLike()
            },
            onPressBegan: {
                boosting = true
                box.boost(true)
            },
            onPressEnded: { cancelBoost() }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var boostBadge: some View {
        VStack(spacing: 4) {
            Image(systemName: "forward.fill")
                .font(.system(size: 18))
            Text("2 倍速播放中")
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.black.opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .offset(y: -60)
    }

    @ViewBuilder
    private var statusOverlay: some View {
        if box.isFailed {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28))
                    .foregroundColor(.white.opacity(0.75))
                Text("这条视频取不到流")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.75))
                if let reason = box.lastError {
                    Text(reason)
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.45))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, 6)
                }
                Button("重试") { box.retry() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.18))
                    .clipShape(Capsule())
            }
            .padding(20)
            .background(Color.black.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        } else if !box.isReady {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.white)
        }
    }

    // MARK: - 底部信息

    private var bottomInfo: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("@\(aweme.author?.nickname ?? "抖音用户")")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .onTapGesture { showAuthor = true }
                .overlay(alignment: .bottomLeading) {
                    if aweme.author?.secUid != nil {
                        Rectangle()
                            .fill(Color.white.opacity(0.35))
                            .frame(height: 1)
                            .offset(y: 3)
                    }
                }

            if let desc = aweme.desc, !desc.isEmpty {
                Text(desc)
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.92))
                    .lineLimit(3)
            }

            HStack(spacing: 10) {
                if let label = qualityLabel ?? qualities.first?.label {
                    Button {
                        showQuality = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "rectangle.on.rectangle")
                                .font(.system(size: 10))
                            Text(label)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.16))
                        .clipShape(Capsule())
                    }
                }

                if let play = aweme.statistics?.playCount, play > 0 {
                    Text("\(format(play)) 次播放")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
            .padding(.top, 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 30)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.58)], startPoint: .top, endPoint: .bottom)
                .frame(height: 170)
                .offset(y: 85)
        )
    }

    // MARK: - 右侧操作栏

    private var actionRail: some View {
        VStack(spacing: 20) {
            Button(action: toggleLike) {
                railItem(icon: liked ? "heart.fill" : "heart",
                         color: liked ? Color(red: 1, green: 0.24, blue: 0.35) : .white,
                         text: format(max(0, (aweme.statistics?.diggCount ?? 0) + likeDelta)))
            }
            .buttonStyle(.plain)

            Button { showComments = true } label: {
                railItem(icon: "bubble.right.fill", color: .white,
                         text: format(aweme.statistics?.commentCount ?? 0))
            }
            .buttonStyle(.plain)

            Button(action: copyLink) {
                railItem(icon: "arrowshape.turn.up.right.fill", color: .white,
                         text: format(aweme.statistics?.shareCount ?? 0))
            }
            .buttonStyle(.plain)
        }
    }

    private func railItem(icon: String, color: Color, text: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 27))
                .foregroundColor(color)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
        }
        .frame(width: 46)
        .contentShape(Rectangle())
    }

    // MARK: - 行为

    private var qualities: [DYQuality] {
        aweme.video?.qualityOptions ?? []
    }

    private func startIfNeeded() {
        guard !loaded else { return }
        loaded = true
        box.load(urls: aweme.video?.playbackURLs ?? [])
    }

    private func cancelBoost() {
        if boosting {
            boosting = false
            box.boost(false)
        }
    }

    private func switchQuality(to quality: DYQuality) {
        guard box.isReady else {
            toastNow("视频还没准备好")
            return
        }
        qualityLabel = quality.label
        box.switchQuality(to: quality.url)
        toastNow("已切到 \(quality.label)")
    }

    private func doubleTapLike() {
        if !liked {
            toggleLike()
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) {
            heartBurst = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
            withAnimation(.easeOut(duration: 0.2)) {
                heartBurst = false
            }
        }
    }

    private func toggleLike() {
        let target = !liked
        liked = target
        likeDelta += target ? 1 : -1

        if !DYClient.shared.isLoggedIn {
            toastNow("点赞需要先登录（右上角头像）")
            liked = !target
            likeDelta += target ? -1 : 1
            return
        }

        Task {
            do {
                try await DYClient.shared.digg(awemeID: aweme.awemeId, like: target)
            } catch {
                await MainActor.run {
                    liked = !target
                    likeDelta += target ? -1 : 1
                    toastNow(error.localizedDescription)
                }
            }
        }
    }

    private func copyLink() {
        let link = "https://www.douyin.com/video/\(aweme.awemeId)"
        UIPasteboard.general.string = link
        toastNow("链接已复制")
    }

    private func toastNow(_ text: String) {
        toastToken += 1
        let token = toastToken
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if token == toastToken {
                withAnimation(.easeIn(duration: 0.2)) { toast = nil }
            }
        }
    }

    private func format(_ value: Int) -> String {
        if value >= 10_000 { return String(format: "%.1fw", Double(value) / 10_000) }
        return String(value)
    }
}
