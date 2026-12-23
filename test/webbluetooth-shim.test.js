#!/usr/bin/env node
'use strict';

/**
 * 在 Node 里用模拟原生桥测试 ios-xtool/webbluetooth-shim.js：
 * 覆盖《九号调试》页面实际用到的 Web Bluetooth 调用序列
 * （requestDevice(filters) → gatt.connect → getPrimaryService → getCharacteristic →
 *   writeValueWithResponse / writeValueWithoutResponse → startNotifications → 事件 → 断开）。
 *
 * 运行：node test/webbluetooth-shim.test.js
 */
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const root = path.resolve(__dirname, '..');
const shimSource = fs.readFileSync(path.join(root, 'ios-xtool', 'webbluetooth-shim.js'), 'utf8');

let total = 0;
let failed = 0;
function check(name, cond, detail) {
  total++;
  if (cond) {
    console.log('  PASS ' + name);
  } else {
    failed++;
    console.log('  FAIL ' + name + (detail ? ' :: ' + detail : ''));
  }
}

// ---------------------------------------------------------------------------
// 模拟设备与原生桥
// ---------------------------------------------------------------------------
const SVC_NORDIC = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';
const SVC_NINEBOT = '6e400001-0000-0000-006e-696e65626f74';
const TX_NB = '6e400002-0000-0000-006e-696e65626f74';
const RX_NB = '6e400003-0000-0000-006e-696e65626f74';
const READ_CHAR = '6e400010-0000-0000-006e-696e65626f74';
const DEVICE_ID = '11111111-2222-3333-4444-555555555555';
const DEVICE_NAME = '0WDAB2422J3513';

const propsOf = {
  [TX_NB]: { broadcast: false, read: false, writeWithoutResponse: true, write: true, notify: false, indicate: false },
  [RX_NB]: { broadcast: false, read: false, writeWithoutResponse: false, write: false, notify: true, indicate: false },
  [READ_CHAR]: { broadcast: false, read: true, writeWithoutResponse: false, write: false, notify: false, indicate: false },
};

const native = {
  calls: [],
  connected: false,
  services: {},
  notify: {},
};

function ok(id, result) {
  return { id, ok: true, result: result === undefined ? null : result };
}
function err(id, name, message) {
  return { id, ok: false, error: { name, message } };
}

let ctx;
const pageTimers = [];

function deliver(message) {
  if (!ctx.window.__auroraBLE) throw new Error('shim 未安装');
  ctx.window.__auroraBLE._receive(message);
}

function respond(msg) {
  const id = msg.id;
  switch (msg.action) {
    case 'availability':
      return ok(id, { available: true });
    case 'getDevices':
      return ok(id, { devices: native.allowedDevices || [] });
    case 'requestDevice': {
      if (!msg.acceptAllDevices && (!msg.filters || msg.filters.length === 0)) {
        return err(id, 'TypeError', 'missing filters');
      }
      return ok(id, { id: DEVICE_ID, name: DEVICE_NAME });
    }
    case 'connect':
      if (msg.deviceId !== DEVICE_ID) return err(id, 'NotFoundError', 'unknown device');
      native.connected = true;
      native.services = { [SVC_NINEBOT]: [TX_NB, RX_NB, READ_CHAR] };
      return ok(id, null);
    case 'disconnect':
      native.connected = false;
      setTimeout(() => deliver({ event: 'disconnected', deviceId: msg.deviceId }), 5);
      return ok(id, null);
    case 'getPrimaryService': {
      if (!native.connected) return err(id, 'NetworkError', 'GATT 连接已断开，请重新连接设备');
      if (!native.services[msg.service]) {
        return err(id, 'NotFoundError', 'No Services matching UUID ' + msg.service + ' found in Peripheral.');
      }
      return ok(id, { uuid: msg.service });
    }
    case 'getPrimaryServices': {
      if (!native.connected) return err(id, 'NetworkError', 'GATT 连接已断开，请重新连接设备');
      return ok(id, { services: Object.keys(native.services).map((uuid) => ({ uuid })) });
    }
    case 'getCharacteristic': {
      const chars = native.services[msg.service] || [];
      if (!chars.includes(msg.characteristic)) {
        return err(id, 'NotFoundError', 'No Characteristics matching UUID ' + msg.characteristic);
      }
      return ok(id, { uuid: msg.characteristic, properties: propsOf[msg.characteristic] });
    }
    case 'getCharacteristics': {
      const chars = native.services[msg.service] || [];
      return ok(id, {
        characteristics: chars.map((uuid) => ({ uuid, properties: propsOf[uuid] })),
      });
    }
    case 'write': {
      if (!native.connected) return err(id, 'NetworkError', 'GATT 连接已断开，请重新连接设备');
      const props = propsOf[msg.characteristic] || {};
      if (msg.withResponse && !props.write) return err(id, 'NotSupportedError', 'no write');
      if (!msg.withResponse && !props.writeWithoutResponse) return err(id, 'NotSupportedError', 'no write without response');
      return ok(id, null);
    }
    case 'read': {
      const props = propsOf[msg.characteristic] || {};
      if (!props.read) return err(id, 'NotSupportedError', 'no read');
      return ok(id, { valueBase64: Buffer.from([9, 8, 7]).toString('base64') });
    }
    case 'setNotify': {
      const props = propsOf[msg.characteristic] || {};
      if (msg.enabled && !(props.notify || props.indicate)) {
        return err(id, 'NotSupportedError', 'no notify');
      }
      native.notify[msg.characteristic] = !!msg.enabled;
      if (msg.enabled) {
        setTimeout(() => {
          deliver({
            event: 'valuechanged',
            deviceId: msg.deviceId,
            service: msg.service,
            characteristic: msg.characteristic,
            valueBase64: Buffer.from([0x5a, 0xa5, 0x01]).toString('base64'),
          });
        }, 5);
      }
      return ok(id, null);
    }
    default:
      return err(id, 'NotSupportedError', 'unknown action ' + msg.action);
  }
}

function handleNative(msg) {
  native.calls.push(JSON.parse(JSON.stringify(msg)));
  setTimeout(() => {
    const reply = respond(msg);
    pageTimers.push(setTimeout(() => deliver(reply), 0));
  }, 0);
}

ctx = vm.createContext({
  console,
  setTimeout,
  clearTimeout,
  Promise,
  EventTarget: global.EventTarget,
  Event: global.Event,
  DOMException: global.DOMException,
  atob: global.atob,
  btoa: global.btoa,
  navigator: {},
  document: {
    createEvent() {
      return { initEvent() {} };
    },
  },
});
ctx.window = {
  webkit: {
    messageHandlers: {
      auroraBLE: {
        postMessage(msg) {
          handleNative(msg);
        },
      },
    },
  },
};

// 页面里的字节对象必须在本 realm 创建（instanceof ArrayBuffer 判定）
const U8 = (arr) => vm.runInContext('new Uint8Array(' + JSON.stringify(arr) + ')', ctx);

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
function waitFor(predicate, timeout = 1500) {
  return new Promise((resolve, reject) => {
    const started = Date.now();
    (function poll() {
      if (predicate()) return resolve();
      if (Date.now() - started > timeout) return reject(new Error('waitFor timeout'));
      setTimeout(poll, 10);
    })();
  });
}
async function expectReject(promise, expectedName) {
  try {
    await promise;
    return { rejected: false };
  } catch (e) {
    return { rejected: true, name: e && e.name, message: e && e.message };
  }
}

(async function run() {
  vm.runInContext(shimSource, ctx, { filename: 'webbluetooth-shim.js' });

  console.log('\n[1] 注入与特性检测（页面 hasBluetooth / scanSupported / showIOSNotice 判定）');
  const hasBluetooth = vm.runInContext("'bluetooth' in navigator", ctx);
  const scanSupported = vm.runInContext(
    "('bluetooth' in navigator) && 'requestLEScan' in (navigator.bluetooth || {})",
    ctx
  );
  check("'bluetooth' in navigator 为 true", hasBluetooth === true);
  check('未定义 requestLEScan（页面会走 requestDevice 选择器）', scanSupported === false);
  check('navigator.bluetooth.requestDevice 是函数', ctx.navigator.bluetooth && typeof ctx.navigator.bluetooth.requestDevice === 'function');
  const available = await ctx.navigator.bluetooth.getAvailability();
  check('getAvailability() 解析为 true', available === true, String(available));

  console.log('\n[2] requestDevice 参数校验与过滤');
  const emptyReject = await expectReject(ctx.navigator.bluetooth.requestDevice({}), 'TypeError');
  check('空 options 以 TypeError 拒绝', emptyReject.rejected && emptyReject.name === 'TypeError', JSON.stringify(emptyReject));

  const device = await ctx.navigator.bluetooth.requestDevice({
    filters: [{ namePrefix: '0WDA' }, { namePrefix: '2PDE' }],
    optionalServices: [SVC_NORDIC, SVC_NINEBOT],
  });
  const reqCall = native.calls.find((c) => c.action === 'requestDevice');
  check('requestDevice 返回带 id/name 的设备', device.id === DEVICE_ID && device.name === DEVICE_NAME, JSON.stringify({ id: device.id, name: device.name }));
  check('filters 原样传给原生（namePrefix 列表）', reqCall && reqCall.filters.length === 2 && reqCall.filters[0].namePrefix === '0WDA');
  check('acceptAllDevices=false', reqCall && reqCall.acceptAllDevices === false);

  console.log('\n[3] GATT 连接与断开状态');
  check('初始 gatt.connected 为 false', device.gatt.connected === false);
  const preReject = await expectReject(device.gatt.getPrimaryService(SVC_NINEBOT));
  check('未连接时 getPrimaryService 以 NetworkError 拒绝', preReject.rejected && preReject.name === 'NetworkError', JSON.stringify(preReject));

  let disconnectedCount = 0;
  device.addEventListener('gattserverdisconnected', () => {
    disconnectedCount++;
  });

  let server = null;
  try {
    server = await device.gatt.connect();
  } catch (e) {
    check('device.gatt.connect() 成功', false, e.message);
  }
  check('device.gatt.connect() 返回同一 server 且 connected=true', server === device.gatt && device.gatt.connected === true);

  console.log('\n[4] 服务发现：Nordic 不存在时回退 Ninebot（与网页 raw.connect 一致）');
  const nordicReject = await expectReject(server.getPrimaryService(SVC_NORDIC));
  check('Nordic 服务缺失 → NotFoundError', nordicReject.rejected && nordicReject.name === 'NotFoundError', JSON.stringify(nordicReject));
  const svc = await server.getPrimaryService(SVC_NINEBOT);
  check('Ninebot 服务获取成功且 uuid 规范化为小写 128 位', svc.uuid === SVC_NINEBOT, svc.uuid);
  const callCountBefore = native.calls.filter((c) => c.action === 'getPrimaryService').length;
  const svcAgain = await server.getPrimaryService(SVC_NINEBOT.toUpperCase());
  check('同一服务二次获取走缓存（不再请求原生）', svcAgain === svc && native.calls.filter((c) => c.action === 'getPrimaryService').length === callCountBefore);
  const allServices = await server.getPrimaryServices();
  check('getPrimaryServices() 返回服务数组', Array.isArray(allServices) && allServices.length === 1 && allServices[0].uuid === SVC_NINEBOT);

  console.log('\n[5] 特征获取与属性映射');
  const tx = await svc.getCharacteristic(TX_NB);
  const rx = await svc.getCharacteristic(RX_NB);
  const readCh = await svc.getCharacteristic(READ_CHAR);
  check('TX 特征 properties.write / writeWithoutResponse 为 true', tx.properties.write === true && tx.properties.writeWithoutResponse === true);
  check('RX 特征 properties.notify 为 true 且无 write', rx.properties.notify === true && rx.properties.write === false);
  const charsAll = await svc.getCharacteristics();
  check('getCharacteristics() 返回 3 个特征', charsAll.length === 3 && charsAll.some((c) => c.uuid === TX_NB));
  const missingReject = await expectReject(svc.getCharacteristic('6e400099-0000-0000-006e-696e65626f74'));
  check('不存在的特征 → NotFoundError', missingReject.rejected && missingReject.name === 'NotFoundError', JSON.stringify(missingReject));

  console.log('\n[6] 写入：带响应 / 无响应 / writeValue 自动选择');
  const nWrites = () => native.calls.filter((c) => c.action === 'write').length;
  await tx.writeValueWithResponse(U8([1, 2, 3]));
  let w = native.calls.filter((c) => c.action === 'write').pop();
  check('writeValueWithResponse → withResponse=true，base64 正确', w && w.withResponse === true && w.valueBase64 === 'AQID', JSON.stringify(w));

  await tx.writeValueWithoutResponse(U8([4, 5, 0, 255]));
  w = native.calls.filter((c) => c.action === 'write').pop();
  check('writeValueWithoutResponse → withResponse=false，base64 正确', w && w.withResponse === false && w.valueBase64 === 'BAUA/w==', JSON.stringify(w));

  await tx.writeValue(U8([6]));
  w = native.calls.filter((c) => c.action === 'write').pop();
  check('writeValue() 在支持 write 时选带响应', w && w.withResponse === true && w.valueBase64 === 'Bg==', JSON.stringify(w));

  const rxWriteReject = await expectReject(rx.writeValue(U8([1])));
  check('对不可写特征写入 → NotSupportedError 且不发送', rxWriteReject.rejected && rxWriteReject.name === 'NotSupportedError' && nWrites() === 3, JSON.stringify(rxWriteReject));
  const emptyWriteReject = await expectReject(tx.writeValueWithResponse(U8([])));
  check('写入空数据 → TypeError', emptyWriteReject.rejected && emptyWriteReject.name === 'TypeError', JSON.stringify(emptyWriteReject));
  const badValueReject = await expectReject(tx.writeValueWithResponse('not-bytes'));
  check('写入非缓冲区 → TypeError', badValueReject.rejected && badValueReject.name === 'TypeError', JSON.stringify(badValueReject));

  console.log('\n[7] 通知与 characteristicvaluechanged 事件');
  const rxEvents = [];
  rx.addEventListener('characteristicvaluechanged', (event) => {
    rxEvents.push(event);
  });
  const stop = await rx.startNotifications();
  check('startNotifications() 返回特征自身', stop === rx);
  await waitFor(() => rxEvents.length === 1);
  const ev = rxEvents[0];
  const evBytes = ev.target && ev.target.value ? Array.from(new Uint8Array(ev.target.value.buffer, ev.target.value.byteOffset, ev.target.value.byteLength)) : [];
  check('事件 target 为 RX 特征', ev.target === rx);
  check('事件 value 为解码后的 DataView 字节', JSON.stringify(evBytes) === JSON.stringify([0x5a, 0xa5, 0x01]), JSON.stringify(evBytes));
  check('其余特征不会收到该事件', tx.value === null);
  const badNotifyReject = await expectReject(tx.startNotifications());
  check('对不支持通知的特征 startNotifications → NotSupportedError', badNotifyReject.rejected && badNotifyReject.name === 'NotSupportedError');
  await rx.stopNotifications();
  check('stopNotifications() 通知原生关闭', native.calls.filter((c) => c.action === 'setNotify').pop().enabled === false);

  console.log('\n[8] 读取');
  const dataView = await readCh.readValue();
  const readBytes = dataView ? Array.from(new Uint8Array(dataView.buffer, dataView.byteOffset, dataView.byteLength)) : [];
  check('readValue() 返回 DataView 并更新 value', JSON.stringify(readBytes) === JSON.stringify([9, 8, 7]) && readCh.value === dataView, JSON.stringify(readBytes));
  const noReadReject = await expectReject(rx.readValue());
  check('对不可读特征 readValue → NotSupportedError', noReadReject.rejected && noReadReject.name === 'NotSupportedError');

  console.log('\n[9] getDevices 与重新连接');
  const known = await ctx.navigator.bluetooth.getDevices();
  check('getDevices() 返回本次会话选过的设备', known.length === 1 && known[0] === device && known[0].name === DEVICE_NAME);
  native.allowedDevices = [{ id: 'AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE', name: 'REMEMBERED-CAR' }];
  const withAllowed = await ctx.navigator.bluetooth.getDevices();
  check(
    'getDevices() 合并原生记住的已允许设备（底部开关打开）',
    withAllowed.length === 2 && withAllowed.some((d) => d.id === 'AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE' && d.name === 'REMEMBERED-CAR'),
    JSON.stringify(withAllowed.map((d) => d.id))
  );
  native.allowedDevices = [];
  const sameDevice = await ctx.navigator.bluetooth.requestDevice({ acceptAllDevices: true });
  check('同 id 再次 requestDevice 复用同一设备对象', sameDevice === device);

  const disconnectDone = new Promise((resolve) => {
    device.addEventListener('gattserverdisconnected', function onDisconnect() {
      resolve();
    });
  });
  await device.gatt.disconnect();
  await disconnectDone;
  check('主动 disconnect 后触发 gattserverdisconnected 且 connected=false', disconnectedCount >= 1 && device.gatt.connected === false, 'count=' + disconnectedCount);
  const afterDisconnectReject = await expectReject(device.gatt.getPrimaryService(SVC_NINEBOT));
  check('断开后 GATT 调用 → NetworkError', afterDisconnectReject.rejected && afterDisconnectReject.name === 'NetworkError');

  await device.gatt.connect();
  check('断开后可重新 connect', device.gatt.connected === true);
  const svcReconnected = await device.gatt.getPrimaryService(SVC_NINEBOT);
  check('重连后服务重新获取成功', svcReconnected.uuid === SVC_NINEBOT);

  // 模拟车辆侧突然断开（不调用 disconnect）
  const unexpected = new Promise((resolve) => device.addEventListener('gattserverdisconnected', resolve));
  deliver({ event: 'disconnected', deviceId: DEVICE_ID });
  await unexpected;
  check('原生断开事件触发 gattserverdisconnected', device.gatt.connected === false);

  console.log('\n=== Web Bluetooth shim 测试：' + (total - failed) + '/' + total + ' 通过 ===');
  if (failed > 0) {
    console.log('FAILED:', failed);
    process.exitCode = 1;
  }
  // 清理模拟定时器，避免进程悬挂
  for (const t of pageTimers) clearTimeout(t);
})().catch((e) => {
  console.error('TEST CRASH:', e);
  process.exitCode = 1;
});
