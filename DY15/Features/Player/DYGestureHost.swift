import SwiftUI
import UIKit

/// 手势宿主：把单击 / 双击 / 长按交给 UIKit 仲裁。
///
/// 为什么不用 SwiftUI 的 .onTapGesture(count:2) + .onTapGesture + .onLongPressGesture：
/// 这三个挂在同一层时，SwiftUI 会按注册顺序抢识别权，双击经常变成「先暂停再点赞」，
/// 长按和 tap 也会互相吞。DouDuo 的 PlayerGestureView 同样是下沉到 UIKit 解决的，这里照做。
/// 竖向翻页仍交给外层 SwiftUI DragGesture —— 本宿主不含 pan，不会抢。
struct DYGestureHost: UIViewRepresentable {
    /// 单击：暂停 / 播放
    var onSingleTap: () -> Void
    /// 双击：点赞，参数是触点（用来把大红心放在手指位置）
    var onDoubleTap: (CGPoint) -> Void
    /// 长按开始：切 2 倍速
    var onPressBegan: () -> Void
    /// 长按结束：恢复 1 倍速
    var onPressEnded: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = TouchView()
        view.backgroundColor = .clear
        let c = context.coordinator

        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.handleDouble(_:)))
        double.numberOfTapsRequired = 2
        double.cancelsTouchesInView = false

        let single = UITapGestureRecognizer(target: c, action: #selector(Coordinator.handleSingle(_:)))
        single.numberOfTapsRequired = 1
        single.require(toFail: double)          // 关键：单击等双击失败才算数
        single.cancelsTouchesInView = false

        let press = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.handlePress(_:)))
        press.minimumPressDuration = 0.26
        press.allowableMovement = 26            // 手指轻微抖动不算移动
        press.cancelsTouchesInView = false
        press.delaysTouchesBegan = false

        view.addGestureRecognizer(single)
        view.addGestureRecognizer(double)
        view.addGestureRecognizer(press)
        view.isMultipleTouchEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    /// 只接手势、不画东西，命中区域必须铺满，否则空白处点不动。
    final class TouchView: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let hit = super.hitTest(point, with: event)
            return hit === self ? self : hit
        }
    }

    final class Coordinator: NSObject {
        var parent: DYGestureHost
        private var pressing = false

        init(_ parent: DYGestureHost) { self.parent = parent }

        @objc func handleSingle(_ g: UITapGestureRecognizer) {
            parent.onSingleTap()
        }

        @objc func handleDouble(_ g: UITapGestureRecognizer) {
            parent.onDoubleTap(g.location(in: g.view))
        }

        @objc func handlePress(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began:
                guard !pressing else { return }
                pressing = true
                parent.onPressBegan()
            case .ended, .cancelled, .failed:
                guard pressing else { return }
                pressing = false
                parent.onPressEnded()
            default:
                break
            }
        }
    }
}
