'use strict';

const {
  app,
  BrowserWindow,
  ipcMain,
  session,
  shell,
  nativeTheme,
} = require('electron');
const path = require('node:path');
const fs = require('node:fs');

const { loadSettings, saveSettings } = require('./settings');
const { setupPermissions } = require('./permissions');
const ota = require('./ota');

const APP_NAME = 'Aurora OTA 浏览器';
const SMOKE = process.env.AURORA_SMOKE === '1';

let mainWindow = null;
let settings = null;
let permissions = null;
let localServer = null;
const uploads = new Map();

app.setName(APP_NAME);

// 冒烟测试时把 userData 隔离到测试目录，不污染真实用户配置
if (SMOKE) {
  const smokeUserData = path.join(__dirname, '../../test/artifacts/userData');
  fs.mkdirSync(smokeUserData, { recursive: true });
  app.setPath('userData', smokeUserData);
}

// ---------------------------------------------------------------------------
// Chromium 启动开关：放行私有网络 / 混合内容（本地 Wi-Fi OTA 场景）
// ---------------------------------------------------------------------------
app.commandLine.appendSwitch(
  'disable-features',
  [
    'BlockInsecurePrivateNetworkRequests',
    'PrivateNetworkAccessRespectPreflightResults',
    'PrivateNetworkAccessSendPreflights',
    'LocalNetworkAccessChecks',
  ].join(',')
);
// 允许 HTTPS 网页向局域网 http 设备发起请求（混合内容豁免，本地 Wi-Fi OTA 场景）
app.commandLine.appendSwitch('allow-running-insecure-content');

// ---------------------------------------------------------------------------
// 工具函数
// ---------------------------------------------------------------------------
function isPrivateHost(hostname) {
  if (!hostname) return false;
  const h = hostname.toLowerCase().replace(/^\[|\]$/g, '');
  if (h === 'localhost' || h === '127.0.0.1' || h === '::1' || h === '0.0.0.0') return true;
  if (/^10\./.test(h)) return true;
  if (/^192\.168\./.test(h)) return true;
  if (/^172\.(1[6-9]|2\d|3[01])\./.test(h)) return true;
  if (/^169\.254\./.test(h)) return true;
  if (/\.local$/.test(h)) return true;
  return false;
}

function sendToChrome(channel, ...args) {
  if (mainWindow && !mainWindow.isDestroyed() && mainWindow.webContents && !mainWindow.webContents.isDestroyed()) {
    mainWindow.webContents.send(channel, ...args);
  }
}

function sendShortcut(action) {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  // 把焦点从网页内容切回浏览器外壳，Ctrl+L / Ctrl+T 之类快捷键才能输入到地址栏
  try {
    mainWindow.webContents.focus();
  } catch {
    /* ignore */
  }
  sendToChrome('shortcut', action);
}

function attachWebShortcuts(contents) {
  contents.on('before-input-event', (event, input) => {
    if (!input || input.type !== 'keyDown') return;
    const key = String(input.key || '');
    const lower = key.toLowerCase();
    const ctrl = !!input.control || !!input.meta;
    let action = null;

    if (ctrl && !input.shift && lower === 't') action = 'new-tab';
    else if (ctrl && !input.shift && lower === 'w') action = 'close-tab';
    else if (ctrl && lower === 'l') action = 'focus-address';
    else if ((ctrl && lower === 'r') || key === 'F5') action = 'reload';
    else if ((ctrl && lower === 'h') || (input.alt && key === 'Home')) action = 'home';
    else if (input.alt && key === 'ArrowLeft') action = 'back';
    else if (input.alt && key === 'ArrowRight') action = 'forward';
    else if (ctrl && key === 'Tab') action = input.shift ? 'prev-tab' : 'next-tab';
    else if (ctrl && lower === 'j') action = 'toggle-ota';
    else if (ctrl && lower === 'k') action = 'focus-address';
    else if (key === 'F12' || (ctrl && input.shift && lower === 'i')) action = 'devtools';

    if (!action) return;
    event.preventDefault();
    sendShortcut(action);
  });
}

// ---------------------------------------------------------------------------
// 证书：只对本地 / 局域网主机放行自签名证书
// ---------------------------------------------------------------------------
app.on('certificate-error', (event, webContents, url, error, certificate, callback) => {
  try {
    const u = new URL(url);
    if (isPrivateHost(u.hostname)) {
      event.preventDefault();
      callback(true);
      return;
    }
  } catch {
    /* ignore */
  }
  callback(false);
});

// ---------------------------------------------------------------------------
// webContents 生命周期：快捷键、蓝牙设备选择、新窗口转标签页
// ---------------------------------------------------------------------------
app.on('web-contents-created', (event, contents) => {
  attachWebShortcuts(contents);

  const type = contents.getType();

  if (type === 'webview') {
    // 网页里 window.open / target=_blank → 在当前浏览器新开标签页
    contents.setWindowOpenHandler(({ url }) => {
      if (/^https?:\/\//i.test(url)) {
        sendToChrome('tabs:open', url);
      }
      return { action: 'deny' };
    });
  }

  if (type === 'window' && contents === (mainWindow && mainWindow.webContents)) {
    contents.setWindowOpenHandler(() => ({ action: 'deny' }));
  }

  // Web Bluetooth 设备选择：必须由每个 webContents 接管，否则默认取消所有蓝牙请求
  contents.on('select-bluetooth-device', (evt, deviceList, callback) => {
    if (permissions) permissions.handleSelectBluetooth(contents, evt, deviceList, callback);
  });

  if (process.env.AURORA_DEBUG === '1') {
    contents.on('console-message', (...args) => {
      const first = args[0];
      if (first && typeof first === 'object' && 'message' in first) {
        console.log(`[renderer:${type}] ${first.message}`);
      } else {
        console.log(`[renderer:${type}] ${args[2]}`);
      }
    });
  }
});

// ---------------------------------------------------------------------------
// IPC
// ---------------------------------------------------------------------------
function registerIpc() {
  ipcMain.handle('app:info', () => ({
    name: APP_NAME,
    version: app.getVersion(),
    electron: process.versions.electron,
    chrome: process.versions.chrome,
    node: process.versions.node,
    platform: process.platform,
    localBase: ota.getInfo().baseUrl,
    localPort: ota.getInfo().port,
    userData: app.getPath('userData'),
    smoke: SMOKE,
  }));

  ipcMain.on('window:minimize', () => mainWindow && mainWindow.minimize());
  ipcMain.on('window:toggle-maximize', () => {
    if (!mainWindow) return;
    if (mainWindow.isMaximized()) mainWindow.unmaximize();
    else mainWindow.maximize();
  });
  ipcMain.on('window:close', () => mainWindow && mainWindow.close());
  ipcMain.handle('window:is-maximized', () => !!(mainWindow && mainWindow.isMaximized()));

  ipcMain.handle('settings:get', () => ({ ...settings }));
  ipcMain.handle('settings:set', (event, patch) => {
    if (patch && typeof patch === 'object') {
      settings = { ...settings, ...patch };
      saveSettings(app, settings);
      sendToChrome('settings:changed', { ...settings });
    }
    return { ...settings };
  });

  ipcMain.handle('permissions:recent', () => (permissions ? permissions.getLog() : []));

  ipcMain.on('ble:select', (event, deviceId) => {
    if (permissions) permissions.selectBluetooth(deviceId);
  });
  ipcMain.on('ble:cancel', () => {
    if (permissions) permissions.cancelBluetooth();
  });

  ipcMain.handle('ota:probe', async (event, url) => ota.probeDevice(String(url || '')));

  ipcMain.handle('ota:upload', async (event, payload) => {
    const data = payload && typeof payload === 'object' ? payload : {};
    const id = String(data.id || `up-${Date.now()}`);
    const cancel = { aborted: false };
    uploads.set(id, cancel);
    try {
      const result = await ota.uploadFirmware(
        {
          url: String(data.url || ''),
          method: String(data.method || 'POST'),
          mode: data.mode === 'form' ? 'form' : 'raw',
          field: String(data.field || 'firmware'),
          filename: String(data.filename || 'firmware.bin'),
          bytes: data.bytes,
        },
        {
          cancel,
          onProgress: (info) => {
            if (!event.sender.isDestroyed()) {
              event.sender.send('ota:progress', { id, ...info });
            }
          },
        }
      );
      return { id, ...result };
    } catch (err) {
      return { id, ok: false, error: (err && err.message) || '上传失败' };
    } finally {
      uploads.delete(id);
    }
  });

  ipcMain.on('ota:cancel', (event, id) => {
    if (id && uploads.has(id)) uploads.get(id).aborted = true;
    else uploads.forEach((c) => (c.aborted = true));
  });

  ipcMain.on('shell:open-devtools', () => {
    if (mainWindow) mainWindow.webContents.openDevTools({ mode: 'detach' });
  });
}

// ---------------------------------------------------------------------------
// 创建窗口
// ---------------------------------------------------------------------------
function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1320,
    height: 860,
    minWidth: 1020,
    minHeight: 680,
    show: false,
    frame: false,
    backgroundColor: '#e9e4f4',
    title: APP_NAME,
    icon: path.join(__dirname, '../../assets/icon.png'),
    webPreferences: {
      preload: path.join(__dirname, '../preload/chrome.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
      webviewTag: true,
      spellcheck: false,
    },
  });

  // 安全加固：网页（webview）一律不允许注入 preload / node，保持沙箱化
  mainWindow.webContents.on('will-attach-webview', (event, webPreferences, params) => {
    delete webPreferences.preload;
    webPreferences.nodeIntegration = false;
    webPreferences.contextIsolation = true;
    webPreferences.webSecurity = true;
    const src = params.src || '';
    if (src && src !== 'about:blank' && !/^https?:\/\//i.test(src)) {
      // 只允许 http/https 页面（起始页由浏览器外壳自己渲染）
      event.preventDefault();
    }
  });

  mainWindow.once('ready-to-show', () => {
    mainWindow.show();
  });

  mainWindow.on('maximize', () => sendToChrome('window:maximized', true));
  mainWindow.on('unmaximize', () => sendToChrome('window:maximized', false));
  mainWindow.on('enter-full-screen', () => sendToChrome('window:maximized', true));
  mainWindow.on('leave-full-screen', () => sendToChrome('window:maximized', false));

  mainWindow.on('closed', () => {
    mainWindow = null;
  });

  mainWindow.webContents.on('will-navigate', (event, url) => {
    if (!url.startsWith('file://')) event.preventDefault();
  });

  mainWindow.loadFile(path.join(__dirname, '../renderer/index.html'));
}

// ---------------------------------------------------------------------------
// 启动
// ---------------------------------------------------------------------------
app.whenReady().then(async () => {
  app.setAppUserModelId('com.aurora.ota.browser');
  nativeTheme.themeSource = 'light';

  settings = loadSettings(app);
  permissions = setupPermissions({
    sessions: [session.defaultSession, session.fromPartition('persist:aurora')],
    getSettings: () => settings,
    emit: (channel, payload) => sendToChrome(channel, payload),
  });

  localServer = await ota.startLocalServer({
    pagesDir: path.join(__dirname, '../local-pages'),
    preferredPort: 47800,
  });

  registerIpc();
  createWindow();

  let smokeBlePick = { called: false, picked: '', prevented: false };

  global.__auroraTest = {
    getWindow: () => mainWindow,
    getInfo: () => ({
      ...ota.getInfo(),
      settings: { ...settings },
      permissionsLog: permissions.getLog(),
    }),
    // 仅测试用：绕过 Chromium 扫描，直接把设备列表喂给权限模块，验证自动/手动蓝牙选择链路
    simulateBle: (devices) => {
      smokeBlePick = { called: false, picked: '', prevented: false };
      permissions.handleSelectBluetooth(
        mainWindow.webContents,
        {
          preventDefault() {
            smokeBlePick.prevented = true;
          },
        },
        devices || [],
        (deviceId) => {
          smokeBlePick.called = true;
          smokeBlePick.picked = deviceId;
        }
      );
      return { ...smokeBlePick };
    },
    getSmokeBlePick: () => ({ ...smokeBlePick }),
  };

  if (SMOKE) {
    // 冒烟测试驱动脚本（与主进程同进程运行）
    require('../../test/smoke-runner');
  }

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  ota.stopLocalServer();
  if (process.platform !== 'darwin') app.quit();
});

app.on('before-quit', () => {
  ota.stopLocalServer();
});

// 避免未捕获异常导致进程静默卡死：打印后继续
process.on('uncaughtException', (err) => {
  console.error('[main] uncaughtException:', err);
});
