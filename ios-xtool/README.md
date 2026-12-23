# ios-xtool — 用 xtool 在 WSL 里直接编译 IPA（无需 Mac）

本目录是同一套 SwiftUI 源码的 xtool(SwiftPM) 工程形态，供本机 WSL Ubuntu 里已配置好的
`xtool 1.26.0 + Darwin SDK` 直接交叉编译为 arm64 iOS 应用。

```
ios-xtool/
├── xtool.yml                 # bundleID / product / infoPath / iconPath
├── Package.swift             # tools 6.0，iOS 16+，Swift 5 语言模式
├── Info.plist                # 权限文案、ATS 例外、方向等（xtool 会合并系统必需键）
├── Resources/AppIcon.png     # 1024x1024 图标
├── webbluetooth-shim.js      # 注入页面的 Web Bluetooth 兼容层（JS 唯一真源）
├── build-ipa.sh              # WSL 一键构建并复制到 dist/AuroraOTA-unsigned.ipa
└── Sources/AuroraOTA/        # 与 ios/AuroraOTA/*.swift 相同的 14 个源文件
```

## 构建

```bash
# 在 WSL Ubuntu 内，仓库根目录下执行
bash ios-xtool/build-ipa.sh
```

脚本会：同步工程到 `~/aurora-ota` → `xtool dev build -c release --ipa` →
复制产物到 `dist/AuroraOTA-unsigned.ipa` 并打印 sha256。

## Web Bluetooth 桥（v1.1.0，v1.2.0 更新选择卡片）

- `webbluetooth-shim.js` 是注入脚本的源文件；修改后必须运行 `node scripts/embed-ios-shim.js`
  重新生成 `ios-xtool/Sources/AuroraOTA/WebBluetoothShim.swift` 与 `ios/AuroraOTA/WebBluetoothShim.swift`。
- `Sources/AuroraOTA/WebBluetoothBridge.swift` 是原生 CoreBluetooth 桥（扫描、连接、GATT、通知、按站点保存已允许设备）。
- `Sources/AuroraOTA/BluetoothPickerView.swift`（v1.2.0 新增）是 Chrome「Select device」风格的选择卡片：
  浅灰遮罩 + 白色大圆角卡片 + 蓝牙图标/「选择设备」标题 + 实时刷新的设备列表（名称 + UUID）+ 底部绿色
  「允许此网站以后与所选设备建立后台连接」开关；取消、显示全部/只看匹配、重新扫描都在卡片内完成。
  开关打开时选中设备写入 `UserDefaults` 键 `aurora.ble.allowedDevices`（按来源站点分组），网页
  `getDevices()` 可再次获取，`connect` 时用 `retrievePeripherals` 免扫描重连；关闭则不记录并移除同设备记录。
- `BrowserController.swift` 里每个标签创建 `WKWebView` 前都会装配注入脚本；`Info.plist`
  的 `NSBluetoothAlwaysUsageDescription` 提供蓝牙权限文案。
- 测试：`node test/webbluetooth-shim.test.js`（41 项，模拟原生桥）、`python test/verify-ipa.py`（解包校验）。

## 与 ios/（XcodeGen 工程）的关系

- `Sources/AuroraOTA/*.swift` 是 `ios/AuroraOTA/*.swift` 的副本；改完源码后两边同步。
- `ios/Info.plist` 使用 `$(...)` 构建变量占位，属于 Xcode 工程；`ios-xtool/Info.plist` 是写死实际值的等价版本。
- 已知编译告警：`WebHostView.swift:38` 的 `if let url` 未使用变量（NoUsage），不影响产物。
