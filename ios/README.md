# Aurora OTA 浏览器 · iOS 版（SwiftUI + WKWebView + CoreBluetooth）

这是桌面版（Electron）的 iPhone / iPad 对应版本，保留 Safari 风格界面与「固件 OTA」主题，并按 iOS 的系统能力重新落地权限与烧录能力。

> **当前状态（2026-12-23 更新）：v1.2.0 已产出可安装的未签名 IPA → `dist/AuroraOTA-unsigned.ipa`（约 2.09 MB，sha256 `6bbd1120…025f58`）。**
> 本机是 Windows，Xcode 无法在 Windows 上运行；实际编译由本机 WSL Ubuntu 里已配置好的
> `xtool 1.26.0 + Darwin SDK`（来自 `Xcode_27.3.xip` 的 iOS SDK）完成，源码已真实编译通过并打包为
> arm64 未签名 IPA。v1.1.0 新增 **网页 Web Bluetooth 桥**（见下方「网页 Web Bluetooth」），
> 九号调试等使用 `navigator.bluetooth` 的网页可直接在应用内连接 BLE 设备；v1.2.0 把扫描/选择弹窗
> 换成 Chrome「Select device」风格的白色圆角卡片（扫描中实时列出设备，底部带绿色「允许后台连接」开关）。重编只需在 WSL 里执行 `ios-xtool/build-ipa.sh`。
> 下面的 macOS / GitHub Actions 两种方式仍保留，作为没有 WSL 工具链时的备选。

---

## 方式 0：直接用已经编好的 IPA（最快）

1. 取 `dist/AuroraOTA-unsigned.ipa`（本仓库根目录 `dist/` 下）。
2. 用 Sideloadly / 爱思助手 / AltStore 等以你的 Apple ID 签名并安装（见下方「签名与安装」）。
3. 重编：在 WSL Ubuntu 里进入仓库根目录后执行 `bash ios-xtool/build-ipa.sh`；
   工程说明见 `ios-xtool/README.md`。该目录 `Sources/AuroraOTA/` 与 `ios/AuroraOTA/` 为同一套 Swift 源码。

## 方式 A：GitHub Actions 云端构建（无需 Mac，无需 WSL）

1. 在 GitHub 新建一个仓库（私有仓库也可以）。
2. 把本压缩包解压后的内容推到仓库根目录，确保包含：
   - `ios/`（整个目录）
   - `.github/workflows/ios-ipa.yml`
3. 打开仓库的 **Actions** → 选择 **Build unsigned IPA** → **Run workflow**。
4. 等待约 3–5 分钟，进入该次运行页面，在 **Artifacts** 下载 `AuroraOTA-unsigned-ipa`，解压得到 `AuroraOTA-unsigned.ipa`。
5. 用签名工具安装（见下方「签名与安装」）。

命令行方式（本机已装 git 且已登录 GitHub）：

```bash
git init
git add ios .github
git commit -m "Add Aurora OTA iOS project"
git branch -M main
git remote add origin https://github.com/<你的用户名>/<仓库名>.git
git push -u origin main
```

推送后 Actions 会自动开始构建；也可以在网页上手动触发。

## 方式 B：在 Mac 上用 Xcode 打包

需要 macOS + Xcode 15 或更新版本。

```bash
brew install xcodegen
cd ios
chmod +x build-ipa.sh
./build-ipa.sh
# 产物：ios/AuroraOTA-unsigned.ipa
```

或者用 Xcode 图形界面（这种方式导出的 IPA 已由你的证书签名，可直接安装）：

```bash
cd ios
xcodegen generate
open AuroraOTA.xcodeproj
```

1. 选中 `AuroraOTA` target → Signing & Capabilities → 勾选 Automatically manage signing，选择你的 Team，把 Bundle Identifier 改成你自己的唯一值（例如 `com.yourname.auroraota`）。
2. 连接 iPhone，选择真机运行（首次需在手机「设置 → 隐私与安全性 → 开发者模式」打开开发者模式并重启）。
3. 或菜单 **Product → Archive → Distribute App → Ad Hoc / Development** 导出 `.ipa`。

## 签名与安装（拿到未签名 IPA 后）

未签名 IPA 不能直接安装，需要用你的 Apple ID 重新签名：

| 工具 | 平台 | 说明 |
| --- | --- | --- |
| Sideloadly | Windows / macOS | 拖入 IPA，填 Apple ID 和密码（或 App 专用密码）即可签名安装 |
| 爱思助手 | Windows | 「工具箱 → IPA 签名」后安装到手机 |
| AltStore / SideStore | Windows / macOS | 电脑端 AltServer + 手机端 AltStore，支持每 7 天自动续签 |

- 免费 Apple ID 签名有效期为 7 天，到期后用同一工具重签；付费 Apple Developer 账号为 1 年。
- 安装后如首次打开提示「未受信任的开发者」，到 **设置 → 通用 → VPN与设备管理** 中信任对应证书。
- iPhone 首次打开应用时，请允许 **本地网络** 与 **蓝牙** 权限。

---

## 功能与桌面版的差异（如实说明）

| 能力 | 桌面版（Electron） | iOS 版 |
| --- | --- | --- |
| Safari 风格界面、多标签、起始页、收藏 | ✅ | ✅（底部地址栏 + 标签页网格） |
| 任意网页浏览、地址补全、Bing 搜索 | ✅ | ✅（WKWebView） |
| 本地 HTTP / 自签 HTTPS / 混合内容 | ✅ | ✅（Info.plist 已放开 ATS，WKWebView 与 URLSession 均接受自签证书） |
| 相机 / 麦克风网页请求 | ✅ | ✅（`getUserMedia` 自动允许） |
| Wi-Fi OTA：探测 `/api/info` + 上传 `/update`（raw / multipart，进度、取消、64MB 上限） | ✅ | ✅（URLSession 原生直连，不受 CORS 限制） |
| 桌面版内置 `127.0.0.1:47800` 模拟设备与自检页 | ✅ | ❌ 未移植（iOS 应用内不跑 Node 服务），需填真实设备地址 |
| 网页内 `navigator.bluetooth`（Web Bluetooth） | ✅ 自动放行 | ✅ v1.1.0 应用内桥接：注入兼容层 + 原生 CoreBluetooth，弹出应用内设备选择器，支持 GATT 读写与通知 |
| 网页内 `navigator.serial` / `navigator.usb` / `navigator.hid` | ✅ 自动放行 | ❌ iOS 系统未开放，WKWebView 不提供这些接口 |
| 蓝牙烧录 | 由网页 Web Bluetooth 完成 | ✅ 网页 Web Bluetooth 桥（v1.1.0）与原生「固件 OTA 控制台 → 蓝牙 OTA」两条路径都可用 |
| 经典蓝牙 SPP / 串口 | 串口通过 Web Serial | ❌ iOS 不开放 SPP 与串口给第三方 App；BLE 模块请走蓝牙 OTA 或设备官方 App |

### 网页 Web Bluetooth（v1.1.0 新增，v1.2.0 更换选择卡片）

iOS 的 WKWebView 本身不提供 `navigator.bluetooth`（Safari、Chrome 以及所有 iOS 浏览器内核都是 WebKit，都不提供该接口）。v1.1.0 在应用内加了桥接层：

- `WebBluetoothShim.swift`（由 `ios-xtool/webbluetooth-shim.js` 生成）在页面脚本运行前注入 `navigator.bluetooth`，实现 `requestDevice`、`getDevices`、`gatt.connect` / `disconnect`、`getPrimaryService(s)`、`getCharacteristic(s)`、`writeValue(With|Without)Response`、`readValue`、`startNotifications` / `stopNotifications`，以及 `characteristicvaluechanged`、`gattserverdisconnected` 事件。
- `WebBluetoothBridge.swift` 用 CoreBluetooth 执行真正的扫描、连接与 GATT 收发。网页调用 `requestDevice` 时弹出应用内选择卡片（`BluetoothPickerView.swift`，仿 Chrome「Select device」）：
  - 浅灰遮罩 + 白色 30pt 圆角卡片；顶部居中蓝牙图标与「选择设备」标题，下面一行扫描状态；中间设备列表在扫描过程中**实时刷新**（每行：加粗设备名 + 灰色设备标识 UUID，按信号强弱排序，最多 20 个）；底部灰色说明文字与绿色开关「允许此网站以后与所选设备建立后台连接」（默认打开）。点击卡片外浅灰区域或左上角 × 取消。
  - 扫描约 4 秒，按网页传入的 `filters`（车型 / SN 前缀）筛选，点设备即选中；扫描完成后可点胶囊按钮「显示全部设备（N 个）」「只看匹配设备」「重新扫描」。未发现设备 / 未发现匹配设备时，卡片内直接显示对应提示与原因，不再弹旧的 UIAlertController。
  - 底部开关打开：选中设备按网站记入 `UserDefaults`（`aurora.ble.allowedDevices`），之后网页 `navigator.bluetooth.getDevices()` 会返回它，`gatt.connect()` 可通过 `retrievePeripherals` 直接重连，无需重新扫描；开关关闭：本次选择不记录（若之前记录过同一设备则移除）。
  - 第一次在应用内触发蓝牙时会弹出系统蓝牙权限，请选择「允许」。
- 典型流程（以「九号调试」`https://ninebotdebug.netlify.app` 为例）：打开网页 → 点「连接车辆」→ 允许蓝牙权限 → 卡片中实时出现附近设备 → 点你的车（广播名是 14 位 SN，**选错名字会导致认证失败**）→ 网页自动完成连接、认证与读写。页面上原本的「Safari 不支持 Web Bluetooth」提示不会再出现。
- 范围与限制：只支持 BLE（GATT）；不实现 `requestLEScan`（网页会自动回退到选择器路径）；`getDevices()` 返回本次会话与已允许的设备，页面若直接对未在附近的已允许设备 `connect` 需要系统仍能取回该外设，否则请重新扫描；`writeValueWithoutResponse` 做了缓冲区流控，极少数情况下会等约 0.2 秒后强制发送；Web Serial / WebUSB / WebHID 仍不可用；应用切到后台后系统可能暂停蓝牙传输；普通 HTTP 网页因非安全上下文不会被我们注入该接口（与 Chrome 的 Web Bluetooth 规则一致：需要 HTTPS）。
- 安全提示：注入后任何 HTTPS 网页都能弹出蓝牙选择卡片，但只有你亲手点选的设备才会被连接。

### 蓝牙 OTA 接入说明

iOS 版内置的是「通用 BLE 固件写入器」：

1. 在「固件 OTA 控制台 → 蓝牙 OTA」中填写目标 **服务 UUID** 与 **写入特征 UUID**（留空则自动选择第一个可写特征），选择每包字节（20 / 100 / 180 / 244）与包间隔，然后点击「扫描蓝牙设备」。
2. 在设备列表点击目标设备，应用会自动连接并枚举服务/特征，日志中会打印全部 UUID 与属性。
3. 选择固件后点击「开始 BLE 烧录」，逐包写入并显示进度；带响应写入时等待 `didWriteValueFor` 后再发下一包。
4. 写入完成后需要按设备固件协议自行复位（部分固件要求先写入开始/结束命令或校验，本应用不包含厂商私有握手协议，需要按你的设备协议在 `BLEManager.swift` 的 `flash()` 前后扩展）。

## 目录结构

```
ios/
├── project.yml                  # XcodeGen 工程描述
├── build-ipa.sh                 # macOS 一键生成未签名 IPA
├── README.md
├── ../ios-xtool/                # xtool(SwiftPM) 工程：WSL 直编 IPA（build-ipa.sh）
└── ../dist/AuroraOTA-unsigned.ipa  # 已编译好的未签名 IPA（本次交付，可直接签名安装）
└── AuroraOTA/
    ├── AuroraOTAApp.swift       # 入口
    ├── Theme.swift              # 配色、玻璃卡片、按钮、日志框
    ├── BrowserController.swift  # 多标签、WKNavigationDelegate / WKUIDelegate、权限放行、每标签装配蓝牙注入
    ├── WebBluetoothBridge.swift # 网页 Web Bluetooth 原生桥：CoreBluetooth + 扫描/连接/允许设备
    ├── BluetoothPickerView.swift # Chrome 风格蓝牙选择卡片（实时设备列表 + 后台连接开关）
    ├── WebBluetoothShim.swift   # 注入到页面的 Web Bluetooth 兼容层（由 ios-xtool/webbluetooth-shim.js 自动生成）
    ├── RootView.swift           # 底部 Safari 风格工具栏、进度条、轻提示
    ├── WebHostView.swift        # WKWebView 嵌入、加载失败页
    ├── StartPageView.swift      # 起始页（问候、时钟、收藏、功能卡片）
    ├── TabsSheet.swift          # 标签页网格
    ├── OTAPanelView.swift       # OTA 控制台（Wi-Fi 升级 / 蓝牙 OTA）
    ├── OTAHTTP.swift            # 探测、上传（raw / multipart，进度、取消、自签证书）
    ├── BLEManager.swift         # CoreBluetooth 扫描、连接、服务/特征枚举、分包写入（内置蓝牙 OTA）
    ├── PermissionSheet.swift    # 权限与能力说明
    ├── Info.plist               # ATS 例外、本地网络 / 蓝牙 / 相机 / 麦克风权限文案
    └── Assets.xcassets          # AppIcon（1024x1024，脚本生成）与 AccentColor
.github/workflows/ios-ipa.yml    # 云端构建未签名 IPA
scripts/make-ios-icon.js         # 生成 1024 AppIcon（纯 Node）
scripts/validate-ios.py          # 本地静态校验（plist / JSON / Swift 括号平衡）
scripts/embed-ios-shim.js        # 把 webbluetooth-shim.js 内嵌成 WebBluetoothShim.swift
ios-xtool/webbluetooth-shim.js   # 注入脚本的 JS 源（唯一真源，改完运行 embed 脚本）
test/webbluetooth-shim.test.js   # 模拟原生桥测试注入脚本（Node，无需真机）
test/verify-ipa.py               # 解包校验最终 IPA（arm64 / 内嵌脚本 / Info.plist）
```

## 本地校验与测试（Windows 可跑）

```bash
npm run ios:icon       # 重新生成 1024x1024 图标
npm run ios:validate   # 校验 plist、资源 JSON、Swift 源文件结构
npm run ios:shim       # 修改 ios-xtool/webbluetooth-shim.js 后，重新生成两处 WebBluetoothShim.swift
npm run test:shim      # Node 模拟原生桥测试 Web Bluetooth 注入脚本（40 项断言）
npm run verify:ipa     # 解包检查 dist/AuroraOTA-unsigned.ipa
```

> 说明：以上校验只覆盖资源、结构与 JS 兼容层；Swift 原生侧由 WSL 里的 xtool 真实编译（见下），XcodeGen 工程（`ios/`）本身未在 macOS 上跑过 `xcodegen`/`xcodebuild`。真机行为（蓝牙权限弹窗、选择器交互、与真实车辆通信）需要安装后验证。

## 固件文件怎么放到手机上（iOS 版）

iOS 版的「我的 iPhone」里会出现应用自己的文件夹 **Aurora OTA**（`Info.plist` 已开启 `UIFileSharingEnabled` 与 `LSSupportsOpeningDocumentsInPlace`）：

1. 把固件 `.bin` / `.fw` / `.hex` / `.img` 放进这个文件夹，三种方式任选：
   - 手机「文件」App → 浏览 → 我的 iPhone → Aurora OTA → 把文件拷贝/移动进来；
   - 电脑用爱思助手 →「文件管理 / 应用游戏 → Aurora OTA → 导入文件」拖进去；
   - Mac/Windows 访达或 iTunes 的文件共享。
2. 回到应用 → 固件 OTA 控制台 →「点击选择固件文件」→ 左上角「浏览」→「我的 iPhone」→「Aurora OTA」→ 点选该固件；也可以从 iCloud 云盘或「下载项」里选。
3. 选好后卡片会显示文件名与大小（如 `1.50 MB · 已就绪`），日志出现「已选择固件 …」。

> 说明：系统文件选择器打开时默认停在「最近项目」，里面为空是正常的，点左上角「浏览」切换即可。iOS 版不再限制扩展名，任意文件都能选（≤64MB）；桌面版的 Windows 文件对话框也已去掉扩展名过滤。

## 修改 Bundle ID

编辑 `ios/project.yml` 中的 `PRODUCT_BUNDLE_IDENTIFIER`（默认 `com.aurora.otabrowser`），或在 Xcode 的 Signing 页面修改。免费 Apple ID 建议改成带个人后缀的唯一值，避免与已安装应用冲突。

## 已验证与未验证

- 已验证（WSL Ubuntu，xtool 1.26.0 + Darwin SDK epoch=4 / darwinTools 1.1.0 / oam 1.4.1）：
  - v1.2.0 用 `xtool dev build -c release --ipa` 编译通过（约 14 秒，唯一告警为 `WebHostView.swift:38` 未使用变量），产出 `Payload/AuroraOTA.app`（arm64 Mach-O，约 2.00 MB，链接 WebKit / CoreBluetooth / SwiftUI / UIKit / Combine / UniformTypeIdentifiers / Foundation）；XcodeGen 工程（`ios/`）本身未在 macOS 上跑过 `xcodegen`/`xcodebuild`。
  - `python test/verify-ipa.py` PASS：`dist/AuroraOTA-unsigned.ipa` 2,086,859 字节，sha256 `6bbd11202a1439eacf57f9e85fe517a1b5d1f8b077867ab6e3f05e9520025f58`；包内二进制含 `WebBluetoothBridge`、`BluetoothPickerViewController`、`BluetoothDeviceCell`、`auroraBLE`、`retrievePeripherals`、注入脚本片段（`class AuroraBluetooth extends EventTarget`、`Object.defineProperty(navigator, 'bluetooth'`、`characteristicvaluechanged` 等）与选择卡片文案（「正在扫描蓝牙设备…」「按信号强弱排序，点选要连接的设备」「只看匹配设备」「显示全部设备（」「重新扫描」「允许此网站以后与所选设备建立后台连接」）；Info.plist 版本 1.2.0 (3)、`CFBundleIdentifier=com.aurora.otabrowser`、`MinimumOSVersion=16.0`、蓝牙权限文案已更新；图标 1024×1024；zip 完整性通过。
  - `python scripts/validate-ios.py` PASS（14 个 Swift 文件括号平衡 / Info.plist / 资源 JSON）。
  - `node test/webbluetooth-shim.test.js` 41/41 通过：在 Node 中以模拟原生桥验证了网页实际使用的调用序列——`requestDevice(filters)` → `gatt.connect()` → `getPrimaryService`（Nordic 缺失回退 Ninebot）→ `getCharacteristic` → `writeValueWithResponse` / `writeValueWithoutResponse` / `writeValue` → `startNotifications` → `characteristicvaluechanged` 事件字节 → `readValue` → `getDevices`（含合并原生记住的已允许设备）/ 重连 / 断开事件，以及各类错误分支（NotFoundError / NotSupportedError / NetworkError / TypeError）。
  - 已抓取线上 `https://ninebotdebug.netlify.app` 的实际脚本（v0.9.6）并核对其 Web Bluetooth 调用面，全部落在注入脚本实现范围内；其「`'bluetooth' in navigator` → 未定义 `requestLEScan` 时回退 `requestDevice` 选择器」的判定与注入脚本设计一致。
- 未验证：真机签名安装与运行；iOS 首次蓝牙权限弹窗、选择卡片的实际渲染/点击/开关/实时刷新；与真实九号车辆的 BLE 连接、认证与刷写（本机无 Mac、无连接 iPhone、无车辆，无法代跑）。
