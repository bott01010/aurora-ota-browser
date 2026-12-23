'use strict';

const { contextBridge, ipcRenderer } = require('electron');

/** 把 ipcRenderer.on 包装成返回取消订阅函数的订阅接口 */
function subscribe(channel, callback) {
  const listener = (_event, payload) => {
    try {
      callback(payload);
    } catch (err) {
      console.error(`[preload] ${channel} handler error`, err);
    }
  };
  ipcRenderer.on(channel, listener);
  return () => ipcRenderer.removeListener(channel, listener);
}

contextBridge.exposeInMainWorld('aurora', {
  app: {
    info: () => ipcRenderer.invoke('app:info'),
  },
  window: {
    minimize: () => ipcRenderer.send('window:minimize'),
    toggleMaximize: () => ipcRenderer.send('window:toggle-maximize'),
    close: () => ipcRenderer.send('window:close'),
    isMaximized: () => ipcRenderer.invoke('window:is-maximized'),
    onMaximized: (cb) => subscribe('window:maximized', cb),
  },
  settings: {
    get: () => ipcRenderer.invoke('settings:get'),
    set: (patch) => ipcRenderer.invoke('settings:set', patch),
    onChanged: (cb) => subscribe('settings:changed', cb),
  },
  permissions: {
    recent: () => ipcRenderer.invoke('permissions:recent'),
    onEvent: (cb) => subscribe('permissions:event', cb),
  },
  ble: {
    select: (deviceId) => ipcRenderer.send('ble:select', deviceId),
    cancel: () => ipcRenderer.send('ble:cancel'),
    onDevices: (cb) => subscribe('ble:devices', cb),
    onResolved: (cb) => subscribe('ble:resolved', cb),
    onAutoSelected: (cb) => subscribe('ble:auto-selected', cb),
  },
  ota: {
    probe: (url) => ipcRenderer.invoke('ota:probe', url),
    upload: (payload) => ipcRenderer.invoke('ota:upload', payload),
    cancel: (id) => ipcRenderer.send('ota:cancel', id),
    onProgress: (cb) => subscribe('ota:progress', cb),
  },
  tabs: {
    onOpen: (cb) => subscribe('tabs:open', cb),
    onShortcut: (cb) => subscribe('shortcut', cb),
  },
});
