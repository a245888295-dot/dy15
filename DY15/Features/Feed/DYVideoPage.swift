import SwiftUI

/// 单条视频页：画面 + 右侧操作栏 + 底部文案。
struct DYVideoPage: View {
    let aweme: DYAweme
    let isActive: Bool

    @StateObject private var box = DYPlayerBox()
    @State private var loaded = false

    var body: some View {
        ZStack {
            Color.black

            coverLayer

            DYPlayerLayerView(player: box.player)
                .opacity(box.isReady ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: box.isReady)

            // 透明层接点击：暂停 / 继续
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { box.toggle() }

            statusOverlay

            VStack {
                Spacer()
                bottomInfo
            }

            HStack {
                Spacer()
                actionRail
            }
            .padding(.trailing, 12)
            .padding(.bottom, 120)
        }
        .onChange(of: isActive) { active in
            if active {
                startIfNeeded()
                box.resume()
            } else {
                box.pause()
            }
        }
        .onAppear {
            if isActive {
                startIfNeeded()
            }
        }
    }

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

    private func startIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let urls = aweme.video?.playbackURLs ?? []
        box.load(urls: urls)
    }

    private var bottomInfo: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("@\(aweme.author?.nickname ?? "抖音用户")")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
            if let desc = aweme.desc, !desc.isEmpty {
                Text(desc)
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.92))
                    .lineLimit(3)
            }
            if let play = aweme.statistics?.playCount, play > 0 {
                Text("\(format(play)) 次播放")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 28)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .frame(height: 160)
                .offset(y: 80)
        )
    }

    private var actionRail: some View {
        VStack(spacing: 22) {
            railItem(icon: "heart.fill", text: format(aweme.statistics?.diggCount ?? 0))
            railItem(icon: "bubble.right.fill", text: format(aweme.statistics?.commentCount ?? 0))
            railItem(icon: "arrowshape.turn.up.right.fill", text: format(aweme.statistics?.shareCount ?? 0))
        }
    }

    private func railItem(icon: String, text: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white)
        }
    }

    private func format(_ value: Int) -> String {
        if value >= 10_000 { return String(format: "%.1fw", Double(value) / 10_000) }
        return String(value)
    }
}
