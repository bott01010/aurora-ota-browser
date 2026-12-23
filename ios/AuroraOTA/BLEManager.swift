import Foundation
import CoreBluetooth
import Combine

struct BLEDevice: Identifiable {
    let id: UUID
    let name: String
    let rssi: Int
    let peripheral: CBPeripheral
}

/// 原生 BLE OTA 管理器：扫描 → 连接 → 发现服务/特征 → 按包写入固件
final class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var bluetoothState: CBManagerState = .unknown
    @Published var devices: [BLEDevice] = []
    @Published var scanning = false
    @Published var connectedID: UUID?
    @Published var connectedName: String?
    @Published var isConnected = false
    @Published var flashing = false
    @Published var firmwareProgress: Double = 0
    @Published var logLines: [String] = []

    private var central: CBCentralManager?
    private var pendingScan = false
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var serviceFilter: [CBUUID] = []
    private var characteristicFilter: CBUUID?
    private var pendingFirmware: Data?
    private var sendOffset = 0
    private var txSize = 180
    private var txIntervalMs = 8
    private var txType: CBCharacteristicWriteType = .withoutResponse
    private var sendFailed = false

    private let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    // MARK: - 日志

    func log(_ text: String) {
        let now = Date()
        let work = { [weak self] in
            guard let self else { return }
            let line = "\(self.stampFormatter.string(from: now))  \(text)"
            self.logLines.append(line)
            if self.logLines.count > 300 {
                self.logLines.removeFirst(self.logLines.count - 300)
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async { work() }
        }
    }

    // MARK: - 配置

    /// 解析 16 位（FFE0）、32 位（1234ABCD）或 128 位（8-4-4-4-12）UUID，格式非法返回 nil
    static func parseUUID(_ text: String) -> CBUUID? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return nil }
        let hex = cleaned.replacingOccurrences(of: "-", with: "")
        guard hex.allSatisfy({ $0.isHexDigit }), [4, 8, 32].contains(hex.count) else { return nil }
        return CBUUID(string: hex)
    }

    func configure(serviceText: String, characteristicText: String) {
        let serviceTrimmed = serviceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if serviceTrimmed.isEmpty {
            serviceFilter = []
            log("服务过滤：不过滤（扫描全部 BLE 设备）")
        } else if let uuid = BLEManager.parseUUID(serviceTrimmed) {
            serviceFilter = [uuid]
            log("服务过滤：\(uuid.uuidString)")
        } else {
            serviceFilter = []
            log("服务 UUID 格式无效（示例 FFE0），将不过滤服务")
        }

        let charTrimmed = characteristicText.trimmingCharacters(in: .whitespacesAndNewlines)
        if charTrimmed.isEmpty {
            characteristicFilter = nil
            log("写入特征：自动选择第一个可写特征")
        } else if let uuid = BLEManager.parseUUID(charTrimmed) {
            characteristicFilter = uuid
            log("目标写入特征：\(uuid.uuidString)")
        } else {
            characteristicFilter = nil
            log("特征 UUID 格式无效（示例 FFE1），将自动选择可写特征")
        }
    }

    // MARK: - 扫描

    func prepare() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    func startScan() {
        prepare()
        guard let central else { return }
        if central.state != .poweredOn {
            pendingScan = true
            log("蓝牙尚未就绪（\(stateText(central.state))），就绪后自动开始扫描")
            return
        }
        beginScan()
    }

    private func beginScan() {
        guard let central, central.state == .poweredOn else { return }
        devices.removeAll()
        let services: [CBUUID]? = serviceFilter.isEmpty ? nil : serviceFilter
        central.scanForPeripherals(withServices: services, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanning = true
        let filterText = serviceFilter.isEmpty ? "无" : serviceFilter.map { $0.uuidString }.joined(separator: ",")
        log("开始扫描 BLE 设备…（服务过滤：\(filterText)）")
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.scanning else { return }
            self.stopScan()
            self.log("扫描结束，共发现 \(self.devices.count) 个设备")
        }
    }

    func stopScan() {
        central?.stopScan()
        scanning = false
        pendingScan = false
    }

    // MARK: - 连接

    func connect(_ device: BLEDevice) {
        guard let central else { return }
        stopScan()
        if let old = peripheral, old.identifier != device.peripheral.identifier {
            central.cancelPeripheralConnection(old)
        }
        peripheral = device.peripheral
        device.peripheral.delegate = self
        writeCharacteristic = nil
        connectedID = device.id
        connectedName = nil
        isConnected = false
        sendFailed = false
        log("正在连接 \(device.name)…")
        central.connect(device.peripheral, options: nil)
    }

    func disconnect() {
        guard let central, let peripheral else { return }
        log("主动断开 \(peripheral.name ?? "设备")")
        central.cancelPeripheralConnection(peripheral)
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        bluetoothState = state
        log("蓝牙状态：\(stateText(state))")
        if state == .poweredOn, pendingScan {
            pendingScan = false
            beginScan()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (advName?.isEmpty == false ? advName : nil) ?? peripheral.name ?? "未命名设备"
        let rssi = RSSI.intValue
        if rssi == 127 { return }
        let item = BLEDevice(id: peripheral.identifier, name: name, rssi: rssi, peripheral: peripheral)
        if let index = devices.firstIndex(where: { $0.id == peripheral.identifier }) {
            devices[index] = item
        } else {
            devices.append(item)
        }
        devices.sort { $0.rssi > $1.rssi }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectedID = peripheral.identifier
        connectedName = peripheral.name ?? "BLE 设备"
        isConnected = true
        log("已连接 \(connectedName ?? "设备")，开始发现服务…")
        peripheral.discoverServices(serviceFilter.isEmpty ? nil : serviceFilter)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectedID = nil
        connectedName = nil
        isConnected = false
        log("连接失败：\(error?.localizedDescription ?? "未知错误")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connectedID = nil
        connectedName = nil
        isConnected = false
        flashing = false
        writeCharacteristic = nil
        let suffix = error.map { "：\($0.localizedDescription)" } ?? ""
        log("连接已断开\(suffix)")
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            log("发现服务失败：\(error.localizedDescription)")
            return
        }
        let services = peripheral.services ?? []
        if services.isEmpty {
            log("未发现任何服务，请确认设备已开启 OTA 服务")
        }
        for service in services {
            log("服务 \(service.uuid.uuidString)")
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            log("发现特征失败（\(service.uuid.uuidString)）：\(error.localizedDescription)")
            return
        }
        for characteristic in service.characteristics ?? [] {
            log("  特征 \(characteristic.uuid.uuidString) [\(propertiesText(characteristic.properties))]")
            if let filter = characteristicFilter {
                if characteristic.uuid == filter {
                    writeCharacteristic = characteristic
                }
            } else if writeCharacteristic == nil,
                      characteristic.properties.contains(.writeWithoutResponse) || characteristic.properties.contains(.write) {
                writeCharacteristic = characteristic
            }
            if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        if let writeCharacteristic {
            log("可写入特征：\(writeCharacteristic.uuid.uuidString)")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            log("通知接收失败（\(characteristic.uuid.uuidString)）：\(error.localizedDescription)")
            return
        }
        guard let value = characteristic.value, !value.isEmpty else { return }
        let hex = value.prefix(12).map { String(format: "%02X", $0) }.joined(separator: " ")
        let more = value.count > 12 ? " …" : ""
        log("收到通知 \(characteristic.uuid.uuidString)：\(value.count) 字节 [\(hex)\(more)]")
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            sendFailed = true
            flashing = false
            log("写入失败（偏移 \(sendOffset)）：\(error.localizedDescription)")
            return
        }
        if flashing, txType == .withResponse {
            scheduleNextChunk()
        }
    }

    // MARK: - 烧录

    func flash(firmware: Data, chunkSize: Int, intervalMs: Int) {
        guard isConnected, let peripheral, let characteristic = writeCharacteristic else {
            log("尚未连接或未找到可写入特征，无法烧录")
            return
        }
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let limit = max(20, peripheral.maximumWriteValueLength(for: type))
        txType = type
        txSize = max(20, min(chunkSize, limit))
        txIntervalMs = max(1, intervalMs)
        pendingFirmware = firmware
        sendOffset = 0
        sendFailed = false
        firmwareProgress = 0
        flashing = true
        let modeText = type == .withoutResponse ? "Write Without Response" : "Write With Response"
        log("开始 BLE 烧录：\(firmware.count) 字节，每包 \(txSize) 字节，间隔 \(txIntervalMs)ms，方式 \(modeText)，特征 \(characteristic.uuid.uuidString)")
        sendNextChunk()
    }

    func stopFlash() {
        guard flashing else { return }
        flashing = false
        log("已停止烧录（已发送 \(sendOffset)/\(pendingFirmware?.count ?? 0) 字节）")
    }

    private func scheduleNextChunk() {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(txIntervalMs)) { [weak self] in
            self?.sendNextChunk()
        }
    }

    private func sendNextChunk() {
        guard flashing, !sendFailed, let firmware = pendingFirmware, let peripheral, let characteristic = writeCharacteristic else { return }
        if sendOffset >= firmware.count {
            flashing = false
            firmwareProgress = 1
            log("BLE 烧录完成：已发送 \(firmware.count) 字节（请按设备要求复位生效）")
            return
        }
        let end = min(sendOffset + txSize, firmware.count)
        let chunk = firmware.subdata(in: sendOffset..<end)
        peripheral.writeValue(chunk, for: characteristic, type: txType)
        sendOffset = end
        firmwareProgress = Double(sendOffset) / Double(max(1, firmware.count))
        if txType == .withoutResponse {
            scheduleNextChunk()
        }
    }

    // MARK: - 辅助

    private func propertiesText(_ props: CBCharacteristicProperties) -> String {
        var items: [String] = []
        if props.contains(.read) { items.append("read") }
        if props.contains(.write) { items.append("write") }
        if props.contains(.writeWithoutResponse) { items.append("writeNR") }
        if props.contains(.notify) { items.append("notify") }
        if props.contains(.indicate) { items.append("indicate") }
        return items.isEmpty ? "none" : items.joined(separator: ",")
    }

    private func stateText(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "已开启"
        case .poweredOff: return "未开启"
        case .unauthorized: return "未授权"
        case .unsupported: return "系统不支持"
        case .resetting: return "重置中"
        case .unknown: return "未知"
        @unknown default: return "未知"
        }
    }
}
