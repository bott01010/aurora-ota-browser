import SwiftUI

struct StartPageView: View {
    @EnvironmentObject private var browser: BrowserController
    @State private var query = ""

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    private var favorites: [FavoriteItem] {
        [
            FavoriteItem(title: "固件 OTA", symbol: "cpu", colors: [Color(red: 0.24, green: 0.63, blue: 1.0), Color(red: 0.33, green: 0.31, blue: 0.95)], action: .ota),
            FavoriteItem(title: "权限说明", symbol: "checkmark.shield.fill", colors: [Color(red: 0.29, green: 0.89, blue: 0.48), Color(red: 0.04, green: 0.65, blue: 0.55)], action: .permissions),
            FavoriteItem(title: "Apple", symbol: "applelogo", colors: [Color(white: 0.28), Color(white: 0.06)], action: .url("https://www.apple.com.cn")),
            FavoriteItem(title: "iCloud", symbol: "cloud.fill", colors: [Color(red: 0.35, green: 0.75, blue: 1.0), Color(red: 0.16, green: 0.48, blue: 0.98)], action: .url("https://www.icloud.com")),
            FavoriteItem(title: "Bing", symbol: "magnifyingglass", colors: [Color(red: 0.1, green: 0.72, blue: 0.78), Color(red: 0.05, green: 0.5, blue: 0.68)], action: .url("https://www.bing.com")),
            FavoriteItem(title: "GitHub", symbol: "chevron.left.forwardslash.chevron.right", colors: [Color(red: 0.45, green: 0.35, blue: 0.9), Color(red: 0.25, green: 0.2, blue: 0.65)], action: .url("https://github.com")),
            FavoriteItem(title: "本地设备", symbol: "wifi.router.fill", colors: [Color(red: 1.0, green: 0.72, blue: 0.3), Color(red: 1.0, green: 0.45, blue: 0.22)], action: .url("http://192.168.4.1")),
            FavoriteItem(title: "百度", symbol: "globe.asia.australia.fill", colors: [Color(red: 0.98, green: 0.35, blue: 0.38), Color(red: 0.84, green: 0.16, blue: 0.26)], action: .url("https://www.baidu.com"))
        ]
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                header
                searchField
                favoritesSection
                cardsSection
                footerTip
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
    }

    // MARK: 顶部问候与时钟

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(DateText.date.string(from: context.date))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AuroraTheme.ink2.opacity(0.8))
                    Text(DateText.greeting(context.date))
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(Color(red: 0.153, green: 0.106, blue: 0.27))
                }
                Spacer(minLength: 8)
                Text(DateText.time.string(from: context.date))
                    .font(.system(size: 46, weight: .thin))
                    .foregroundColor(Color(red: 0.15, green: 0.09, blue: 0.27).opacity(0.82))
                    .monospacedDigit()
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: 起始页搜索框

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(AuroraTheme.ink2)
            TextField("搜索或输入网站名称", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .keyboardType(.URL)
                .submitLabel(.go)
                .font(.system(size: 15))
                .foregroundColor(AuroraTheme.ink)
                .onSubmit {
                    let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    query = ""
                    browser.openFromStart(text)
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(AuroraTheme.ink3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.white.opacity(0.9), lineWidth: 0.8))
        .shadow(color: AuroraTheme.cardShadow, radius: 16, x: 0, y: 8)
    }

    // MARK: 收藏

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("个人收藏")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Color(red: 0.165, green: 0.122, blue: 0.275))
                .padding(.horizontal, 2)
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(favorites) { item in
                    Button {
                        open(item)
                    } label: {
                        VStack(spacing: 7) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(LinearGradient(colors: item.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 60, height: 60)
                                    .shadow(color: item.colors[1].opacity(0.35), radius: 8, x: 0, y: 5)
                                Image(systemName: item.symbol)
                                    .font(.system(size: 23, weight: .semibold))
                                    .foregroundColor(.white)
                            }
                            Text(item.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Color(red: 0.17, green: 0.13, blue: 0.28))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func open(_ item: FavoriteItem) {
        switch item.action {
        case .ota:
            browser.showOTA = true
        case .permissions:
            browser.showPermissions = true
        case .url(let link):
            browser.openFromStart(link)
        }
    }

    // MARK: 功能卡片

    private var cardsSection: some View {
        VStack(spacing: 14) {
            otaCard
            permissionCard
        }
    }

    private var otaCard: some View {
        GlassBox {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.24, green: 0.63, blue: 1.0), Color(red: 0.18, green: 0.31, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 40, height: 40)
                    Image(systemName: "cpu")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("固件 OTA 快捷入口")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(AuroraTheme.ink)
                    Text("局域网 Wi-Fi 上传与原生 BLE 烧录，无需电脑中转")
                        .font(.system(size: 12))
                        .foregroundColor(AuroraTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                PillButton(title: "打开 OTA 控制台", prominent: true) {
                    browser.showOTA = true
                }
                PillButton(title: "权限说明") {
                    browser.showPermissions = true
                }
            }
            HStack(spacing: 6) {
                Chip(text: "① 连接设备")
                Chip(text: "② 选择固件")
                Chip(text: "③ 一键升级")
            }
        }
    }

    private var permissionCard: some View {
        GlassBox {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.29, green: 0.89, blue: 0.48), Color(red: 0.04, green: 0.65, blue: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 40, height: 40)
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("权限与能力报告")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(AuroraTheme.ink)
                    Text("已为 OTA 场景放开的系统能力")
                        .font(.system(size: 12))
                        .foregroundColor(AuroraTheme.ink2)
                }
                Spacer(minLength: 0)
                Text("6")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(Color(red: 0.12, green: 0.09, blue: 0.21))
            }
            HStack(spacing: 6) {
                Chip(text: "本地网络")
                Chip(text: "蓝牙 BLE")
                Chip(text: "相机与麦克风")
            }
            HStack(spacing: 6) {
                Chip(text: "自签 HTTPS")
                Chip(text: "文件选择")
                Chip(text: "多标签会话")
            }
            Button {
                browser.showPermissions = true
            } label: {
                Text("查看权限说明 →")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AuroraTheme.blue)
            }
            .buttonStyle(.plain)
        }
    }

    private var footerTip: some View {
        Text("在地址栏输入网址即可浏览任意网页；局域网 HTTP 地址可直接访问，自签名 HTTPS 证书会自动接受。网页可正常使用 Web Bluetooth（弹出应用内设备选择器），Wi-Fi OTA 可在「固件 OTA 控制台」内完成。")
            .font(.system(size: 11.5))
            .foregroundColor(AuroraTheme.ink2.opacity(0.78))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
    }
}

// MARK: - 辅助类型

struct FavoriteItem: Identifiable {
    var id: String { title }
    let title: String
    let symbol: String
    let colors: [Color]
    let action: FavoriteAction
}

enum FavoriteAction {
    case ota
    case permissions
    case url(String)
}

enum DateText {
    static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func greeting(_ date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<11: return "早上好"
        case 11..<13: return "中午好"
        case 13..<18: return "下午好"
        default: return "晚上好"
        }
    }
}
