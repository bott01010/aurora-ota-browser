'use strict';

/**
 * 权限自动放行模块
 * ------------------------------------------------------------
 * 为“固件 OTA 浏览器”专门打开 Chromium 的权限闸门：
 *  - 通用权限请求 / 权限检查：全部放行（蓝牙、串口、USB、HID、定位、通知、媒体、本地网络等）
 *  - Web Bluetooth：接管 select-bluetooth-device 设备选择，可自动选第一个设备或交给界面弹窗选择
 *  - Web Serial / WebUSB / WebHID：接管设备选择事件，自动选择第一个可用设备，并持久放行设备权限
 *  - 蓝牙配对：自动确认（免去系统配对弹窗），方便 BLE OTA
 */

const LABELS = {
  bluetooth: '蓝牙',
  serial: '串口',
  usb: 'USB',
  hid: 'HID',
  'local-network-access': '本地网络',
  'local-network': '本地网络',
  geolocation: '定位',
  notifications: '通知',
  media: '摄像头 / 麦克风',
  'display-capture': '屏幕录制',
  'clipboard-read': '读取剪贴板',
  'clipboard-sanitized-write': '写入剪贴板',
  midi: 'MIDI',
  midiSysex: 'MIDI SysEx',
  fullscreen: '全屏',
  pointerLock: '指针锁定',
  openExternal: '打开外部应用',
  fileSystem: '文件系统',
  'speaker-selection': '扬声器选择',
  'storage-access': '存储访问',
  'top-level-storage-access': '顶层存储访问',
  'window-management': '窗口管理',
  keyboardLock: '键盘锁定',
  'idle-detection': '空闲检测',
  'background-sync': '后台同步',
  sensors: '传感器',
  nfc: 'NFC',
  unknown: '其他权限',
};

function labelFor(permission) {
  return LABELS[permission] || permission;
}

function safeOrigin(url) {
  if (!url) return '未知来源';
  try {
    const u = new URL(url);
    if (u.origin && u.origin !== 'null') return u.origin;
    // file:// 等无 origin 的页面（例如浏览器外壳自身）
    if (u.protocol === 'file:') return '浏览器内置页面';
    return url;
  } catch {
    return url || '未知来源';
  }
}

function setupPermissions({ sessions, getSettings, emit }) {
  const log = [];
  let seq = 0;
  const lastLogged = new Map();
  let bleSession = null;

  function pushLog(permission, origin, detail) {
    const entry = {
      id: ++seq,
      permission,
      label: labelFor(permission),
      origin: safeOrigin(origin),
      detail: detail || '',
      at: Date.now(),
    };
    log.unshift(entry);
    if (log.length > 120) log.pop();
    try {
      emit('permissions:event', entry);
    } catch {
      /* 窗口尚未就绪时忽略 */
    }
    return entry;
  }

  function pushLogThrottled(permission, origin, detail) {
    const key = `${permission}|${safeOrigin(origin)}`;
    const now = Date.now();
    if (lastLogged.has(key) && now - lastLogged.get(key) < 1500) return null;
    lastLogged.set(key, now);
    return pushLog(permission, origin, detail);
  }

  const decisions = [];

  for (const ses of sessions) {
    if (!ses) continue;

    // 1) 权限检查：Web API 先查这一步，必须返回 true
    ses.setPermissionCheckHandler((webContents, permission, requestingOrigin) => {
      const allowed = getSettings().autoGrantPermissions !== false;
      return allowed;
    });

    // 2) 权限请求：实际发起请求时自动同意
    ses.setPermissionRequestHandler((webContents, permission, callback, details) => {
      const origin =
        safeOrigin(
          (details && (details.requestingUrl || details.requestingOrigin)) ||
            (webContents && webContents.getURL && webContents.getURL()) ||
            ''
        ) || 'unknown';
      const allowed = getSettings().autoGrantPermissions !== false;
      if (allowed) {
        pushLogThrottled(permission, origin, `自动放行 · ${labelFor(permission)}`);
      }
      callback(allowed);
    });

    // 3) 设备权限：串口 / USB / HID 持久放行（不用每次重新授权）
    try {
      ses.setDevicePermissionHandler((details) => {
        if (!details) return false;
        return getSettings().autoGrantPermissions !== false;
      });
    } catch {
      /* 旧版本 Electron 可能没有该 API */
    }

    // 4) 蓝牙配对：自动确认
    try {
      ses.setBluetoothPairingHandler((details, callback) => {
        const origin = safeOrigin((details && details.frame && details.frame.url) || 'bluetooth');
        pushLogThrottled('bluetooth', origin, '蓝牙配对已自动确认');
        callback({ confirmed: true });
      });
    } catch {
      /* 非 Windows/Linux 或旧版本忽略 */
    }

    // 5) Web Serial：自动选择第一个串口（优先 USB 串口）
    ses.on('select-serial-port', (event, portList, webContents, callback) => {
      event.preventDefault();
      const ports = Array.isArray(portList) ? portList : [];
      const preferred =
        ports.find((p) => p && (p.vendorId || p.usbDriverName || p.serialNumber)) || ports[0];
      const origin = safeOrigin(webContents && webContents.getURL && webContents.getURL());
      if (preferred) {
        const name = preferred.displayName || preferred.portName || '串口设备';
        pushLog('serial', origin, `已自动选择串口：${name}`);
        callback(preferred.portId);
      } else {
        pushLog('serial', origin, '未发现可用串口');
        callback('');
      }
    });

    // 6) WebUSB：自动选择第一个设备
    ses.on('select-usb-device', (event, details, callback) => {
      event.preventDefault();
      const list = (details && details.deviceList) || [];
      const picked = list[0];
      const origin = safeOrigin((details && details.frame && details.frame.url) || '');
      if (picked) {
        pushLog('usb', origin, `已自动选择 USB 设备：${picked.name || picked.deviceId || 'USB 设备'}`);
        callback(picked.deviceId);
      } else {
        pushLog('usb', origin, '未发现可用 USB 设备');
        callback();
      }
    });

    // 7) WebHID：自动选择第一个设备
    ses.on('select-hid-device', (event, details, callback) => {
      event.preventDefault();
      const list = (details && details.deviceList) || [];
      const picked = list[0];
      const origin = safeOrigin((details && details.frame && details.frame.url) || '');
      if (picked) {
        pushLog('hid', origin, `已自动选择 HID 设备：${picked.name || picked.deviceId || 'HID 设备'}`);
        callback(picked.deviceId);
      } else {
        pushLog('hid', origin, '未发现可用 HID 设备');
        callback();
      }
    });
  }

  // 8) Web Bluetooth：设备选择（每个 webContents 都会触发，由 main.js 转发到这里）
  function handleSelectBluetooth(webContents, event, deviceList, callback) {
    event.preventDefault();
    const origin = safeOrigin(webContents && webContents.getURL && webContents.getURL());
    const list = (Array.isArray(deviceList) ? deviceList : []).map((d) => ({
      deviceId: d.deviceId,
      deviceName: d.deviceName || '未命名蓝牙设备',
    }));

    pushLogThrottled('bluetooth', origin, `网页请求蓝牙设备（发现 ${list.length} 个）`);

    if (getSettings().autoSelectBluetooth && list.length > 0) {
      // 自动选择第一个设备（网页通常已经用 filters / optionalServices 过滤过）
      const first = list[0];
      bleSession = null;
      try {
        emit('ble:resolved', {});
      } catch {
        /* ignore */
      }
      pushLog('bluetooth', origin, `已自动选择蓝牙设备：${first.deviceName}`);
      try {
        emit('ble:auto-selected', { deviceName: first.deviceName, origin });
      } catch {
        /* ignore */
      }
      callback(first.deviceId);
      return;
    }

    // 手动选择：把列表交给界面弹窗；后续扫描到新设备会再次触发本函数并刷新列表
    bleSession = { callback, origin, list };
    try {
      emit('ble:devices', {
        list,
        origin,
        searching: list.length === 0,
      });
    } catch {
      /* ignore */
    }
  }

  function selectBluetooth(deviceId) {
    if (!bleSession) return false;
    const { callback, origin } = bleSession;
    bleSession = null;
    pushLog('bluetooth', origin, `已手动选择蓝牙设备`);
    try {
      emit('ble:resolved', {});
    } catch {
      /* ignore */
    }
    callback(deviceId);
    return true;
  }

  function cancelBluetooth() {
    if (!bleSession) return false;
    const { callback, origin } = bleSession;
    bleSession = null;
    pushLog('bluetooth', origin, '已取消蓝牙设备选择');
    try {
      emit('ble:resolved', {});
    } catch {
      /* ignore */
    }
    callback('');
    return true;
  }

  return {
    handleSelectBluetooth,
    selectBluetooth,
    cancelBluetooth,
    getLog: () => log.slice(0, 30),
    labels: LABELS,
  };
}

module.exports = { setupPermissions, LABELS, labelFor };
