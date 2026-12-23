import UIKit
import WebKit
import Combine

// MARK: - 单个标签页

final class BrowserTab: Identifiable, ObservableObject {
    let id = UUID()
    let webView: WKWebView

    @Published var title: String
    @Published var urlString: String
    @Published var isLoading: Bool = false
    @Published var progress: Double = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var isStartPage: Bool
    @Published var errorMessage: String?

    init(configuration: WKWebViewConfiguration, startPage: Bool = true) {
        let cfg = (configuration.copy() as? WKWebViewConfiguration) ?? configuration
        // 每个标签用独立的用户内容控制器，确保 Web Bluetooth 注入脚本与桥接 handler 只注册一次
        let contentController = WKUserContentController()
        cfg.userContentController = contentController
        WebBluetoothBridge.shared.attach(to: cfg)
        self.webView = WKWebView(frame: .zero, configuration: cfg)
        self.isStartPage = startPage
        self.title = startPage ? "新标签页" : ""
        self.urlString = ""
        self.webView.allowsBackForwardNavigationGestures = true
        self.webView.allowsLinkPreview = true
        self.webView.scrollView.keyboardDismissMode = .onDrag
    }
}

// MARK: - 浏览器控制器（标签管理 + 导航 + 权限放行）

final class BrowserController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var tabs: [BrowserTab] = []
    @Published var selectedID: UUID?
    @Published var addressText: String = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var showOTA = false
    @Published var showPermissions = false
    @Published var showTabs = false
    @Published var toast: String?

    private let configuration: WKWebViewConfiguration
    private var observations: [NSKeyValueObservation] = []
    private var toastWorkItem: DispatchWorkItem?

    var activeTab: BrowserTab? {
        if let id = selectedID, let match = tabs.first(where: { $0.id == id }) {
            return match
        }
        return tabs.first
    }

    override init() {
        let cfg = WKWebViewConfiguration()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        cfg.defaultWebpagePreferences = prefs
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.websiteDataStore = .default()
        cfg.applicationNameForUserAgent = "AuroraOTA/1.0"
        self.configuration = cfg
        super.init()
    }

    // MARK: 标签管理

    @discardableResult
    func newTab(select: Bool = true, startPage: Bool = true, initialUrl: String? = nil) -> BrowserTab {
        let tab = BrowserTab(configuration: configuration, startPage: startPage)
        configure(tab)
        tabs.append(tab)
        if select {
            selectedID = tab.id
            syncActiveState()
        }
        if let initialUrl {
            navigate(tab: tab, input: initialUrl)
        }
        return tab
    }

    func selectTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        selectedID = id
        syncActiveState()
    }

    func closeTab(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.webView.stopLoading()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tabs.remove(at: index)

        if tabs.isEmpty {
            let fresh = BrowserTab(configuration: configuration, startPage: true)
            configure(fresh)
            tabs.append(fresh)
            selectedID = fresh.id
        } else if selectedID == tab.id {
            let nextIndex = min(index, tabs.count - 1)
            selectedID = tabs[nextIndex].id
        }
        syncActiveState()
    }

    /// 返回起始页：用新的空白起始标签替换当前标签
    func goHome() {
        guard let current = activeTab, let index = tabs.firstIndex(where: { $0.id == current.id }) else {
            newTab(select: true, startPage: true)
            return
        }
        current.webView.stopLoading()
        current.webView.navigationDelegate = nil
        current.webView.uiDelegate = nil
        let fresh = BrowserTab(configuration: configuration, startPage: true)
        configure(fresh)
        tabs[index] = fresh
        selectedID = fresh.id
        syncActiveState()
    }

    private func configure(_ tab: BrowserTab) {
        let wv = tab.webView
        wv.navigationDelegate = self
        wv.uiDelegate = self

        observations.append(wv.observe(\.estimatedProgress, options: [.new]) { [weak self, weak tab] wv, _ in
            DispatchQueue.main.async {
                guard let self, let tab else { return }
                let value = wv.estimatedProgress
                tab.progress = value
                if tab.id == self.selectedID {
                    self.progress = value
                }
            }
        })

        observations.append(wv.observe(\.title, options: [.new]) { [weak tab] wv, _ in
            DispatchQueue.main.async {
                guard let tab, !tab.isStartPage else { return }
                let text = (wv.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, text != tab.title {
                    tab.title = text
                }
            }
        })

        observations.append(wv.observe(\.url, options: [.new]) { [weak self, weak tab] wv, _ in
            DispatchQueue.main.async {
                guard let self, let tab, !tab.isStartPage, let url = wv.url else { return }
                if url.scheme == "about" { return }
                let text = url.absoluteString
                if text != tab.urlString {
                    tab.urlString = text
                }
                if tab.id == self.selectedID {
                    self.addressText = text
                }
            }
        })

        observations.append(wv.observe(\.canGoBack, options: [.new]) { [weak self, weak tab] wv, _ in
            DispatchQueue.main.async {
                guard let self, let tab else { return }
                tab.canGoBack = wv.canGoBack
                if tab.id == self.selectedID {
                    self.canGoBack = wv.canGoBack
                }
            }
        })

        observations.append(wv.observe(\.canGoForward, options: [.new]) { [weak self, weak tab] wv, _ in
            DispatchQueue.main.async {
                guard let self, let tab else { return }
                tab.canGoForward = wv.canGoForward
                if tab.id == self.selectedID {
                    self.canGoForward = wv.canGoForward
                }
            }
        })
    }

    private func tab(for webView: WKWebView) -> BrowserTab? {
        tabs.first { $0.webView === webView }
    }

    func syncActiveState() {
        guard let tab = activeTab else {
            addressText = ""
            canGoBack = false
            canGoForward = false
            isLoading = false
            progress = 0
            return
        }
        addressText = tab.urlString
        canGoBack = tab.canGoBack
        canGoForward = tab.canGoForward
        isLoading = tab.isLoading
        progress = tab.progress
    }

    // MARK: 地址解析与导航

    func normalizeURL(from raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()

        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return URL(string: text)
        }
        if lower.hasPrefix("about:") || lower.hasPrefix("data:") || lower.hasPrefix("javascript:") {
            return nil
        }

        let hostPart = String(text.split(separator: "/").first ?? "")
        let looksLikeHost = !hostPart.isEmpty
            && !hostPart.contains(" ")
            && (hostPart.contains(".") || hostPart.contains(":") || hostPart.lowercased() == "localhost")

        if !looksLikeHost {
            let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
            return URL(string: "https://www.bing.com/search?q=\(query)")
        }

        let hostLower = hostPart.lowercased()
        let isLocal = hostLower.hasPrefix("localhost")
            || hostLower.hasPrefix("127.")
            || hostLower.hasPrefix("10.")
            || hostLower.hasPrefix("192.168.")
            || hostLower.hasPrefix("172.")
            || hostLower.hasSuffix(".local")
        let scheme = isLocal ? "http://" : "https://"
        return URL(string: scheme + text)
    }

    func navigate(tab: BrowserTab, input: String) {
        guard let url = normalizeURL(from: input) else {
            showToast("请输入有效的网址或搜索内容")
            if tab.id == selectedID {
                addressText = tab.urlString
            }
            return
        }
        tab.isStartPage = false
        tab.errorMessage = nil
        tab.isLoading = true
        tab.urlString = url.absoluteString
        if tab.title.isEmpty || tab.title == "新标签页" {
            tab.title = url.host ?? url.absoluteString
        }
        if tab.id == selectedID {
            addressText = url.absoluteString
            isLoading = true
            canGoBack = tab.webView.canGoBack
            canGoForward = tab.webView.canGoForward
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .useProtocolCachePolicy
        tab.webView.load(request)
    }

    func submitAddress() {
        if let tab = activeTab {
            navigate(tab: tab, input: addressText)
        } else {
            let tab = newTab(select: true, startPage: true)
            navigate(tab: tab, input: addressText)
        }
    }

    func openFromStart(_ input: String) {
        guard let url = normalizeURL(from: input) else {
            showToast("请输入有效的网址或搜索内容")
            return
        }
        if let tab = activeTab, tab.isStartPage {
            navigate(tab: tab, input: url.absoluteString)
        } else {
            let tab = newTab(select: true, startPage: true)
            navigate(tab: tab, input: url.absoluteString)
        }
    }

    func openInActiveTab(_ input: String) {
        if let tab = activeTab {
            navigate(tab: tab, input: input)
        } else {
            let tab = newTab(select: true, startPage: true)
            navigate(tab: tab, input: input)
        }
    }

    func goBack() {
        activeTab?.webView.goBack()
    }

    func goForward() {
        activeTab?.webView.goForward()
    }

    func stopLoading() {
        activeTab?.webView.stopLoading()
        if let tab = activeTab {
            tab.isLoading = false
            if tab.id == selectedID { isLoading = false }
        }
    }

    func reload() {
        guard let tab = activeTab, !tab.isStartPage else { return }
        tab.errorMessage = nil
        if tab.webView.url != nil {
            tab.webView.reload()
        } else if let url = URL(string: tab.urlString) {
            tab.webView.load(URLRequest(url: url))
        }
    }

    // MARK: 轻提示

    func showToast(_ text: String) {
        toast = text
        toastWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            if self?.toast == text {
                self?.toast = nil
            }
        }
        toastWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: item)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let tab = tab(for: webView) else { return }
        tab.isLoading = true
        tab.errorMessage = nil
        if tab.id == selectedID {
            isLoading = true
            progress = max(progress, 0.05)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let tab = tab(for: webView) else { return }
        tab.isLoading = false
        tab.errorMessage = nil
        tab.canGoBack = webView.canGoBack
        tab.canGoForward = webView.canGoForward
        tab.progress = 1
        if tab.id == selectedID {
            isLoading = false
            progress = 1
            canGoBack = webView.canGoBack
            canGoForward = webView.canGoForward
            if let url = webView.url, url.scheme != "about" {
                addressText = url.absoluteString
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(webView: webView, error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(webView: webView, error: error)
    }

    private func handleFailure(webView: WKWebView, error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        // WebKitErrorFrameLoadInterruptedByPolicyChange(102) / 取消(101)
        if ns.domain == "WebKitErrorDomain" && (ns.code == 101 || ns.code == 102) { return }

        guard let tab = tab(for: webView) else { return }
        let failing = (ns.userInfo[NSURLErrorFailingURLStringErrorKey] as? String) ?? tab.urlString
        tab.isLoading = false
        tab.errorMessage = failing.isEmpty ? error.localizedDescription : "\(failing)\n\(error.localizedDescription)"
        if tab.id == selectedID {
            isLoading = false
            progress = 0
            canGoBack = webView.canGoBack
            canGoForward = webView.canGoForward
            addressText = tab.urlString
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()
        if ["http", "https", "about", "data", "blob"].contains(scheme) || url.isFileURL {
            decisionHandler(.allow)
            return
        }
        if ["tel", "mailto", "sms", "facetime", "itms-apps", "maps"].contains(scheme),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        decisionHandler(.cancel)
    }

    /// 局域网设备常用自签名 HTTPS 证书：直接接受，避免 OTA 页面与上传被证书错误阻断
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    // MARK: WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil, let url = navigationAction.request.url else {
            return nil
        }
        let tab = BrowserTab(configuration: configuration, startPage: false)
        configure(tab)
        tabs.append(tab)
        selectedID = tab.id
        syncActiveState()
        navigate(tab: tab, input: url.absoluteString)
        return nil
    }

    /// 网页请求摄像头/麦克风时自动允许
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        presentAlert(title: webView.url?.host ?? "网页提示", message: message, buttons: ["好"]) { _, _ in
            completionHandler()
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        presentAlert(title: webView.url?.host ?? "网页提示", message: message, buttons: ["取消", "确定"]) { index, _ in
            completionHandler(index == 1)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        presentAlert(title: webView.url?.host ?? "网页提示", message: prompt, buttons: ["取消", "确定"], textField: defaultText) { index, text in
            completionHandler(index == 1 ? (text ?? "") : nil)
        }
    }

    // MARK: 弹窗辅助

    private func presentAlert(title: String, message: String, buttons: [String], textField: String? = nil, completion: @escaping (Int, String?) -> Void) {
        guard let host = topViewController() else {
            completion(0, nil)
            return
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        if let textField {
            alert.addTextField { field in
                field.text = textField
                field.autocapitalizationType = .none
                field.autocorrectionType = .no
            }
        }
        for (index, title) in buttons.enumerated() {
            let style: UIAlertAction.Style = (buttons.count > 1 && index == 0) ? .cancel : .default
            alert.addAction(UIAlertAction(title: title, style: style) { _ in
                completion(index, alert.textFields?.first?.text)
            })
        }
        host.present(alert, animated: true)
    }

    private func topViewController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        guard let root = windows.first(where: { $0.isKeyWindow })?.rootViewController ?? windows.first?.rootViewController else {
            return nil
        }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
