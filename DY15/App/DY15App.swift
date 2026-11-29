import SwiftUI

@main
struct DY15App: App {
    var body: some Scene {
        WindowGroup {
            DYRootView()
        }
    }
}

struct DYRootView: View {
    @State private var authed = DYSessionStore.shared.hasSession
    @State private var reminting = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if authed {
                DYFeedView()
                overlayButton
            } else {
                DYLoginView { authed = true }
            }
        }
        .preferredColorScheme(.dark)
        .statusBar(hidden: authed)
    }

    /// 会话过期（空白流 / 403）时的兜底入口：重新走一次离屏 WebView 取 Cookie。
    private var overlayButton: some View {
        Button {
            guard !reminting else { return }
            reminting = true
            Task {
                let jar = await DYCookieMinter().mint()
                await MainActor.run {
                    reminting = false
                    if DYIdentity.uifid(in: jar) == nil { authed = false }
                }
            }
        } label: {
            Image(systemName: reminting ? "arrow.triangle.2.circlepath" : "person.crop.circle")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white.opacity(0.75))
                .padding(10)
                .background(Color.black.opacity(0.25))
                .clipShape(Circle())
        }
        .padding(.top, 54)
        .padding(.trailing, 14)
    }
}
