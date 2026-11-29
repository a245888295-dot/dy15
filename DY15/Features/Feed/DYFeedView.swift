import SwiftUI

/// 竖向翻页。用 DragGesture + offset 而不是 TabView 旋转，
/// 原因是旋转法在 iOS 15 上会把安全区和手势方向一起转掉，长按/点击的坐标系也会错位。
struct DYFeedView: View {
    @StateObject private var store = DYFeedStore()
    @State private var index = 0
    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                if store.items.isEmpty && store.isLoading {
                    ProgressView().progressViewStyle(.circular).tint(.white)
                }

                ForEach(Array(store.items.enumerated()), id: \.element.id) { position, aweme in
                    if abs(position - index) <= 1 {
                        DYVideoPage(aweme: aweme, isActive: position == index && !isDragging)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .offset(y: CGFloat(position - index) * geo.size.height + dragOffset)
                    }
                }

                if let error = store.errorText, store.items.isEmpty {
                    VStack(spacing: 12) {
                        Text(error)
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                        Button("重试") {
                            Task { await store.refresh() }
                        }
                        .foregroundColor(.white)
                    }
                    .padding(24)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { value in
                        isDragging = true
                        dragOffset = value.translation.height
                    }
                    .onEnded { value in
                        let threshold = geo.size.height * 0.18
                        if value.translation.height < -threshold {
                            index = min(index + 1, max(store.items.count - 1, 0))
                        } else if value.translation.height > threshold {
                            index = max(index - 1, 0)
                        }
                        isDragging = false
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            dragOffset = 0
                        }
                    }
            )
            .animation(.interactiveSpring(response: 0.34, dampingFraction: 0.86), value: index)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .task { await store.loadFirstIfNeeded() }
        .onChange(of: index) { newValue in
            Task { await store.loadMoreIfNeeded(current: newValue) }
        }
    }
}
