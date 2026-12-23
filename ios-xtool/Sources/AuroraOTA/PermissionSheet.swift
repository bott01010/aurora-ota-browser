import SwiftUI

struct PermissionInfo: Identifiable {
    var id: String { title }
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
}

struct PermissionSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let items: [PermissionInfo] = [
        PermissionInfo(
            symbol: "wifi.router.fill",
            tint: Color(red: 0.16, green: 0.55, blue: 0.98),
            title: "本地网络",
            detail: "向局域网地址（192.168.x.x / 10.x.x.x / .local）发起 HTTP、HTTPS 请求，用于探测设备和上传固件；首次访问时系统会弹窗请求本地网络权限，请选择「允许」。"
        ),
        PermissionInfo(
            symbol: "dot.radiowaves.left.and.right",
            tint: Color(red: 0.05, green: 0.62, blue: 0.68),
            title: "蓝牙（BLE）",
            detail: "通过原生 CoreBluetooth 为网页提供 Web Bluetooth 桥：网页调用 navigator.bluetooth 时会弹出应用内设备选择器，GATT 读写与通知由本应用转发；也可在内置「固件 OTA 控制台 → 蓝牙 OTA」写入固件。"
        ),
        PermissionInfo(
            symbol: "camera.fill",
            tint: Color(red: 0.45, green: 0.35, blue: 0.92),
            title: "相机与麦克风",
            detail: "网页调用 getUserMedia 请求摄像头或麦克风时自动允许（需系统已授权本应用），可用于扫码配网等场景。"
        ),
        PermissionInfo(
            symbol: "lock.shield.fill",
            tint: Color(red: 0.18, green: 0.7, blue: 0.36),
            title: "自签 HTTPS 证书",
            detail: "局域网设备的自签名 HTTPS 证书会被自动接受，网页浏览与 OTA 上传都不会因证书不受信任而中断。"
        ),
        PermissionInfo(
            symbol: "folder.fill",
            tint: Color(red: 0.96, green: 0.55, blue: 0.2),
            title: "文件访问",
            detail: "通过系统文件选择器读取你手动选择的 .bin / .fw 固件，只读取所选文件，不会浏览其他内容。"
        ),
        PermissionInfo(
            symbol: "square.on.square",
            tint: Color(red: 0.42, green: 0.35, blue: 0.8),
            title: "多标签与持久会话",
            detail: "每个标签页独立保留前进后退历史，Cookie 与登录状态持久保存在本机。"
        )
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraTheme.wallpaper.ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        header
                        ForEach(items) { item in
                            PermissionRow(info: item)
                        }
                        disclaimer
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("权限与能力说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }

    private var header: some View {
        GlassBox {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.29, green: 0.89, blue: 0.48), Color(red: 0.04, green: 0.65, blue: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 40, height: 40)
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("已为 OTA 场景放行 6 类能力")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AuroraTheme.ink)
                    Text("与桌面版一致的自动放行思路，按 iOS 的系统能力重新落地")
                        .font(.system(size: 11.5))
                        .foregroundColor(AuroraTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var disclaimer: some View {
        Text("说明：为方便固件升级，本应用默认接受自签证书并自动允许相机/麦克风请求，请勿用于登录陌生或不可信网站。受 iOS 系统限制，网页的 Web Serial / WebUSB / WebHID 不可用；Web Bluetooth 由本应用内置的原生桥提供（可连接 BLE 设备并读写 GATT 特征）。")
            .font(.system(size: 11.5))
            .foregroundColor(AuroraTheme.ink2.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }
}

struct PermissionRow: View {
    let info: PermissionInfo

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(info.tint)
                    .frame(width: 36, height: 36)
                Image(systemName: info.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(info.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AuroraTheme.ink)
                Text(info.detail)
                    .font(.system(size: 12))
                    .foregroundColor(AuroraTheme.ink2)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .glassCard(radius: 16, padding: 12)
    }
}
