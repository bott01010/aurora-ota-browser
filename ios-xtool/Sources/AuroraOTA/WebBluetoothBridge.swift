import Foundation
import CoreBluetooth
import UIKit
import WebKit

/// 把网页的 Web Bluetooth（`navigator.bluetooth`）桥接到原生 CoreBluetooth。
///
/// WKWebView 不提供 Web Bluetooth，所有 iOS 浏览器内核（WebKit）都一样。这里用
/// `WebBluetoothShim` 在页面里补齐 JS API，再把 requestDevice / GATT 操作转给本类，
/// 由 CoreBluetooth 真正扫描、连接和收发数据。支持：
/// - requestDevice（Chrome 风格选择卡片：扫描 4 秒实时刷新列表，按 filters 过滤，可切换显示全部设备、重新扫描）
/// - gatt.connect / disconnect、gattserverdisconnected 事件
/// - getPrimaryService(s) / getCharacteristic(s) / read / write(With|Without)Response
/// - startNotifications / stopNotifications 与 characteristicvaluechanged 事件
///
/// 不实现 requestLEScan（网页因此走选择器路径），也不实现非标准特性。
final class WebBluetoothBridge: NSObject, WKScriptMessageHandler, CBCentralManagerDelegate, CBPeripheralDelegate {

    static let shared = WebBluetoothBridge()
    static let handlerName = "auroraBLE"
    /// 打开选择器前的扫描时长
    static let scanDuration: TimeInterval = 4.0

    // MARK: - 错误

    private struct BridgeError: Error {
        let name: String
        let message: String

        static func notFound(_ message: String) -> BridgeError {
            BridgeError(name: "NotFoundError", message: message)
        }

        static func network(_ message: String) -> BridgeError {
            BridgeError(name: "NetworkError", message: message)
        }

        static func notSupported(_ message: String) -> BridgeError {
            BridgeError(name: "NotSupportedError", message: message)
        }
    }

    // MARK: - 状态

    private var central: CBCentralManager?
    private var webViews = NSHashTable<WKWebView>.weakObjects()

    private var stateWaiters: [(BridgeError?) -> Void] = []
    private var stateWaitTimer: DispatchWorkItem?

    /// deviceId(CBPeripheral.identifier.uuidString) -> 设备
    private var peripherals: [String: CBPeripheral] = [:]
    private var deviceNames: [String: String] = [:]
    private var connectedIDs: Set<String> = []
    private var connectingWaiters: [String: [(BridgeError?) -> Void]] = [:]

    /// 每个设备的 GATT 缓存（连接时清空）
    private var servicesByDevice: [String: [String: CBService]] = [:]
    private var charsByDevice: [String: [String: CBCharacteristic]] = [:]
    private var servicesDiscovered: Set<String> = []
    private var charsDiscovered: [String: Set<String>] = [:]
    private var serviceDiscoverWaiters: [String: [(BridgeError?) -> Void]] = [:]
    private var charDiscoverWaiters: [String: [(BridgeError?) -> Void]] = [:]

    private var readWaiters: [String: [(Result<Data, BridgeError>) -> Void]] = [:]
    private var notifyWaiters: [String: [(BridgeError?) -> Void]] = [:]

    private struct WriteTask {
        let data: Data
        let characteristic: CBCharacteristic
        let withResponse: Bool
        let complete: (BridgeError?) -> Void
    }

    private var writeQueues: [String: [WriteTask]] = [:]
    private var writeBusy: Set<String> = []
    private var noResponseWaitSince: [String: Date] = [:]
    private var noResponseRetryScheduled: Set<String> = []

    // MARK: - 选择器状态

    private struct DiscoveredDevice {
        let peripheral: CBPeripheral
        var name: String
        var rssi: Int
        var services: [String]
        var lastSeen: Date
    }

    private struct DeviceFilter {
        let name: String?
        let namePrefix: String?
        let services: [String]
    }

    private struct PickerRequest {
        let webView: WKWebView?
        let siteKey: String
        let filters: [DeviceFilter]
        let acceptAll: Bool
        var showAll: Bool
        var remember: Bool
        let complete: (Result<(id: String, name: String), BridgeError>) -> Void
    }

    /// UserDefaults 中按网站记录「已允许后台连接」设备的键
    private static let allowedStoreKey = "aurora.ble.allowedDevices"

    private var discovered: [UUID: DiscoveredDevice] = [:]
    private var pickerRequest: PickerRequest?
    private var pickerController: BluetoothPickerViewController?
    private var pickerScanning = false
    private var pickerRefreshScheduled = false
    private var scanFinishWorkItem: DispatchWorkItem?

    // MARK: - 装配

    /// 在 WKWebView 初始化前调用。对基础配置及其 copy() 副本都安全：
    /// 若副本共享了同一个 userContentController（已含注入脚本），直接跳过，避免重复注册 handler。
    func attach(to configuration: WKWebViewConfiguration) {
        let controller = configuration.userContentController
        if controller.userScripts.contains(where: { $0.source.contains("Aurora Web Bluetooth shim") }) {
            return
        }
        controller.add(self, name: Self.handlerName)
        let script = WKUserScript(
            source: WebBluetoothShim.source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(script)
    }

    private func ensureCentral() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    private func stateError(_ state: CBManagerState) -> BridgeError? {
        switch state {
        case .poweredOff:
            return BridgeError(name: "NetworkError", message: "系统蓝牙未开启，请先打开蓝牙后重试")
        case .unauthorized:
            return BridgeError(name: "NotAllowedError", message: "未获得蓝牙权限：请在系统设置中允许本 App 使用蓝牙后重试")
        case .unsupported:
            return BridgeError(name: "NotSupportedError", message: "当前设备不支持蓝牙")
        default:
            return nil
        }
    }

    /// 首次授权弹窗显示期间（以及授权刚通过、状态尚未刷新时），系统可能先报 unauthorized，不能立刻当失败处理。
    private func isAuthorizationPending(_ state: CBManagerState) -> Bool {
        guard state == .unauthorized else { return false }
        let authorization = CBManager.authorization
        return authorization == .notDetermined || authorization == .allowedAlways
    }

    /// 等蓝牙可用：权限弹窗未决时继续等；明确关闭/拒绝/不支持才失败。
    private func whenPoweredOn(timeout: TimeInterval = 20, _ completion: @escaping (BridgeError?) -> Void) {
        ensureCentral()
        guard let central else {
            completion(BridgeError(name: "NetworkError", message: "蓝牙初始化失败"))
            return
        }
        if central.state == .poweredOn {
            completion(nil)
            return
        }
        if isAuthorizationPending(central.state) {
            waitForPowerOn(timeout: timeout, completion)
            return
        }
        if let error = stateError(central.state) {
            completion(error)
            return
        }
        waitForPowerOn(timeout: timeout, completion)
    }

    private func waitForPowerOn(timeout: TimeInterval, _ completion: @escaping (BridgeError?) -> Void) {
        stateWaiters.append(completion)
        guard stateWaitTimer == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stateWaitTimer = nil
            let waiters = self.stateWaiters
            self.stateWaiters = []
            let error = BridgeError(name: "NotAllowedError", message: "等待蓝牙授权超时：请在系统设置中允许本 App 使用蓝牙后重试")
            waiters.forEach { $0(error) }
        }
        stateWaitTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)
    }

    // MARK: - 与网页通信

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName, let body = message.body as? [String: Any] else { return }
        let webView = message.webView
        if let webView { webViews.add(webView) }
        guard let action = body["action"] as? String, let id = body["id"] else { return }
        let siteKey = Self.siteKey(message.frameInfo.securityOrigin, fallback: webView?.url)

        switch action {
        case "availability":
            ensureCentral()
            reply(webView, id: id, result: ["available": central?.state == .poweredOn])
        case "getDevices":
            reply(webView, id: id, result: ["devices": allowedDevices(siteKey: siteKey)])
        case "requestDevice":
            handleRequestDevice(id: id, webView: webView, body: body, siteKey: siteKey)
        case "connect":
            handleConnect(id: id, webView: webView, body: body)
        case "disconnect":
            handleDisconnect(id: id, webView: webView, body: body)
        case "getPrimaryService":
            handleGetPrimaryService(id: id, webView: webView, body: body)
        case "getPrimaryServices":
            handleGetPrimaryServices(id: id, webView: webView, body: body)
        case "getCharacteristic":
            handleGetCharacteristic(id: id, webView: webView, body: body)
        case "getCharacteristics":
            handleGetCharacteristics(id: id, webView: webView, body: body)
        case "read":
            handleRead(id: id, webView: webView, body: body)
        case "write":
            handleWrite(id: id, webView: webView, body: body)
        case "setNotify":
            handleSetNotify(id: id, webView: webView, body: body)
        default:
            reply(webView, id: id, failure: .notSupported("不支持的操作：\(action)"))
        }
    }

    private func reply(_ webView: WKWebView?, id: Any, result: Any) {
        send(["id": id, "ok": true, "result": result], to: webView)
    }

    private func reply(_ webView: WKWebView?, id: Any, failure: BridgeError) {
        send(["id": id, "ok": false, "error": ["name": failure.name, "message": failure.message]], to: webView)
    }

    private func send(_ payload: [String: Any], to webView: WKWebView?) {
        guard let webView, JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              var json = String(data: data, encoding: .utf8) else { return }
        json = json.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        let js = "window.__auroraBLE && window.__auroraBLE._receive(\(json));"
        let work = { webView.evaluateJavaScript(js, completionHandler: nil) }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func broadcast(_ payload: [String: Any]) {
        for webView in webViews.allObjects {
            send(payload, to: webView)
        }
    }

    // MARK: - UUID / 属性工具

    /// 把 16 位、32 位或 128 位 UUID 统一成小写 128 位格式，便于与网页端比较。
    static func canonicalUUID(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("0x") { s.removeFirst(2) }
        if s.count == 4 {
            return "0000\(s)-0000-1000-8000-00805f9b34fb"
        }
        if s.count == 8 {
            return "\(s)-0000-1000-8000-00805f9b34fb"
        }
        if s.count == 32 && !s.contains("-") {
            let c = Array(s)
            return [
                String(c[0..<8]),
                String(c[8..<12]),
                String(c[12..<16]),
                String(c[16..<20]),
                String(c[20..<32]),
            ].joined(separator: "-")
        }
        return s
    }

    private func propertiesDict(_ properties: CBCharacteristicProperties) -> [String: Bool] {
        [
            "broadcast": properties.contains(.broadcast),
            "read": properties.contains(.read),
            "writeWithoutResponse": properties.contains(.writeWithoutResponse),
            "write": properties.contains(.write),
            "notify": properties.contains(.notify),
            "indicate": properties.contains(.indicate),
            "authenticatedSignedWrites": properties.contains(.authenticatedSignedWrites),
            "reliableWrite": false,
            "writableAuxiliaries": false,
        ]
    }

    private func characteristicInfo(_ characteristic: CBCharacteristic) -> [String: Any] {
        [
            "uuid": Self.canonicalUUID(characteristic.uuid.uuidString),
            "properties": propertiesDict(characteristic.properties),
        ]
    }

    private func characteristicKey(deviceId: String, service: String, characteristic: String) -> String {
        "\(deviceId)|\(service)|\(characteristic)"
    }

    private func charDiscoverKey(_ deviceId: String, _ service: String) -> String {
        "\(deviceId)|\(service)"
    }

    // MARK: - requestDevice（Chrome 风格原生选择器）

    /// 站点标识（按来源分别记住已允许的蓝牙设备）
    static func siteKey(_ origin: WKSecurityOrigin, fallback: URL?) -> String {
        if !origin.host.isEmpty {
            return "\(origin.`protocol`)://\(origin.host):\(origin.port)"
        }
        if let fallback, let host = fallback.host, !host.isEmpty {
            return "\(fallback.scheme ?? "https")://\(host):\(fallback.port ?? 0)"
        }
        return "app://local"
    }

    private func handleRequestDevice(id: Any, webView: WKWebView?, body: [String: Any], siteKey: String) {
        if pickerRequest != nil {
            reply(webView, id: id, failure: BridgeError(name: "InvalidStateError", message: "已有正在进行的蓝牙设备选择，请先完成或取消"))
            return
        }
        let acceptAll = (body["acceptAllDevices"] as? Bool) ?? false
        var filters: [DeviceFilter] = []
        if let rawFilters = body["filters"] as? [[String: Any]] {
            for raw in rawFilters {
                let services = (raw["services"] as? [String] ?? [])
                    .map(Self.canonicalUUID)
                    .filter { !$0.isEmpty }
                let filter = DeviceFilter(
                    name: raw["name"] as? String,
                    namePrefix: raw["namePrefix"] as? String,
                    services: services
                )
                if filter.name != nil || filter.namePrefix != nil || !filter.services.isEmpty {
                    filters.append(filter)
                }
            }
        }
        if !acceptAll && filters.isEmpty {
            reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "requestDevice 需要 filters 或 acceptAllDevices"))
            return
        }

        whenPoweredOn { [weak self] error in
            guard let self else { return }
            if let error {
                self.reply(webView, id: id, failure: error)
                return
            }
            self.pickerRequest = PickerRequest(
                webView: webView,
                siteKey: siteKey,
                filters: filters,
                acceptAll: acceptAll,
                showAll: acceptAll,
                remember: true,
                complete: { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success(let info):
                        self.reply(webView, id: id, result: ["id": info.id, "name": info.name])
                    case .failure(let err):
                        self.reply(webView, id: id, failure: err)
                    }
                }
            )
            self.presentPickerIfNeeded()
            self.beginScanForPicker()
        }
    }

    /// 首次弹出选择卡片；之后的刷新只更新内容，不重建弹窗
    private func presentPickerIfNeeded() {
        guard pickerRequest != nil, pickerController == nil else { return }
        guard let host = topViewController() else {
            finishPicker(.failure(BridgeError(name: "UnknownError", message: "无法显示蓝牙设备选择器")))
            return
        }
        let controller = BluetoothPickerViewController()
        controller.modalPresentationStyle = .overFullScreen
        controller.modalTransitionStyle = .crossDissolve
        controller.onSelect = { [weak self] deviceId in
            self?.pickDiscovered(id: deviceId)
        }
        controller.onCancel = { [weak self] in
            self?.finishPicker(.failure(BridgeError(name: "AbortError", message: "已取消选择蓝牙设备")))
        }
        controller.onRescan = { [weak self] in
            self?.rescanForPicker()
        }
        controller.onToggleAll = { [weak self] in
            self?.toggleShowAllForPicker()
        }
        controller.onRememberChanged = { [weak self] remember in
            self?.pickerRequest?.remember = remember
        }
        pickerController = controller
        host.present(controller, animated: false)
    }

    private func beginScanForPicker() {
        guard pickerRequest != nil, let central else { return }
        discovered.removeAll()
        stopPickerScan()
        pickerScanning = true
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        let item = DispatchWorkItem { [weak self] in
            self?.finishScanForPicker()
        }
        scanFinishWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.scanDuration, execute: item)
        presentPickerIfNeeded()
        refreshPickerUI()
    }

    private func stopPickerScan() {
        pickerScanning = false
        scanFinishWorkItem?.cancel()
        scanFinishWorkItem = nil
        central?.stopScan()
    }

    private func finishPicker(_ result: Result<(id: String, name: String), BridgeError>) {
        guard let request = pickerRequest else { return }
        pickerRequest = nil
        pickerRefreshScheduled = false
        stopPickerScan()
        if let controller = pickerController {
            pickerController = nil
            controller.onSelect = nil
            controller.onCancel = nil
            controller.onRescan = nil
            controller.onToggleAll = nil
            controller.onRememberChanged = nil
            controller.dismissFromBridge()
        }
        request.complete(result)
    }

    private func finishScanForPicker() {
        guard pickerRequest != nil else { return }
        stopPickerScan()
        refreshPickerUI()
    }

    /// 重新扫描：卡片保持显示，回到扫描中并清空旧结果
    private func rescanForPicker() {
        guard pickerRequest != nil else { return }
        beginScanForPicker()
    }

    /// 在「只看匹配设备」与「显示全部设备」之间切换
    private func toggleShowAllForPicker() {
        guard pickerRequest != nil else { return }
        pickerRequest?.showAll.toggle()
        refreshPickerUI()
    }

    private func schedulePickerRefresh() {
        guard pickerRequest != nil, !pickerRefreshScheduled else { return }
        pickerRefreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.pickerRefreshScheduled = false
            self.refreshPickerUI()
        }
    }

    /// 把当前扫描结果推给选择卡片（扫描过程中实时刷新列表）
    private func refreshPickerUI() {
        guard let request = pickerRequest, let controller = pickerController else { return }
        let now = Date()
        let named = discovered.values
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && now.timeIntervalSince($0.lastSeen) < 30 }
            .sorted { $0.rssi > $1.rssi }
        let matched = named.filter {
            matchesFilters(name: $0.name, services: $0.services, filters: request.filters, acceptAll: request.acceptAll)
        }
        let list = request.showAll ? named : matched
        let rows = list.prefix(20).map { device -> BluetoothPickerModel.Row in
            let deviceId = device.peripheral.identifier.uuidString
            return BluetoothPickerModel.Row(id: deviceId, name: device.name, detail: deviceId)
        }
        controller.update(
            BluetoothPickerModel(
                scanning: pickerScanning,
                rows: Array(rows),
                showAll: request.showAll,
                namedCount: named.count,
                matchedCount: matched.count,
                remember: request.remember
            )
        )
    }

    private func matchesFilters(name: String, services: [String], filters: [DeviceFilter], acceptAll: Bool) -> Bool {
        if acceptAll { return true }
        let upper = name.uppercased()
        for filter in filters {
            if let exact = filter.name, name == exact { return true }
            if let prefix = filter.namePrefix, !prefix.isEmpty, upper.hasPrefix(prefix.uppercased()) { return true }
            if !filter.services.isEmpty, filter.services.contains(where: { services.contains($0) }) { return true }
        }
        return false
    }

    private func pickDiscovered(id: String) {
        guard let request = pickerRequest else { return }
        guard let uuid = UUID(uuidString: id), let device = discovered[uuid] else {
            finishPicker(.failure(BridgeError(name: "NotFoundError", message: "所选蓝牙设备已不可用，请重新扫描")))
            return
        }
        storeAllowedDevice(siteKey: request.siteKey, id: id, name: device.name, remember: request.remember)
        selectDiscovered(device.peripheral, name: device.name)
    }

    private func selectDiscovered(_ peripheral: CBPeripheral, name: String) {
        let deviceId = peripheral.identifier.uuidString
        peripherals[deviceId] = peripheral
        deviceNames[deviceId] = name
        finishPicker(.success((id: deviceId, name: name)))
    }

    // MARK: - 站点允许设备（底部绿色开关）

    private func allowedDevices(siteKey: String) -> [[String: String]] {
        let all = UserDefaults.standard.dictionary(forKey: Self.allowedStoreKey) ?? [:]
        guard let raw = all[siteKey] as? [[String: Any]] else { return [] }
        return raw.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return ["id": id, "name": (item["name"] as? String) ?? ""]
        }
    }

    private func storeAllowedDevice(siteKey: String, id: String, name: String, remember: Bool) {
        var all = UserDefaults.standard.dictionary(forKey: Self.allowedStoreKey) ?? [:]
        var list = allowedDevices(siteKey: siteKey)
        list.removeAll { $0["id"] == id }
        if remember {
            list.insert(["id": id, "name": name], at: 0)
            if list.count > 8 {
                list = Array(list.prefix(8))
            }
        }
        all[siteKey] = list
        UserDefaults.standard.set(all, forKey: Self.allowedStoreKey)
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        if let navigation = top as? UINavigationController {
            top = navigation.visibleViewController ?? navigation
        }
        if let tab = top as? UITabBarController {
            top = tab.selectedViewController ?? tab
        }
        return top ?? window?.rootViewController
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            stateWaitTimer?.cancel()
            stateWaitTimer = nil
            let waiters = stateWaiters
            stateWaiters = []
            waiters.forEach { $0(nil) }
            return
        }
        // 首次授权弹窗尚未选择（或刚授权、状态尚未刷新）时系统也可能回调 unauthorized，继续等
        if isAuthorizationPending(central.state) {
            return
        }
        guard let error = stateError(central.state) else { return }
        stateWaitTimer?.cancel()
        stateWaitTimer = nil
        let waiters = stateWaiters
        stateWaiters = []
        waiters.forEach { $0(error) }
        if pickerRequest != nil {
            finishPicker(.failure(error))
        }
        for deviceId in Array(connectedIDs) {
            failPendingOperations(deviceId: deviceId, error: error)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard pickerRequest != nil else { return }
        let rssi = RSSI.intValue
        if rssi == 127 { return }
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let advertisedUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? [])
            .map { Self.canonicalUUID($0.uuidString) }
        // 优先采用广播里的本地名（与网页 Web Bluetooth 的 device.name 语义一致），没有再用缓存名
        let rawName = (advName?.isEmpty == false ? advName : nil) ?? peripheral.name ?? ""
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)

        if var existing = discovered[peripheral.identifier] {
            if !name.isEmpty { existing.name = name }
            existing.rssi = rssi
            if !advertisedUUIDs.isEmpty { existing.services = advertisedUUIDs }
            existing.lastSeen = Date()
            discovered[peripheral.identifier] = existing
        } else {
            discovered[peripheral.identifier] = DiscoveredDevice(
                peripheral: peripheral,
                name: name,
                rssi: rssi,
                services: advertisedUUIDs,
                lastSeen: Date()
            )
        }
        schedulePickerRefresh()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let deviceId = peripheral.identifier.uuidString
        connectedIDs.insert(deviceId)
        resetGattCache(deviceId)
        let waiters = connectingWaiters.removeValue(forKey: deviceId) ?? []
        waiters.forEach { $0(nil) }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let deviceId = peripheral.identifier.uuidString
        let waiters = connectingWaiters.removeValue(forKey: deviceId) ?? []
        let message = error.map { "连接蓝牙设备失败：\($0.localizedDescription)" } ?? "连接蓝牙设备失败，请确认设备已通电并在附近"
        let bridgeError = BridgeError.network(message)
        waiters.forEach { $0(bridgeError) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let deviceId = peripheral.identifier.uuidString
        connectedIDs.remove(deviceId)
        let waiters = connectingWaiters.removeValue(forKey: deviceId) ?? []
        let error = BridgeError.network("蓝牙连接已断开，请确认设备已通电并在附近后重连")
        waiters.forEach { $0(error) }
        resetGattCache(deviceId)
        failPendingOperations(deviceId: deviceId, error: error)
        broadcast(["event": "disconnected", "deviceId": deviceId])
    }

    // MARK: - 连接 / 断开

    private func handleConnect(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String else {
            reply(webView, id: id, failure: .notFound("没有找到该蓝牙设备，请重新扫描选择"))
            return
        }
        whenPoweredOn { [weak self] error in
            guard let self else { return }
            if let error {
                self.reply(webView, id: id, failure: error)
                return
            }
            // 通过 getDevices() 再次连接的「已允许」设备没有经过本次扫描，需要按标识从系统取回
            guard let peripheral = self.restorePeripheral(deviceId: deviceId) else {
                self.reply(webView, id: id, failure: .notFound("没有找到该蓝牙设备，请重新扫描选择"))
                return
            }
            switch peripheral.state {
            case .connected:
                self.reply(webView, id: id, result: NSNull())
            case .connecting:
                self.appendConnectWaiter(deviceId: deviceId, webView: webView, id: id)
            default:
                peripheral.delegate = self
                self.appendConnectWaiter(deviceId: deviceId, webView: webView, id: id)
                self.central?.connect(peripheral, options: nil)
            }
        }
    }

    /// 取回已扫描过的外设，或按系统标识恢复此前允许过的外设（供 getDevices() 免扫描重连）
    private func restorePeripheral(deviceId: String) -> CBPeripheral? {
        if let existing = peripherals[deviceId] {
            return existing
        }
        ensureCentral()
        guard let central, let uuid = UUID(uuidString: deviceId),
              let restored = central.retrievePeripherals(withIdentifiers: [uuid]).first else {
            return nil
        }
        restored.delegate = self
        peripherals[deviceId] = restored
        return restored
    }

    private func appendConnectWaiter(deviceId: String, webView: WKWebView?, id: Any) {
        connectingWaiters[deviceId, default: []].append { [weak self] error in
            guard let self else { return }
            if let error {
                self.reply(webView, id: id, failure: error)
            } else {
                self.reply(webView, id: id, result: NSNull())
            }
        }
    }

    private func handleDisconnect(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String, let peripheral = peripherals[deviceId] else {
            reply(webView, id: id, result: NSNull())
            return
        }
        if peripheral.state == .connected || peripheral.state == .connecting {
            central?.cancelPeripheralConnection(peripheral)
        }
        reply(webView, id: id, result: NSNull())
    }

    private func resetGattCache(_ deviceId: String) {
        let error = BridgeError.network("GATT 连接已断开，请重新连接设备")
        servicesByDevice.removeValue(forKey: deviceId)
        charsByDevice.removeValue(forKey: deviceId)
        servicesDiscovered.remove(deviceId)
        charsDiscovered.removeValue(forKey: deviceId)
        if let waiters = serviceDiscoverWaiters.removeValue(forKey: deviceId) {
            waiters.forEach { $0(error) }
        }
        let prefix = "\(deviceId)|"
        for key in charDiscoverWaiters.keys.filter({ $0.hasPrefix(prefix) }) {
            if let waiters = charDiscoverWaiters.removeValue(forKey: key) {
                waiters.forEach { $0(error) }
            }
        }
    }

    private func failPendingOperations(deviceId: String, error: BridgeError) {
        let prefix = "\(deviceId)|"
        for key in readWaiters.keys.filter({ $0.hasPrefix(prefix) }) {
            if let waiters = readWaiters.removeValue(forKey: key) {
                waiters.forEach { $0(.failure(error)) }
            }
        }
        for key in notifyWaiters.keys.filter({ $0.hasPrefix(prefix) }) {
            if let waiters = notifyWaiters.removeValue(forKey: key) {
                waiters.forEach { $0(error) }
            }
        }
        if let tasks = writeQueues.removeValue(forKey: deviceId) {
            tasks.forEach { $0.complete(error) }
        }
        writeBusy.remove(deviceId)
        noResponseWaitSince.removeValue(forKey: deviceId)
    }

    // MARK: - 服务与特征发现

    private func ensureServices(deviceId: String, completion: @escaping (BridgeError?) -> Void) {
        guard connectedIDs.contains(deviceId), let peripheral = peripherals[deviceId] else {
            completion(.network("GATT 连接已断开，请重新连接设备"))
            return
        }
        if servicesDiscovered.contains(deviceId) {
            completion(nil)
            return
        }
        if serviceDiscoverWaiters[deviceId] != nil {
            serviceDiscoverWaiters[deviceId]?.append(completion)
            return
        }
        serviceDiscoverWaiters[deviceId] = [completion]
        peripheral.discoverServices(nil)
    }

    private func ensureCharacteristics(
        deviceId: String,
        serviceUUID: String,
        completion: @escaping (BridgeError?) -> Void
    ) {
        ensureServices(deviceId: deviceId) { [weak self] error in
            guard let self else { return }
            if let error {
                completion(error)
                return
            }
            guard let service = self.servicesByDevice[deviceId]?[serviceUUID] else {
                completion(.notFound("No Services matching UUID \(serviceUUID) found in Peripheral."))
                return
            }
            if self.charsDiscovered[deviceId]?.contains(serviceUUID) == true {
                completion(nil)
                return
            }
            let key = self.charDiscoverKey(deviceId, serviceUUID)
            if self.charDiscoverWaiters[key] != nil {
                self.charDiscoverWaiters[key]?.append(completion)
                return
            }
            self.charDiscoverWaiters[key] = [completion]
            guard let peripheral = self.peripherals[deviceId] else {
                completion(.network("GATT 连接已断开，请重新连接设备"))
                return
            }
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    private func handleGetPrimaryService(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String,
              let service = body["service"] as? String else {
            reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "缺少设备或服务 UUID"))
            return
        }
        let uuid = Self.canonicalUUID(service)
        ensureServices(deviceId: deviceId) { [weak self] error in
            guard let self else { return }
            if let error {
                self.reply(webView, id: id, failure: error)
                return
            }
            if self.servicesByDevice[deviceId]?[uuid] != nil {
                self.reply(webView, id: id, result: ["uuid": uuid])
            } else {
                self.reply(webView, id: id, failure: .notFound("No Services matching UUID \(uuid) found in Peripheral."))
            }
        }
    }

    private func handleGetPrimaryServices(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String else {
            reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "缺少设备标识"))
            return
        }
        ensureServices(deviceId: deviceId) { [weak self] error in
            guard let self else { return }
            if let error {
                self.reply(webView, id: id, failure: error)
                return
            }
            let services = (self.servicesByDevice[deviceId] ?? [:]).values
                .map { ["uuid": Self.canonicalUUID($0.uuid.uuidString)] }
            self.reply(webView, id: id, result: ["services": services])
        }
    }

    private func resolveCharacteristic(
        deviceId: String,
        service: String,
        characteristic: String,
        completion: @escaping (Result<CBCharacteristic, BridgeError>) -> Void
    ) {
        ensureCharacteristics(deviceId: deviceId, serviceUUID: service) { [weak self] error in
            guard let self else { return }
            if let error {
                completion(.failure(error))
                return
            }
            if let found = self.charsByDevice[deviceId]?["\(service)|\(characteristic)"] {
                completion(.success(found))
            } else {
                completion(.failure(.notFound("No Characteristics matching UUID \(characteristic) found in Service \(service).")))
            }
        }
    }

    private func handleGetCharacteristic(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String,
              let service = body["service"] as? String,
              let characteristic = body["characteristic"] as? String else {
            reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "缺少设备或特征 UUID"))
            return
        }
        let svc = Self.canonicalUUID(service)
        let chr = Self.canonicalUUID(characteristic)
        resolveCharacteristic(deviceId: deviceId, service: svc, characteristic: chr) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let found):
                self.reply(webView, id: id, result: self.characteristicInfo(found))
            case .failure(let error):
                self.reply(webView, id: id, failure: error)
            }
        }
    }

    private func handleGetCharacteristics(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String,
              let service = body["service"] as? String else {
            reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "缺少设备或服务 UUID"))
            return
        }
        let svc = Self.canonicalUUID(service)
        ensureCharacteristics(deviceId: deviceId, serviceUUID: svc) { [weak self] error in
            guard let self else { return }
            if let error {
                self.reply(webView, id: id, failure: error)
                return
            }
            let prefix = "\(svc)|"
            let all = (self.charsByDevice[deviceId] ?? [:])
                .filter { $0.key.hasPrefix(prefix) }
                .values
                .map { self.characteristicInfo($0) }
            self.reply(webView, id: id, result: ["characteristics": all])
        }
    }

    // MARK: - 读取 / 写入 / 通知

    private func handleRead(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String,
              let service = body["service"] as? String,
              let characteristic = body["characteristic"] as? String,
              let peripheral = peripherals[deviceId] else {
            reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "缺少读取参数"))
            return
        }
        let svc = Self.canonicalUUID(service)
        let chr = Self.canonicalUUID(characteristic)
        resolveCharacteristic(deviceId: deviceId, service: svc, characteristic: chr) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.reply(webView, id: id, failure: error)
            case .success(let found):
                guard found.properties.contains(.read) else {
                    self.reply(webView, id: id, failure: .notSupported("GATT 特征不支持读取"))
                    return
                }
                let key = self.characteristicKey(deviceId: deviceId, service: svc, characteristic: chr)
                self.readWaiters[key, default: []].append { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success(let data):
                        self.reply(webView, id: id, result: ["valueBase64": data.base64EncodedString()])
                    case .failure(let error):
                        self.reply(webView, id: id, failure: error)
                    }
                }
                peripheral.readValue(for: found)
            }
        }
    }

    private func handleWrite(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String,
              let service = body["service"] as? String,
              let characteristic = body["characteristic"] as? String,
              let valueBase64 = body["valueBase64"] as? String,
              let data = Data(base64Encoded: valueBase64) else {
            reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "写入参数无效"))
            return
        }
        let withResponse = (body["withResponse"] as? Bool) ?? true
        let svc = Self.canonicalUUID(service)
        let chr = Self.canonicalUUID(characteristic)
        resolveCharacteristic(deviceId: deviceId, service: svc, characteristic: chr) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.reply(webView, id: id, failure: error)
            case .success(let found):
                if withResponse && !found.properties.contains(.write) {
                    self.reply(webView, id: id, failure: .notSupported("GATT 特征不支持带响应写入"))
                    return
                }
                if !withResponse && !found.properties.contains(.writeWithoutResponse) {
                    self.reply(webView, id: id, failure: .notSupported("GATT 特征不支持无响应写入"))
                    return
                }
                if data.isEmpty {
                    self.reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "写入的数据不能为空"))
                    return
                }
                let task = WriteTask(data: data, characteristic: found, withResponse: withResponse) { [weak self] error in
                    guard let self else { return }
                    if let error {
                        self.reply(webView, id: id, failure: error)
                    } else {
                        self.reply(webView, id: id, result: NSNull())
                    }
                }
                self.writeQueues[deviceId, default: []].append(task)
                self.pumpWrites(deviceId: deviceId)
            }
        }
    }

    private func pumpWrites(deviceId: String) {
        guard let peripheral = peripherals[deviceId],
              connectedIDs.contains(deviceId),
              !writeBusy.contains(deviceId) else { return }
        var queue = writeQueues[deviceId] ?? []
        while !queue.isEmpty {
            let task = queue[0]
            if task.withResponse {
                writeBusy.insert(deviceId)
                writeQueues[deviceId] = queue
                peripheral.writeValue(task.data, for: task.characteristic, type: .withResponse)
                return
            }
            // 无响应写入：优先遵循 canSendWriteWithoutResponse；若 0.2 秒内系统仍未就绪，兜底直接发送
            if !peripheral.canSendWriteWithoutResponse {
                let now = Date()
                if let since = noResponseWaitSince[deviceId] {
                    if now.timeIntervalSince(since) < 0.2 {
                        writeQueues[deviceId] = queue
                        scheduleNoResponseRetry(deviceId: deviceId)
                        return
                    }
                    // 等待超过 0.2 秒仍未就绪：继续执行下面的发送
                } else {
                    noResponseWaitSince[deviceId] = now
                    writeQueues[deviceId] = queue
                    scheduleNoResponseRetry(deviceId: deviceId)
                    return
                }
            }
            noResponseWaitSince.removeValue(forKey: deviceId)
            queue.removeFirst()
            writeQueues[deviceId] = queue
            peripheral.writeValue(task.data, for: task.characteristic, type: .withoutResponse)
            task.complete(nil)
        }
        writeQueues[deviceId] = []
    }

    private func scheduleNoResponseRetry(deviceId: String) {
        guard !noResponseRetryScheduled.contains(deviceId) else { return }
        noResponseRetryScheduled.insert(deviceId)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            guard let self else { return }
            self.noResponseRetryScheduled.remove(deviceId)
            self.pumpWrites(deviceId: deviceId)
        }
    }

    private func handleSetNotify(id: Any, webView: WKWebView?, body: [String: Any]) {
        guard let deviceId = body["deviceId"] as? String,
              let service = body["service"] as? String,
              let characteristic = body["characteristic"] as? String,
              let peripheral = peripherals[deviceId] else {
            reply(webView, id: id, failure: BridgeError(name: "TypeError", message: "缺少通知参数"))
            return
        }
        let enabled = (body["enabled"] as? Bool) ?? true
        let svc = Self.canonicalUUID(service)
        let chr = Self.canonicalUUID(characteristic)
        resolveCharacteristic(deviceId: deviceId, service: svc, characteristic: chr) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.reply(webView, id: id, failure: error)
            case .success(let found):
                if enabled && !(found.properties.contains(.notify) || found.properties.contains(.indicate)) {
                    self.reply(webView, id: id, failure: .notSupported("GATT 特征不支持通知"))
                    return
                }
                let key = self.characteristicKey(deviceId: deviceId, service: svc, characteristic: chr)
                self.notifyWaiters[key, default: []].append { [weak self] error in
                    guard let self else { return }
                    if let error {
                        self.reply(webView, id: id, failure: error)
                    } else {
                        self.reply(webView, id: id, result: NSNull())
                    }
                }
                peripheral.setNotifyValue(enabled, for: found)
            }
        }
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let deviceId = peripheral.identifier.uuidString
        let waiters = serviceDiscoverWaiters.removeValue(forKey: deviceId) ?? []
        if let error {
            let bridgeError = BridgeError.network("发现 GATT 服务失败：\(error.localizedDescription)")
            waiters.forEach { $0(bridgeError) }
            return
        }
        var map: [String: CBService] = [:]
        for service in peripheral.services ?? [] {
            map[Self.canonicalUUID(service.uuid.uuidString)] = service
        }
        servicesByDevice[deviceId] = map
        servicesDiscovered.insert(deviceId)
        waiters.forEach { $0(nil) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let deviceId = peripheral.identifier.uuidString
        let svc = Self.canonicalUUID(service.uuid.uuidString)
        let key = charDiscoverKey(deviceId, svc)
        let waiters = charDiscoverWaiters.removeValue(forKey: key) ?? []
        if let error {
            let bridgeError = BridgeError.network("发现 GATT 特征失败：\(error.localizedDescription)")
            waiters.forEach { $0(bridgeError) }
            return
        }
        var map = charsByDevice[deviceId] ?? [:]
        for characteristic in service.characteristics ?? [] {
            let chr = Self.canonicalUUID(characteristic.uuid.uuidString)
            map["\(svc)|\(chr)"] = characteristic
        }
        charsByDevice[deviceId] = map
        charsDiscovered[deviceId, default: []].insert(svc)
        waiters.forEach { $0(nil) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let deviceId = peripheral.identifier.uuidString
        let svc = Self.canonicalUUID(characteristic.service?.uuid.uuidString ?? "")
        let chr = Self.canonicalUUID(characteristic.uuid.uuidString)
        let key = characteristicKey(deviceId: deviceId, service: svc, characteristic: chr)

        if var waiters = readWaiters[key], !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            if waiters.isEmpty {
                readWaiters.removeValue(forKey: key)
            } else {
                readWaiters[key] = waiters
            }
            if let error {
                waiter(.failure(.network("读取蓝牙特征失败：\(error.localizedDescription)")))
            } else {
                waiter(.success(characteristic.value ?? Data()))
            }
            return
        }
        if error != nil { return }
        guard characteristic.isNotifying, let value = characteristic.value else { return }
        broadcast([
            "event": "valuechanged",
            "deviceId": deviceId,
            "service": svc,
            "characteristic": chr,
            "valueBase64": value.base64EncodedString(),
        ])
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let deviceId = peripheral.identifier.uuidString
        guard writeBusy.contains(deviceId),
              var queue = writeQueues[deviceId],
              let task = queue.first,
              task.withResponse else { return }
        let taskCharacteristic = Self.canonicalUUID(task.characteristic.uuid.uuidString)
        let writtenCharacteristic = Self.canonicalUUID(characteristic.uuid.uuidString)
        guard taskCharacteristic == writtenCharacteristic else { return }
        queue.removeFirst()
        writeQueues[deviceId] = queue
        writeBusy.remove(deviceId)
        if let error {
            task.complete(.network("写入蓝牙特征失败：\(error.localizedDescription)"))
        } else {
            task.complete(nil)
        }
        pumpWrites(deviceId: deviceId)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let deviceId = peripheral.identifier.uuidString
        let svc = Self.canonicalUUID(characteristic.service?.uuid.uuidString ?? "")
        let chr = Self.canonicalUUID(characteristic.uuid.uuidString)
        let key = characteristicKey(deviceId: deviceId, service: svc, characteristic: chr)
        guard let waiters = notifyWaiters.removeValue(forKey: key), !waiters.isEmpty else { return }
        if let error {
            let bridgeError = BridgeError.network("设置蓝牙通知失败：\(error.localizedDescription)")
            waiters.forEach { $0(bridgeError) }
        } else {
            waiters.forEach { $0(nil) }
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        let deviceId = peripheral.identifier.uuidString
        noResponseWaitSince.removeValue(forKey: deviceId)
        pumpWrites(deviceId: deviceId)
    }
}
