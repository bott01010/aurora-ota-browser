import SwiftUI
import WebKit

/// 把某个标签页的 WKWebView 嵌入 SwiftUI
struct WebViewRepresentable: UIViewRepresentable {
    let tab: BrowserTab

    func makeUIView(context: Context) -> WKWebView {
        tab.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// 当前标签的内容区：起始页 or 网页
struct ActiveContentView: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        if tab.isStartPage {
            StartPageView()
        } else {
            WebHostView(tab: tab)
        }
    }
}

struct WebHostView: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        ZStack {
            Color.white
            WebViewRepresentable(tab: tab)
            if let message = tab.errorMessage {
                ErrorOverlay(message: message) {
                    tab.errorMessage = nil
                    if let url = tab.webView.url {
                        tab.webView.reload()
                    } else if let url = URL(string: tab.urlString) {
                        tab.webView.load(URLRequest(url: url))
                    }
                }
            }
        }
    }
}

/// 加载失败页
struct ErrorOverlay: View {
    @EnvironmentObject private var browser: BrowserController
    let message: String
    let retry: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.97, green: 0.97, blue: 0.99), Color(red: 0.93, green: 0.94, blue: 0.97)],
                startPoint: .top,
                endPoint: .bottom
            )
            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.05))
                        .frame(width: 64, height: 64)
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundColor(Color(white: 0.43))
                }
                Text("无法打开该页面")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(AuroraTheme.ink)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundColor(Color(white: 0.43))
                    .multilineTextAlignment(.center)
                    .lineLimit(6)
                    .padding(.horizontal, 28)
                HStack(spacing: 10) {
                    PillButton(title: "重新载入", prominent: true) {
                        retry()
                    }
                    PillButton(title: "返回起始页") {
                        browser.goHome()
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}
