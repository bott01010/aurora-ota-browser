// 本文件由 scripts/embed-ios-shim.js 从 ios-xtool/webbluetooth-shim.js 自动生成，请勿手改。
// 修改 JS 后运行：node scripts/embed-ios-shim.js

enum WebBluetoothShim {
    static let source: String = #"""
/*
 * Aurora Web Bluetooth shim —— 注入到 WKWebView 的页面脚本。
 *
 * iOS 的 WKWebView 不提供 navigator.bluetooth，本脚本用 JS 实现 Web Bluetooth 的
 * 常用子集（requestDevice / GATT 连接 / 服务与特征 / 读写 / 通知），
 * 通过 window.webkit.messageHandlers.auroraBLE 转给原生 CoreBluetooth（WebBluetoothBridge.swift）。
 *
 * 设计约束：
 * - 不定义 requestLEScan，让网页走 requestDevice + 系统选择器路径；
 * - 仅当页面没有原生 navigator.bluetooth 时才注入；
 * - 错误统一映射成带 name 的 DOMException（AbortError / NotFoundError / NetworkError ...）。
 */
(function () {
  'use strict';

  var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.auroraBLE;
  if (!handler) return;
  if (window.__auroraBLE && window.__auroraBLE.__ready) return;

  try {
    if ('bluetooth' in navigator && navigator.bluetooth && typeof navigator.bluetooth.requestDevice === 'function') {
      return; // 已有原生 Web Bluetooth，不覆盖
    }
  } catch (e) {}

  var pending = {};
  var seq = 0;
  var deviceRegistry = {}; // deviceId -> AuroraDevice
  var charRegistry = {}; // "deviceId|service|char" -> AuroraCharacteristic
  var knownDeviceMap = {}; // 本次运行期间选过 / 已允许的设备，供 getDevices() 使用

  function makeError(name, message) {
    try {
      return new DOMException(message || name, name || 'UnknownError');
    } catch (e) {
      var err = new Error(message || name);
      err.name = name || 'UnknownError';
      return err;
    }
  }

  function toError(info) {
    return makeError((info && info.name) || 'UnknownError', (info && info.message) || '蓝牙操作失败');
  }

  function call(action, payload) {
    return new Promise(function (resolve, reject) {
      var id = ++seq;
      pending[id] = { resolve: resolve, reject: reject };
      var msg = payload || {};
      msg.id = id;
      msg.action = action;
      try {
        handler.postMessage(msg);
      } catch (e) {
        delete pending[id];
        reject(makeError('NotSupportedError', '无法与原生蓝牙桥通信：' + (e && e.message ? e.message : e)));
      }
    });
  }

  function canonUUID(value) {
    var s = String(value == null ? '' : value).trim().toLowerCase();
    if (s.indexOf('0x') === 0) s = s.slice(2);
    if (/^[0-9a-f]{4}$/.test(s)) return '0000' + s + '-0000-1000-8000-00805f9b34fb';
    if (/^[0-9a-f]{8}$/.test(s)) return s + '-0000-1000-8000-00805f9b34fb';
    if (/^[0-9a-f]{32}$/.test(s)) {
      return s.slice(0, 8) + '-' + s.slice(8, 12) + '-' + s.slice(12, 16) + '-' + s.slice(16, 20) + '-' + s.slice(20);
    }
    return s;
  }

  function toUint8(value) {
    if (value != null) {
      if (typeof ArrayBuffer !== 'undefined') {
        if (value instanceof ArrayBuffer) return new Uint8Array(value);
        if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
      }
    }
    throw new TypeError('写入值必须是 ArrayBuffer 或 ArrayBufferView');
  }

  function bytesToBase64(u8) {
    var s = '';
    var chunk = 0x8000;
    for (var i = 0; i < u8.length; i += chunk) {
      s += String.fromCharCode.apply(null, u8.subarray(i, Math.min(i + chunk, u8.length)));
    }
    return btoa(s);
  }

  function base64ToBytes(b64) {
    var bin = atob(b64 || '');
    var out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  function fire(target, type) {
    var ev;
    try {
      ev = new Event(type);
    } catch (e) {
      ev = document.createEvent('Event');
      ev.initEvent(type, false, false);
    }
    target.dispatchEvent(ev);
  }

  class AuroraBluetooth extends EventTarget {
    constructor() {
      super();
    }

    getAvailability() {
      return call('availability').then(function (r) {
        return !!(r && r.available);
      });
    }

    getDevices() {
      function sessionDevices() {
        return Object.keys(knownDeviceMap).map(function (id) {
          return knownDeviceMap[id];
        });
      }
      // 合并本次会话选过的设备，以及原生按站点记住的「已允许后台连接」设备
      return call('getDevices')
        .then(function (r) {
          var list = (r && r.devices) || [];
          for (var i = 0; i < list.length; i++) {
            var info = list[i] || {};
            if (!info.id) continue;
            if (!knownDeviceMap[info.id]) {
              var dev = new AuroraDevice(info.id, info.name || '');
              deviceRegistry[info.id] = dev;
              knownDeviceMap[info.id] = dev;
            }
          }
          return sessionDevices();
        })
        .catch(function () {
          return sessionDevices();
        });
    }

    requestDevice(options) {
      options = options || {};
      var acceptAll = !!options.acceptAllDevices;
      var filters = [];
      if (Array.isArray(options.filters)) {
        for (var i = 0; i < options.filters.length; i++) {
          var f = options.filters[i] || {};
          var clean = {};
          if (typeof f.name === 'string') clean.name = f.name;
          if (typeof f.namePrefix === 'string') clean.namePrefix = f.namePrefix;
          if (Array.isArray(f.services)) clean.services = f.services.map(canonUUID);
          filters.push(clean);
        }
      }
      if (!acceptAll && filters.length === 0) {
        return Promise.reject(
          new TypeError("Failed to execute 'requestDevice' on 'Bluetooth': Either 'filters' should contain a valid filter, or 'acceptAllDevices' must be true.")
        );
      }
      return call('requestDevice', { acceptAllDevices: acceptAll, filters: filters }).then(function (info) {
        var id = info.id;
        var dev = deviceRegistry[id];
        if (!dev) {
          dev = new AuroraDevice(id, info.name || '');
          deviceRegistry[id] = dev;
        } else if (info.name) {
          dev._setName(info.name);
        }
        knownDeviceMap[id] = dev;
        return dev;
      });
    }
  }

  class AuroraDevice extends EventTarget {
    constructor(id, name) {
      super();
      this.id = id;
      this._name = name || '';
      this.gatt = new AuroraGATTServer(this);
    }

    get name() {
      return this._name;
    }

    _setName(name) {
      this._name = name || '';
    }
  }

  class AuroraGATTServer {
    constructor(device) {
      this.device = device;
      this._connected = false;
      this._services = {};
    }

    get connected() {
      return this._connected;
    }

    _require() {
      if (!this._connected) throw makeError('NetworkError', 'GATT 连接已断开，请重新连接设备');
    }

    connect() {
      var self = this;
      return call('connect', { deviceId: self.device.id }).then(function () {
        self._connected = true;
        self._services = {};
        return self;
      });
    }

    disconnect() {
      var self = this;
      self._connected = false;
      self._services = {};
      return call('disconnect', { deviceId: self.device.id }).then(
        function () {},
        function () {}
      );
    }

    _onDisconnected() {
      this._connected = false;
      this._services = {};
      fire(this.device, 'gattserverdisconnected');
    }

    getPrimaryService(service) {
      var self = this;
      var uuid = canonUUID(service);
      try {
        self._require();
      } catch (e) {
        return Promise.reject(e);
      }
      if (self._services[uuid]) return Promise.resolve(self._services[uuid]);
      return call('getPrimaryService', { deviceId: self.device.id, service: uuid }).then(function (info) {
        return self._service((info && info.uuid) || uuid);
      });
    }

    getPrimaryServices(service) {
      var self = this;
      try {
        self._require();
      } catch (e) {
        return Promise.reject(e);
      }
      var payload = { deviceId: self.device.id };
      if (service !== undefined) payload.service = canonUUID(service);
      return call('getPrimaryServices', payload).then(function (info) {
        var list = (info && info.services) || [];
        var out = [];
        for (var i = 0; i < list.length; i++) {
          var su = list[i].uuid;
          if (payload.service && su !== payload.service) continue;
          out.push(self._service(su));
        }
        return out;
      });
    }

    _service(uuid) {
      var key = canonUUID(uuid);
      if (!this._services[key]) this._services[key] = new AuroraService(this, key);
      return this._services[key];
    }
  }

  class AuroraService {
    constructor(server, uuid) {
      this.device = server.device;
      this.uuid = uuid;
      this.isPrimary = true;
      this._server = server;
      this._chars = {};
    }

    getCharacteristic(characteristic) {
      var self = this;
      var uuid = canonUUID(characteristic);
      try {
        self._server._require();
      } catch (e) {
        return Promise.reject(e);
      }
      if (self._chars[uuid]) return Promise.resolve(self._chars[uuid]);
      return call('getCharacteristic', {
        deviceId: self.device.id,
        service: self.uuid,
        characteristic: uuid
      }).then(function (info) {
        return self._char((info && info.uuid) || uuid, (info && info.properties) || {});
      });
    }

    getCharacteristics(characteristic) {
      var self = this;
      try {
        self._server._require();
      } catch (e) {
        return Promise.reject(e);
      }
      var payload = { deviceId: self.device.id, service: self.uuid };
      if (characteristic !== undefined) payload.characteristic = canonUUID(characteristic);
      return call('getCharacteristics', payload).then(function (info) {
        var list = (info && info.characteristics) || [];
        var out = [];
        for (var i = 0; i < list.length; i++) {
          var cu = list[i].uuid;
          if (payload.characteristic && cu !== payload.characteristic) continue;
          out.push(self._char(cu, list[i].properties || {}));
        }
        return out;
      });
    }

    _char(uuid, properties) {
      var key = canonUUID(uuid);
      if (!this._chars[key]) {
        var c = new AuroraCharacteristic(this, key, properties);
        this._chars[key] = c;
        charRegistry[this.device.id + '|' + this.uuid + '|' + key] = c;
      }
      return this._chars[key];
    }
  }

  class AuroraCharacteristic extends EventTarget {
    constructor(service, uuid, properties) {
      super();
      this.service = service;
      this.uuid = uuid;
      this.properties = properties || {};
      this.value = null;
      this._notifying = false;
    }

    _requireConnected() {
      this.service._server._require();
    }

    readValue() {
      var self = this;
      try {
        self._requireConnected();
      } catch (e) {
        return Promise.reject(e);
      }
      if (!self.properties.read) return Promise.reject(makeError('NotSupportedError', 'GATT 特征不支持读取'));
      return call('read', {
        deviceId: self.service.device.id,
        service: self.service.uuid,
        characteristic: self.uuid
      }).then(function (info) {
        var bytes = base64ToBytes((info && info.valueBase64) || '');
        self.value = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
        return self.value;
      });
    }

    writeValue(value) {
      if (this.properties.write) return this.writeValueWithResponse(value);
      if (this.properties.writeWithoutResponse) return this.writeValueWithoutResponse(value);
      return Promise.reject(makeError('NotSupportedError', 'GATT 特征不支持写入'));
    }

    writeValueWithResponse(value) {
      return this._write(value, true);
    }

    writeValueWithoutResponse(value) {
      return this._write(value, false);
    }

    _write(value, withResponse) {
      var self = this;
      var bytes;
      try {
        bytes = toUint8(value);
        self._requireConnected();
      } catch (e) {
        return Promise.reject(e);
      }
      if (withResponse && !self.properties.write) {
        return Promise.reject(makeError('NotSupportedError', 'GATT 特征不支持带响应写入'));
      }
      if (!withResponse && !self.properties.writeWithoutResponse) {
        return Promise.reject(makeError('NotSupportedError', 'GATT 特征不支持无响应写入'));
      }
      if (bytes.length === 0) return Promise.reject(new TypeError('写入的数据不能为空'));
      return call('write', {
        deviceId: self.service.device.id,
        service: self.service.uuid,
        characteristic: self.uuid,
        valueBase64: bytesToBase64(bytes),
        withResponse: withResponse
      }).then(function () {});
    }

    startNotifications() {
      return this._setNotify(true);
    }

    stopNotifications() {
      return this._setNotify(false);
    }

    _setNotify(enabled) {
      var self = this;
      try {
        self._requireConnected();
      } catch (e) {
        return Promise.reject(e);
      }
      if (enabled && !(self.properties.notify || self.properties.indicate)) {
        return Promise.reject(makeError('NotSupportedError', 'GATT 特征不支持通知'));
      }
      return call('setNotify', {
        deviceId: self.service.device.id,
        service: self.service.uuid,
        characteristic: self.uuid,
        enabled: !!enabled
      }).then(function () {
        self._notifying = !!enabled;
        return self;
      });
    }

    _onValue(bytes) {
      this.value = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
      fire(this, 'characteristicvaluechanged');
    }
  }

  function receive(message) {
    if (!message) return;
    if (message.event) {
      if (message.event === 'valuechanged') {
        var key =
          message.deviceId + '|' + canonUUID(message.service) + '|' + canonUUID(message.characteristic);
        var ch = charRegistry[key];
        if (ch) ch._onValue(base64ToBytes(message.valueBase64));
      } else if (message.event === 'disconnected') {
        var dev = deviceRegistry[message.deviceId];
        if (dev && dev.gatt) dev.gatt._onDisconnected();
      }
      return;
    }
    var entry = pending[message.id];
    if (!entry) return;
    delete pending[message.id];
    if (message.ok) entry.resolve(message.result);
    else entry.reject(toError(message.error));
  }

  var bluetoothInstance = new AuroraBluetooth();
  var bridge = { __ready: true, _receive: receive };

  window.__auroraBLE = bridge;
  try {
    Object.defineProperty(navigator, 'bluetooth', {
      configurable: true,
      enumerable: true,
      get: function () {
        return bluetoothInstance;
      }
    });
  } catch (e) {
    try {
      navigator.bluetooth = bluetoothInstance;
    } catch (e2) {}
  }
})();
"""#
}
