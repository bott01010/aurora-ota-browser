import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct OTAPanelView: View {
    @EnvironmentObject private var browser: BrowserController
    @Environment(\.dismiss) private var dismiss
    @StateObject private var uploader = OTAUploader()
    @StateObject private var ble = BLEManager()

    @State private var segment = 0
    @State private var baseURL = "http://192.168.4.1"
    @State private var mode = "raw"
    @State private var firmware: FirmwareFile?
    @State private var probeText = ""
    @State private var probeKind: ProbeKind = .idle
    @State private var wifiLogs: [String] = []
    @State private var uploading = false

    // BLE 参数
    @State private var serviceUUIDText = ""
    @State private var characteristicUUIDText = ""
    @State private var chunkSize = 180
    @State private var intervalMs: Double = 8

    private let chunkOptions = [20, 100, 180, 244]
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    enum ProbeKind {
        case idle
        case pending
        case ok
        case fail
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraTheme.wallpaper.ignoresSafeArea()
                VStack(spacing: 10) {
                    Picker("升级方式", selection: $segment) {
                        Text("Wi-Fi 升级").tag(0)
                        Text("蓝牙 OTA").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            if segment == 0 {
                                wifiSection
                            } else {
                                bleSection
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 28)
                    }
                }
                .padding(.top, 8)
            }
            .navigationTitle("固件 OTA 控制台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .onChange(of: segment) { value in
                if value == 1 {
                    ble.prepare()
                }
            }
        }
    }

    // MARK: - Wi-Fi 升级

    @ViewBuilder
    private var wifiSection: some View {
        wifiDeviceBox
        firmwareBox
        wifiModeBox
        wifiUploadBox
    }

    private var wifiDeviceBox: some View {
        GlassBox {
            Text("设备地址")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(red: 0.23, green: 0.2, blue: 0.33))
            Text("填入设备的局域网地址，检测会请求 <地址>/api/info，升级会上传到 <地址>/update")
                .font(.system(size: 11.5))
                .foregroundColor(AuroraTheme.ink3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                TextField("http://192.168.4.1", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
                    .font(.system(size: 13.5, design: .monospaced))
                    .padding(.horizontal, 10)
                    .frame(height: 42)
                    .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.1), lineWidth: 0.8))
                PillButton(title: "检测设备") {
                    probeDevice()
                }
            }
            if probeKind != .idle {
                Text(probeText)
                    .font(.system(size: 12))
                    .foregroundColor(probeColor)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(probeColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Button {
                dismiss()
                browser.openInActiveTab(baseURL)
            } label: {
                Text("用浏览器打开设备页面 →")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AuroraTheme.blue)
            }
            .buttonStyle(.plain)
        }
    }

    private var probeColor: Color {
        switch probeKind {
        case .ok: return Color(red: 0.1, green: 0.55, blue: 0.25)
        case .fail: return Color(red: 0.8, green: 0.2, blue: 0.15)
        default: return AuroraTheme.blue
        }
    }

    private var wifiModeBox: some View {
        GlassBox {
            Text("上传方式")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(red: 0.23, green: 0.2, blue: 0.33))
            Picker("上传方式", selection: $mode) {
                Text("POST 原始二进制").tag("raw")
                Text("POST 表单 firmware").tag("form")
            }
            .pickerStyle(.segmented)
            Text(mode == "raw"
                 ? "请求体为固件原始字节，适合 ESP32 Update / ArduinoOTA 等接口"
                 : "multipart/form-data，文件字段名 firmware，适合表单式上传接口")
                .font(.system(size: 11.5))
                .foregroundColor(AuroraTheme.ink3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var wifiUploadBox: some View {
        GlassBox {
            HStack {
                Text(uploading ? "正在上传…" : "上传进度")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AuroraTheme.ink2)
                Spacer()
                Text("\(Int((uploader.progress * 100).rounded()))%")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(AuroraTheme.ink)
                    .monospacedDigit()
            }
            ProgressView(value: min(max(uploader.progress, 0), 1))
                .tint(AuroraTheme.blue)
            if uploading {
                Button {
                    appendWifiLog("用户点击取消升级")
                    uploader.cancel()
                } label: {
                    Text("取消升级")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.red)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.red.opacity(0.25), lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
            } else {
                PillButton(title: "开始升级", systemImage: "arrow.up.circle.fill", prominent: true) {
                    startUpload()
                }
            }
            LogBox(lines: wifiLogs)
        }
    }

    // MARK: - 固件选择（两个模式共用）

    private var firmwareBox: some View {
        GlassBox {
            Text("固件文件")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(red: 0.23, green: 0.2, blue: 0.33))
            Text("支持 .bin / .fw / .hex / .img 等任意文件，单个最大 64MB")
                .font(.system(size: 11.5))
                .foregroundColor(AuroraTheme.ink3)
            Button {
                pickFirmwareFile()
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AuroraTheme.blue.opacity(0.12))
                            .frame(width: 36, height: 36)
                        Image(systemName: "arrow.up.doc.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(AuroraTheme.blue)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(firmware?.name ?? "点击选择固件文件")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(AuroraTheme.ink)
                            .lineLimit(1)
                        Text(firmware.map { "\($0.sizeText) · 已就绪" } ?? "看不到固件时点左上角「浏览」→「我的 iPhone」→「Aurora OTA」")
                            .font(.system(size: 11.5))
                            .foregroundColor(AuroraTheme.ink3)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(11)
                .background(Color.white.opacity(firmware == nil ? 0.55 : 0.9), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(AuroraTheme.blue.opacity(firmware == nil ? 0.25 : 0.55), style: StrokeStyle(lineWidth: 1.2, dash: firmwareDash))
                )
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Button {
                    generateTestFirmware()
                } label: {
                    Text("生成 1.5MB 测试固件")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(AuroraTheme.blue)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                if firmware != nil {
                    Button {
                        firmware = nil
                    } label: {
                        Text("清除")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(AuroraTheme.ink2)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var firmwareDash: [CGFloat] {
        firmware == nil ? [5, 4] : []
    }

    // MARK: - 蓝牙 OTA

    @ViewBuilder
    private var bleSection: some View {
        bleScanBox
        bleConfigBox
        firmwareBox
        bleFlashBox
    }

    private var bleScanBox: some View {
        GlassBox {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("原生 CoreBluetooth")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AuroraTheme.ink)
                    Text("iOS 网页内核不提供 Web Bluetooth，这里用原生 BLE 完成扫描、连接与固件写入")
                        .font(.system(size: 11.5))
                        .foregroundColor(AuroraTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(bleStateText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(bleStateColor)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(bleStateColor.opacity(0.12), in: Capsule())
            }
            HStack(spacing: 8) {
                PillButton(
                    title: ble.scanning ? "停止扫描" : "扫描蓝牙设备",
                    systemImage: ble.scanning ? "stop.fill" : "dot.radiowaves.left.and.right",
                    prominent: true
                ) {
                    if ble.scanning {
                        ble.stopScan()
                    } else {
                        ble.configure(serviceText: serviceUUIDText, characteristicText: characteristicUUIDText)
                        ble.startScan()
                    }
                }
                if ble.isConnected {
                    PillButton(title: "断开") {
                        ble.disconnect()
                    }
                }
            }
            if ble.scanning || !ble.devices.isEmpty {
                deviceList
            }
            if let name = ble.connectedName {
                HStack(spacing: 7) {
                    Circle()
                        .fill(AuroraTheme.green)
                        .frame(width: 8, height: 8)
                    Text("已连接：\(name)")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(AuroraTheme.ink)
                        .lineLimit(1)
                }
            } else if ble.connectedID != nil {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在建立连接…")
                        .font(.system(size: 12.5))
                        .foregroundColor(AuroraTheme.ink2)
                }
            }
        }
    }

    private var deviceList: some View {
        VStack(spacing: 6) {
            ForEach(ble.devices) { device in
                Button {
                    ble.connect(device)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "wave.3.right.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(AuroraTheme.blue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(AuroraTheme.ink)
                                .lineLimit(1)
                            Text(device.id.uuidString)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(AuroraTheme.ink3)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text("\(device.rssi) dBm")
                            .font(.system(size: 11.5))
                            .foregroundColor(AuroraTheme.ink2)
                            .monospacedDigit()
                        if ble.connectedID == device.id {
                            Image(systemName: ble.isConnected ? "checkmark.circle.fill" : "circle.dotted")
                                .foregroundColor(ble.isConnected ? AuroraTheme.green : AuroraTheme.ink3)
                        }
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.black.opacity(0.06), lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
            }
            if ble.scanning && ble.devices.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在扫描附近的 BLE 设备…")
                        .font(.system(size: 12))
                        .foregroundColor(AuroraTheme.ink2)
                }
                .padding(.vertical, 8)
            }
        }
    }

    private var bleStateText: String {
        switch ble.bluetoothState {
        case .poweredOn: return "蓝牙已就绪"
        case .poweredOff: return "蓝牙未开启"
        case .unauthorized: return "未授权蓝牙"
        case .unsupported: return "设备不支持 BLE"
        case .resetting: return "重置中"
        default: return "初始化中"
        }
    }

    private var bleStateColor: Color {
        switch ble.bluetoothState {
        case .poweredOn: return AuroraTheme.green
        case .unauthorized, .unsupported: return Color.red
        default: return Color.orange
        }
    }

    private var bleConfigBox: some View {
        GlassBox {
            Text("目标 UUID（可选）")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(red: 0.23, green: 0.2, blue: 0.33))
            Text("留空时自动选择第一个可写入特征；不同固件的 OTA 服务 UUID 不同，请按设备协议填写，修改后需重新扫描连接")
                .font(.system(size: 11.5))
                .foregroundColor(AuroraTheme.ink3)
                .fixedSize(horizontal: false, vertical: true)
            uuidField(title: "服务 UUID（如 FFE0）", text: $serviceUUIDText)
            uuidField(title: "写入特征 UUID（如 FFE1）", text: $characteristicUUIDText)

            HStack(spacing: 8) {
                Text("每包字节")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AuroraTheme.ink2)
                Spacer(minLength: 0)
                Picker("每包字节", selection: $chunkSize) {
                    ForEach(chunkOptions, id: \.self) { value in
                        Text("\(value) B").tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 196)
            }
            HStack(spacing: 8) {
                Text("包间隔 \(Int(intervalMs)) ms")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AuroraTheme.ink2)
                    .monospacedDigit()
                Slider(value: $intervalMs, in: 0...60, step: 2)
            }
        }
    }

    private func uuidField(title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled(true)
            .font(.system(size: 13, design: .monospaced))
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.black.opacity(0.1), lineWidth: 0.8)
            )
    }

    private var bleFlashBox: some View {
        GlassBox {
            HStack {
                Text(ble.flashing ? "正在烧录…" : "烧录进度")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AuroraTheme.ink2)
                Spacer()
                Text("\(Int((ble.firmwareProgress * 100).rounded()))%")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(AuroraTheme.ink)
                    .monospacedDigit()
            }
            ProgressView(value: min(max(ble.firmwareProgress, 0), 1))
                .tint(AuroraTheme.blue)
            if ble.flashing {
                Button {
                    ble.stopFlash()
                } label: {
                    Text("停止烧录")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.red)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.red.opacity(0.25), lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
            } else {
                PillButton(title: "开始 BLE 烧录", systemImage: "bolt.fill", prominent: true) {
                    startBLEFlash()
                }
                .opacity(ble.isConnected && firmware != nil ? 1 : 0.5)
                .disabled(!ble.isConnected || firmware == nil)
            }
            LogBox(lines: ble.logLines)
            Text("提示：BLE OTA 的服务/特征 UUID、分包大小与校验流程由设备固件决定，本页提供通用的「扫描 → 连接 → 按包写入」流程；写入完成后请按设备要求复位。")
                .font(.system(size: 11.5))
                .foregroundColor(AuroraTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 操作

    private func appendWifiLog(_ text: String) {
        wifiLogs.append("\(timeFormatter.string(from: Date()))  \(text)")
        if wifiLogs.count > 300 {
            wifiLogs.removeFirst(wifiLogs.count - 300)
        }
    }

    private func probeDevice() {
        let target = OTAHTTP.normalizedBase(baseURL)
        probeKind = .pending
        probeText = "正在请求 \(target)/api/info …"
        appendWifiLog("检测设备 \(target)/api/info")
        OTAHTTP.probe(base: baseURL) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let outcome):
                    let ok = (200..<300).contains(outcome.status)
                    probeKind = ok ? .ok : .fail
                    probeText = "HTTP \(outcome.status) · \(outcome.durationMs)ms\n\(outcome.body)"
                    appendWifiLog("探测完成 HTTP \(outcome.status)（\(outcome.durationMs)ms）")
                case .failure(let error):
                    probeKind = .fail
                    probeText = "连接失败：\(error.localizedDescription)"
                    appendWifiLog("探测失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func startUpload() {
        guard !uploading else { return }
        guard let firmware else {
            appendWifiLog("请先选择固件文件")
            return
        }
        guard let url = OTAHTTP.join(baseURL, "/update") else {
            appendWifiLog("升级地址无效：\(baseURL)")
            return
        }
        uploading = true
        appendWifiLog("开始升级 → \(url.absoluteString)（\(firmware.sizeText)，方式 \(mode)）")
        uploader.start(url: url, firmware: firmware.data, filename: firmware.name, mode: mode, field: "firmware") { outcome in
            DispatchQueue.main.async {
                uploading = false
                if outcome.ok {
                    appendWifiLog("升级成功：HTTP \(outcome.status) \(String(outcome.body.prefix(160)))")
                } else {
                    appendWifiLog("升级失败：\(outcome.error ?? "未知错误") \(String(outcome.body.prefix(160)))")
                }
            }
        }
    }

    private func startBLEFlash() {
        guard let firmware else {
            ble.log("请先选择固件文件")
            return
        }
        ble.flash(firmware: firmware.data, chunkSize: chunkSize, intervalMs: Int(intervalMs))
    }

    private func generateTestFirmware() {
        let total = 1_572_864
        var bytes = [UInt8](repeating: 0, count: total)
        for index in 0..<total {
            bytes[index] = UInt8(truncatingIfNeeded: index &* 31 &+ 7)
        }
        firmware = FirmwareFile(name: "test-firmware-1.5mb.bin", data: Data(bytes))
        appendWifiLog("已生成测试固件 test-firmware-1.5mb.bin（1.50 MB）")
    }

    // MARK: - 固件选择（UIKit 文档选择器）

    private func pickFirmwareFile() {
        // [.item] 放行任意扩展名（.bin/.fw/.hex/.img 及未知类型都能选）；asCopy 复制到 App 沙盒，读取不依赖安全作用域
        FirmwarePicker.present(contentTypes: [.item]) { url in
            guard let url else { return }
            DispatchQueue.main.async {
                handlePickedFile(url)
            }
        }
    }

    private func handlePickedFile(_ url: URL) {
        if url.hasDirectoryPath {
            appendWifiLog("所选是文件夹，请选择固件文件本身：\(url.lastPathComponent)")
            return
        }
        do {
            let data = try Data(contentsOf: url)
            if data.isEmpty {
                appendWifiLog("固件内容为空：\(url.lastPathComponent)")
                return
            }
            if data.count > 64 * 1024 * 1024 {
                appendWifiLog("固件超过 64MB 限制：\(url.lastPathComponent)")
                return
            }
            firmware = FirmwareFile(name: url.lastPathComponent, data: data)
            appendWifiLog("已选择固件 \(url.lastPathComponent)（\(OTAFormat.bytes(data.count))）")
        } catch {
            appendWifiLog("读取固件失败：\(error.localizedDescription)")
        }
    }
}

/// 以 UIKit 方式直接呈现系统文档选择器：不受 SwiftUI fileImporter 在 Sheet 内的呈现限制影响，
/// 选择后把文件副本交给回调（asCopy: true，副本位于 App 沙盒内）。
final class FirmwarePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = FirmwarePicker()
    private var onPick: ((URL?) -> Void)?

    static func present(contentTypes: [UTType], onPick: @escaping (URL?) -> Void) {
        shared.start(contentTypes: contentTypes, onPick: onPick)
    }

    private func start(contentTypes: [UTType], onPick: @escaping (URL?) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let windows = scene?.windows ?? []
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first,
              var top = window.rootViewController else {
            onPick(nil)
            return
        }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        self.onPick = onPick
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        top.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let callback = onPick
        onPick = nil
        controller.dismiss(animated: true) {
            callback?(urls.first)
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let callback = onPick
        onPick = nil
        controller.dismiss(animated: true) {
            callback?(nil)
        }
    }
}
