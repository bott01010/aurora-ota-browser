import SwiftUI

struct RootView: View {
    @StateObject private var browser = BrowserController()
    @FocusState private var addressFocused: Bool

    var body: some View {
        ZStack {
            AuroraTheme.wallpaper.ignoresSafeArea()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar
        }
        .overlay(alignment: .top) {
            topProgress
        }
        .overlay(alignment: .top) {
            toastView
        }
        .animation(.easeOut(duration: 0.2), value: browser.toast)
        .environmentObject(browser)
        .sheet(isPresented: $browser.showOTA) {
            OTAPanelView()
                .environmentObject(browser)
        }
        .sheet(isPresented: $browser.showPermissions) {
            PermissionSheet()
        }
        .sheet(isPresented: $browser.showTabs) {
            TabsSheet()
                .environmentObject(browser)
        }
        .onAppear {
            if browser.tabs.isEmpty {
                browser.newTab(select: true, startPage: true)
            }
        }
    }

    // MARK: 内容区

    @ViewBuilder
    private var content: some View {
        if let tab = browser.activeTab {
            ActiveContentView(tab: tab)
                .id(tab.id)
        } else {
            AuroraTheme.wallpaper
        }
    }

    // MARK: 顶部加载进度条

    @ViewBuilder
    private var topProgress: some View {
        if browser.isLoading {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Color.clear
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [AuroraTheme.blue, Color(red: 0.39, green: 0.82, blue: 1.0)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, min(1, browser.progress)) * geo.size.width, height: 2.5)
                }
            }
            .frame(height: 2.5)
            .allowsHitTesting(false)
        }
    }

    // MARK: 轻提示

    @ViewBuilder
    private var toastView: some View {
        if let toast = browser.toast {
            Text(toast)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(red: 0.12, green: 0.11, blue: 0.14).opacity(0.92), in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }

    // MARK: 底部 Safari 风格工具栏

    private var bottomBar: some View {
        HStack(spacing: 3) {
            barButton(symbol: "chevron.left", enabled: browser.canGoBack) {
                browser.goBack()
            }
            barButton(symbol: "chevron.right", enabled: browser.canGoForward) {
                browser.goForward()
            }

            addressPill

            Button {
                addressFocused = false
                browser.showOTA = true
            } label: {
                Image(systemName: "cpu")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color(red: 0.35, green: 0.31, blue: 0.84))
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("OTA 控制台")

            Button {
                addressFocused = false
                browser.showTabs = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "square.on.square")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color(red: 0.25, green: 0.22, blue: 0.34))
                        .frame(width: 34, height: 36)
                    if browser.tabs.count > 1 {
                        Text("\(browser.tabs.count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 15, minHeight: 15)
                            .background(AuroraTheme.blue, in: Capsule())
                            .offset(x: -1, y: 1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("标签页")
        }
        .padding(.horizontal, 7)
        .padding(.top, 7)
        .padding(.bottom, 2)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.black.opacity(0.07))
                .frame(height: 0.5)
        }
    }

    private func barButton(symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Color(red: 0.22, green: 0.2, blue: 0.3).opacity(enabled ? 1 : 0.28))
                .frame(width: 29, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var addressPill: some View {
        HStack(spacing: 6) {
            Image(systemName: browser.addressText.hasPrefix("https://") ? "lock.fill" : "globe")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(AuroraTheme.blue)
            TextField("搜索或输入网址", text: $browser.addressText)
                .focused($addressFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .keyboardType(.URL)
                .submitLabel(.go)
                .font(.system(size: 14))
                .foregroundColor(AuroraTheme.ink)
                .onSubmit {
                    addressFocused = false
                    browser.submitAddress()
                }
            if browser.isLoading {
                Button {
                    browser.stopLoading()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(AuroraTheme.ink2)
                        .frame(width: 24, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("停止加载")
            } else {
                Button {
                    browser.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AuroraTheme.ink2)
                        .frame(width: 24, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重新载入")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(
            Color.white.opacity(addressFocused ? 1.0 : 0.72),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(addressFocused ? AuroraTheme.blue.opacity(0.6) : Color.black.opacity(0.06), lineWidth: addressFocused ? 1.5 : 0.8)
        )
        .frame(maxWidth: .infinity)
    }
}
