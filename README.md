# Aurora OTA 浏览器

[![Electron](https://img.shields.io/badge/Electron-45-47848F?logo=electron&logoColor=white)](https://www.electronjs.org/)
[![iOS](https://img.shields.io/badge/iOS-16%2B-000000?logo=apple&logoColor=white)](#ios-版)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

一款 Safari 风格的浏览器，专为 **网页端固件 OTA 升级** 而造：自动放行蓝牙 / 串口 / USB / HID / 本地网络等权限，内置固件 OTA 控制台，并在 iPhone 上为不提供 Web Bluetooth 的 WebKit 补上了 `navigator.bluetooth` 桥接——让那些「只支持 Chrome」的设备调试网页，在 iPhone 上也能直接连蓝牙设备、刷固件。

> 桌面版基于 Electron（Chromium 156），iOS 版基于 SwiftUI + WKWebView + CoreBluetooth，两套界面均为 Safari 风格。

## 界面预览

| 起始页 | 网页请求蓝牙设备（桌面版） |
| --- | --- |
| ![起始页](test/artifacts/01-start.png) | ![蓝牙设备选择](test/artifacts/05-ble-chooser.png) |

> 截图由桌面版自动化冒烟测试生成（`test/artifacts/`）。

## 为什么需要它

很多设备厂商的固件升级 / 调试页面只认 Chrome 的 Web Bluetooth、Web Serial、WebUSB，或者被浏览器的权限弹窗、混合内容、CORS 拦住；而 iPhone 上的所有浏览器都共用 WebKit 内核，**系统层面不提供 `navigator.bluetooth`**，网页会直接提示「不支持蓝牙」。

Aurora OTA 浏览器把这些问题集中解决：

- **权限自动放行**：网页请求蓝牙、串口、USB、HID、本地网络、摄像头 / 麦克风等权限时无需反复手动确认。
- **设备选择可控**：接管 Chromium 的蓝牙 / 串口 / USB / HID 设备选择事件，可自动选中或弹出界面选择。
- **固件上传不受限**：主进程 / 原生 `URLSession` 直连，绕过 CORS、混合内容与私有网络策略，支持自签 HTTPS。
- **iOS 补上 Web Bluetooth**：注入兼容层 + CoreBluetooth 原生桥 + Chrome「Select device」风格选择卡片，让调试网页以为自己在 Chrome 里。

## 功能特性

### 桌面版（Windows / macOS / Linux）

- 无边框 Safari 风格界面、多标签、收藏夹、地址栏补全与 Bing 搜索
- **隐私与权限报告**：一键查看 8 类权限的放行状态，并打开权限中心
- **Web Bluetooth / Web Serial / WebUSB / WebHID** 设备选择接管与权限持久化
- **固件 OTA 控制台**：
  - Wi-Fi 升级：探测 `GET /api/info` → 上传 `POST /update`（原始二进制或 multipart），支持进度、取消、自签证书、64 MB 上限
  - 串口 / USB 等能力由网页直接调用对应 Web API 完成
- **本地模拟设备**：`127.0.0.1:47800` 提供权限自检页与模拟 ESP32 设备，可离线演示完整 OTA 流程

### iOS 版（iPhone / iPad，iOS 16+）

- Safari 风格底部地址栏、多标签页网格、起始页与收藏
- 任意网页浏览、相机 / 麦克风请求自动允许、自签 HTTPS 与混合内容放行
- **Web Bluetooth 桥接**（v1.1.0+）：
  - 页面加载前注入 `navigator.bluetooth` 兼容层，支持 `requestDevice`、`getDevices`、`gatt.connect/disconnect`、`getPrimaryService(s)`、`getCharacteristic(s)`、`readValue`、`writeValue(With|Without)Response`、`startNotifications` / `stopNotifications` 以及 `characteristicvaluechanged`、`gattserverdisconnected` 事件
  - 原生 CoreBluetooth 执行真实扫描、连接与 GATT 收发
  - **Chrome 风格「选择设备」卡片**（v1.2.0+）：白色圆角卡片、扫描中实时刷新设备列表（按信号强弱排序，显示广播名 + 标识）、底部绿色开关「允许此网站以后与所选设备建立后台连接」、显示全部 / 只看匹配 / 重新扫描
  - 已允许设备按站点持久化，后续可通过 `retrievePeripherals` 免扫描重连
- **固件 OTA 控制台**：Wi-Fi 升级（探测 / 上传 / 进度 / 取消）与 **蓝牙 OTA**（自定义服务 / 特征 UUID、包长 20–244 字节、包间隔、逐包写入进度）
- 固件文件可从「文件」App 的「我的 iPhone → Aurora OTA」选取，不限扩展名（≤ 64 MB）

### 平台能力对照

| 能力 | 桌面版 | iOS 版 |
| --- | --- | --- |
| Safari 风格界面 / 多标签 / 起始页 / 收藏 | ✅ | ✅ |
| 本地网络 / 摄像头 / 麦克风权限自动放行 | ✅ | ✅ |
| 自签 HTTPS 与混合内容 | ✅ | ✅ |
| Wi-Fi 固件 OTA（探测 + 上传 + 进度 + 取消） | ✅ | ✅ |
| `navigator.bluetooth`（Web Bluetooth / BLE GATT） | ✅ 浏览器原生 + 选择接管 | ✅ 注入兼容层 + CoreBluetooth 原生桥 |
| `navigator.serial` / `navigator.usb` / `navigator.hid` | ✅ | ❌（iOS 未向第三方 App 开放） |
| 蓝牙 OTA（内置控制台） | —（由网页 Web Bluetooth 完成） | ✅ |
| 内置模拟设备与权限自检页 | ✅ | —（需填写真实设备地址） |

## 快速开始

### 桌面版

环境要求：Node.js 18+（建议 20 / 22）与 npm。

```bash
npm install
npm start          # 启动浏览器
npm run smoke      # 运行 28 项自动化冒烟测试
```

启动后：

1. 起始页点击 **OTA 控制台** 或 **权限自检**；
2. 也可以用地址栏访问 `http://127.0.0.1:47800/`（自检页）、`http://127.0.0.1:47800/mock-device`（模拟设备）；
3. 填写固件地址后点击「探测设备」，选择固件文件，点击「开始升级」即可体验完整流程。

### iOS 版

**方式一：直接下载已编好的未签名 IPA**

1. 到本仓库的 [Releases](https://github.com/bott01010/aurora-ota-browser/releases) 下载 `AuroraOTA-unsigned.ipa`；
2. 使用 Sideloadly / 爱思助手 / AltStore 等工具，以你自己的 Apple ID 重新签名并安装到 iPhone；
3. 首次打开时允许 **蓝牙** 与 **本地网络** 权限。

> 未签名 IPA 无法直接安装，必须用个人证书重签。免费 Apple ID 有效期为 7 天，付费开发者账号为 1 年。

**方式二：GitHub Actions 云端构建**

打开仓库的 **Actions → Build unsigned IPA → Run workflow**，约 3–5 分钟后在 Artifacts 中下载 `AuroraOTA-unsigned-ipa`。

**方式三：本地从源码构建**

- macOS + Xcode：`brew install xcodegen && cd ios && ./build-ipa.sh`
- Linux / WSL（xtool 交叉编译，无需 Mac）：`bash ios-xtool/build-ipa.sh`

更详细的 iOS 构建、签名与使用说明见 [`ios/README.md`](ios/README.md) 与 [`ios-xtool/README.md`](ios-xtool/README.md)。

## 网页 Web Bluetooth 桥（iOS）

iOS 的 WKWebView 不提供 `navigator.bluetooth`，本项目通过三层实现：

```
网页 JS  →  WebBluetoothShim（注入的 JS 兼容层）  →  WKScriptMessageHandler  →  WebBluetoothBridge（CoreBluetooth）
```

- `ios-xtool/webbluetooth-shim.js` 是注入脚本的唯一真源，修改后运行 `node scripts/embed-ios-shim.js` 会同时生成两份 `WebBluetoothShim.swift`；
- 选择设备时弹出 `BluetoothPickerView`——仿 Chrome「Select device」的白色圆角卡片；
- 只支持 BLE（GATT）；不实现 `requestLEScan`（页面会自动回退到 `requestDevice`）；非 HTTPS 页面不会被注入该接口（与 Chrome 的安全上下文规则一致）。

## 目录结构

```
.
├─ src/
│  ├─ main/              # Electron 主进程：窗口、权限放行、OTA 服务、设置
│  ├─ preload/           # 受控的 preload 桥
│  ├─ renderer/          # Safari 风格界面（起始页、标签栏、OTA 控制台）
│  └─ local-pages/       # 本地权限自检页 / 模拟设备页面
├─ ios/                  # iOS 版源码（XcodeGen 工程，macOS / Actions 构建）
├─ ios-xtool/            # iOS 版同一套源码（xtool / SwiftPM 工程，WSL 免 Mac 直编）
├─ scripts/              # 图标生成、iOS 静态校验、shim 内嵌
├─ test/                 # 冒烟测试、Web Bluetooth shim 测试、IPA 校验
├─ assets/               # 桌面图标
├─ .github/workflows/    # 云端构建未签名 IPA
├─ LICENSE
└─ README.md
```

## 测试与校验

| 命令 | 说明 |
| --- | --- |
| `npm run smoke` | 桌面版端到端冒烟测试（28 项：界面渲染、权限放行、OTA 探测 / 上传、模拟设备等） |
| `npm run test:shim` | 用 Node 模拟原生桥，验证注入的 Web Bluetooth 兼容层（41 项断言） |
| `npm run ios:validate` | 校验 iOS 工程：Info.plist、资源 JSON、Swift 源文件结构 |
| `npm run verify:ipa` | 解包校验未签名 IPA：arm64 Mach-O、内嵌注入脚本、Info.plist、图标 |
| `npm run ios:shim` | 修改 `webbluetooth-shim.js` 后重新生成 `WebBluetoothShim.swift` |

## 已知限制

- iOS 版无法提供 Web Serial / WebUSB / WebHID（系统未对第三方 App 开放），仅支持 BLE GATT 与 Wi-Fi HTTP 升级。
- 蓝牙 OTA 控制台是通用 BLE 固件写入器，不包含各厂商的私有握手 / 校验协议；写入前后如需握手，请在 `BLEManager.swift` 中按设备协议扩展。
- iOS 端已通过交叉编译产出 arm64 IPA 并通过静态校验，但选择卡片交互、首次蓝牙权限弹窗以及与真实设备的连接 / 刷写仍需要在真机上验证。
- 应用切到后台后，系统可能暂停蓝牙传输。

## 免责声明

本项目仅供学习与对你拥有或获授权的设备进行固件升级使用。刷写固件存在风险，请先确认设备型号、固件版本与升级方式匹配，并做好备份。项目与任何设备厂商无关。

## License

[MIT](LICENSE)
