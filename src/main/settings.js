'use strict';

const fs = require('node:fs');
const path = require('node:path');

const DEFAULTS = {
  // 网页请求蓝牙设备时：true = 自动选择列表中的第一个设备；false = 弹出设备选择面板
  autoSelectBluetooth: true,
  // 允许访问局域网 / 本地网络（Wi-Fi OTA 的核心）
  allowLocalNetwork: true,
  // 自动放行所有网页权限请求（蓝牙 / 串口 / USB / HID / 定位 / 通知 / 媒体等）
  autoGrantPermissions: true,
};

function settingsFile(app) {
  return path.join(app.getPath('userData'), 'settings.json');
}

function loadSettings(app) {
  try {
    const raw = fs.readFileSync(settingsFile(app), 'utf8');
    const parsed = JSON.parse(raw);
    return { ...DEFAULTS, ...(parsed && typeof parsed === 'object' ? parsed : {}) };
  } catch {
    return { ...DEFAULTS };
  }
}

function saveSettings(app, settings) {
  try {
    const file = settingsFile(app);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, JSON.stringify(settings, null, 2), 'utf8');
    return true;
  } catch {
    return false;
  }
}

module.exports = { DEFAULTS, loadSettings, saveSettings };
