'use strict';

/**
 * 冒烟测试驱动器：在 Electron 主进程中驱动真实界面完成端到端验证，
 * 产出 test/artifacts/report.json、smoke.log 与界面截图。
 */

const { app } = require('electron');
const fs = require('node:fs');
const path = require('node:path');

const ARTIFACTS = path.join(__dirname, 'artifacts');
fs.mkdirSync(ARTIFACTS, { recursive: true });
const LOG = path.join(ARTIFACTS, 'smoke.log');
const REPORT = path.join(ARTIFACTS, 'report.json');
fs.writeFileSync(LOG, '', 'utf8');

const checks = [];
const screenshots = [];
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function log(message) {
  const line = `[${new Date().toISOString().slice(11, 19)}] ${message}\n`;
  try {
    fs.appendFileSync(LOG, line);
  } catch {
    /* ignore */
  }
  try {
    console.log(line.trim());
  } catch {
    /* ignore */
  }
}

function check(name, pass, detail) {
  const ok = !!pass;
  checks.push({ name, pass: ok, detail: detail == null ? '' : String(detail) });
  log(`${ok ? 'PASS' : 'FAIL'} | ${name} | ${detail == null ? '' : detail}`);
  return ok;
}

let win = null;

async function shot(name) {
  if (!win) return;
  try {
    const image = await win.capturePage();
    const png = image.toPNG();
    fs.writeFileSync(path.join(ARTIFACTS, name), png);
    screenshots.push({ name, bytes: png.length });
    log(`screenshot ${name} (${png.length} bytes)`);
  } catch (err) {
    log(`screenshot FAILED ${name}: ${err.message}`);
  }
}

async function run() {
  const hooks = global.__auroraTest;
  if (!hooks) {
    check('测试钩子可用', false, 'global.__auroraTest 缺失');
    return;
  }
  win = hooks.getWindow();
  if (!win) {
    check('窗口已创建', false, 'mainWindow 为空');
    return;
  }

  const exec = (code) => win.webContents.executeJavaScript(code, true);

  async function waitFor(label, fn, timeout = 10000, interval = 150) {
    const start = Date.now();
    let lastVal = null;
    let lastErr = null;
    while (Date.now() - start < timeout) {
      try {
        const value = await fn();
        lastVal = value;
        if (value) return value;
      } catch (err) {
        lastErr = err;
      }
      await sleep(interval);
    }
    throw new Error(
      `waitFor ${label} 超时 (lastVal=${JSON.stringify(lastVal)}, lastErr=${lastErr && lastErr.message})`
    );
  }

  // 等待界面初始化
  if (win.webContents.isLoading()) {
    await new Promise((resolve) => win.webContents.once('did-finish-load', resolve));
  }
  await waitFor('renderer ready', () => exec('!!window.__auroraReady'), 15000);
  await sleep(700);

  // ---------------------------------------------------------------------
  // 1. 起始页与外壳
  // ---------------------------------------------------------------------
  const summary = await exec('window.__auroraTest.getSummary()');
  log(`appInfo=${JSON.stringify(summary.appInfo)}`);
  check(
    'Electron 应用信息与本地服务端口',
    !!(summary.appInfo && summary.appInfo.localPort > 0 && summary.appInfo.localBase),
    `electron=${summary.appInfo && summary.appInfo.electron} chrome=${summary.appInfo && summary.appInfo.chrome} localBase=${summary.appInfo && summary.appInfo.localBase}`
  );

  const startUi = await exec(`(() => ({
    title: document.title,
    startVisible: !document.getElementById('start-view').hidden,
    favorites: document.querySelectorAll('.fav').length,
    permItems: document.querySelectorAll('.perm-item').length,
    permChips: document.querySelectorAll('.perm-chip').length,
    clock: document.getElementById('hero-clock').textContent,
    greet: document.getElementById('hero-greet').textContent,
    date: document.getElementById('hero-date').textContent,
    permCount: document.getElementById('perm-count').textContent,
    address: document.getElementById('address-input').placeholder,
    tabs: document.querySelectorAll('.tab').length
  }))()`);
  check(
    '起始页渲染（收藏 / 权限卡片 / 时钟 / 标签）',
    startUi.startVisible &&
      startUi.favorites === 8 &&
      startUi.permItems === 8 &&
      startUi.permChips === 6 &&
      startUi.tabs === 1 &&
      /^\d{2}:\d{2}$/.test(startUi.clock) &&
      startUi.title.includes('Aurora'),
    JSON.stringify(startUi)
  );
  await shot('01-start.png');

  // ---------------------------------------------------------------------
  // 2. Wi-Fi OTA：探测模拟设备 → 生成固件 → 上传 → 校验服务端
  // ---------------------------------------------------------------------
  await exec(`window.__auroraTest.openOtaPanel('wifi')`);
  await sleep(650);
  const otaOpen = await exec(`({
    open: window.__auroraTest.state.ota.open,
    cls: document.getElementById('ota-panel').className,
    url: document.getElementById('ota-url').value
  })`);
  check(
    'OTA 控制台滑出并预填模拟设备地址',
    otaOpen.open && otaOpen.cls.includes('open') && otaOpen.url.endsWith('/mock-device'),
    JSON.stringify(otaOpen)
  );
  await shot('02-ota-panel.png');

  await exec(`document.getElementById('btn-probe').click()`);
  await waitFor('probe result', () =>
    exec(`(() => { const t = document.getElementById('probe-result').textContent; return t.includes('已连接') || t.includes('连接失败'); })()`)
  );
  const probeText = await exec(`document.getElementById('probe-result').textContent`);
  check(
    '探测内置模拟设备成功',
    probeText.includes('已连接') && probeText.includes('Mock ESP32'),
    probeText
  );

  await exec(`document.getElementById('btn-gen-fw').click()`);
  const fw = await waitFor('firmware ready', () =>
    exec(`(() => { const f = window.__auroraTest.state.ota.firmware; return f ? f.name + ':' + f.bytes.length : ''; })()`)
  );
  check('生成 1.5MB 测试固件', /^aurora-demo-1\.5MB\.bin:\d+$/.test(fw), fw);

  await exec(`document.getElementById('btn-upload').click()`);
  await sleep(120);
  await waitFor(
    'upload finished',
    () =>
      exec(`(() => {
        const t = document.getElementById('upload-status').textContent;
        return !window.__auroraTest.state.ota.uploading && (t.includes('升级完成') || t.includes('升级失败'));
      })()`),
    20000
  );
  const uploadUi = await exec(`({
    status: document.getElementById('upload-status').textContent,
    pct: document.getElementById('upload-pct').textContent,
    width: document.getElementById('upload-fill').style.width,
    btnDisabled: document.getElementById('btn-upload').disabled,
    btnText: document.getElementById('btn-upload').textContent,
    log: document.getElementById('ota-log').innerText
  })`);
  check(
    '模拟固件升级完成（进度 100% / 按钮复位）',
    uploadUi.status.includes('升级完成') && uploadUi.pct === '100%' && uploadUi.width === '100%' && uploadUi.btnDisabled === false,
    JSON.stringify({ status: uploadUi.status, pct: uploadUi.pct, width: uploadUi.width, btnText: uploadUi.btnText })
  );
  const infoAfterUpload = hooks.getInfo();
  const lastUpload = infoAfterUpload.uploads[infoAfterUpload.uploads.length - 1];
  check(
    '本地模拟设备收到完整固件（1.5MB）',
    infoAfterUpload.uploads.length >= 1 && lastUpload && lastUpload.bytes === 1.5 * 1024 * 1024 && infoAfterUpload.mock.bootCount >= 1,
    JSON.stringify({ uploads: infoAfterUpload.uploads.length, lastUpload, mock: infoAfterUpload.mock })
  );
  await shot('03-ota-done.png');

  // ---------------------------------------------------------------------
  // 3. 内置自检页：网页内的 Web Bluetooth / Serial / USB / 通知 / 本地网络
  // ---------------------------------------------------------------------
  await exec(`window.__auroraTest.closeOtaPanel()`);
  const demoUrl = `${summary.appInfo.localBase}/demo`;
  await exec(`void window.__auroraTest.openUrl(${JSON.stringify(demoUrl)}); true`);
  await waitFor(
    'demo page loaded',
    () =>
      exec(`(() => {
        const a = window.__auroraTest.getActive();
        return !!(a && !a.isStart && a.url.includes('/demo') && !a.loading);
      })()`),
    15000
  );
  await waitFor(
    'demo page ready',
    () => exec(`window.__auroraTest.evalActive('!!window.__demo && document.readyState === "complete"').catch(() => false)`),
    12000
  );
  await sleep(700);

  const demoEnvRaw = await exec(
    `window.__auroraTest.evalActive('JSON.stringify(Object.assign({}, (window.__demo && window.__demo.env) || {}, { title: document.title, secure: window.isSecureContext, port: window.__demo && window.__demo.port }))')`
  );
  const demoEnv = JSON.parse(demoEnvRaw);
  check(
    '自检页作为网页标签加载于安全上下文（127.0.0.1）',
    demoEnv.secure === true && String(demoEnv.origin || '').includes('127.0.0.1'),
    demoEnvRaw
  );
  check('网页可用 Web Bluetooth API', demoEnv.bluetooth === true, `bluetooth=${demoEnv.bluetooth} adapterAvailable=${demoEnv.bluetoothAvailable}`);
  check('网页可用 Web Serial API', demoEnv.serial === true, `serial=${demoEnv.serial}`);
  check('网页可用 WebUSB 与 WebHID API', demoEnv.usb === true && demoEnv.hid === true, `usb=${demoEnv.usb} hid=${demoEnv.hid}`);
  await exec(`document.getElementById('toast-stack').innerHTML = ''`);
  await sleep(120);
  await shot('04-demo-page.png');

  // 通知权限自动放行
  try {
    const notifyResult = await exec(`window.__auroraTest.evalActive('Notification.requestPermission()')`);
    check('通知权限请求被自动放行 → granted', notifyResult === 'granted', String(notifyResult));
  } catch (err) {
    check('通知权限请求被自动放行 → granted', false, err.message);
  }

  // Web Serial 真实链路：网页 requestPort() → 主进程 select-serial-port 自动选第一个串口
  try {
    await exec(`window.__auroraTest.evalActive('document.getElementById("btn-serial").click()')`);
    await waitFor(
      'serial request result',
      () =>
        exec(`window.__auroraTest.evalActive('(() => { const t = document.getElementById("serial-result").textContent; return t.includes("已授权串口") || t.includes("请求失败"); })()')`),
      6000
    );
    const serialText = await exec(`window.__auroraTest.evalActive('document.getElementById("serial-result").textContent')`);
    check('网页 Web Serial requestPort() 自动选中第一个串口', serialText.includes('已授权串口'), serialText);
  } catch (err) {
    check('网页 Web Serial requestPort() 自动选中第一个串口', false, err.message);
  }

  // Web Serial getPorts（验证 serial 权限检查通过）
  try {
    const serialCount = await exec(`window.__auroraTest.evalActive('navigator.serial.getPorts().then(p => p.length)')`);
    check('Web Serial getPorts() 权限检查通过', typeof serialCount === 'number', `已授权串口数=${serialCount}`);
  } catch (err) {
    check('Web Serial getPorts() 权限检查通过', false, err.message);
  }

  // 真实 Web Bluetooth 请求链路：无匹配设备时弹出扫描面板，取消后请求应被拒绝
  try {
    await exec(`window.__auroraTest.evalActive('document.getElementById("btn-ble").click()')`);
    await sleep(2600);
    const bleFlow = await exec(`(async () => ({
      modalHidden: document.getElementById('ble-modal').hidden,
      listCount: document.querySelectorAll('.ble-device').length,
      scanning: !!document.querySelector('.ble-scanning'),
      result: await window.__auroraTest.evalActive('document.getElementById("ble-result").textContent')
    }))()`);
    const reachedHandler = bleFlow.modalHidden === false || bleFlow.result.includes('已连接') || bleFlow.result.includes('请求失败');
    check(
      '网页 Web Bluetooth requestDevice() 触发主进程设备选择接管',
      reachedHandler && (bleFlow.modalHidden === false ? bleFlow.scanning || bleFlow.listCount > 0 : true),
      JSON.stringify(bleFlow)
    );
    if (bleFlow.modalHidden === false) {
      await exec(`document.getElementById('ble-cancel').click()`);
      await sleep(900);
      const afterCancel = await exec(`(async () => ({
        modalHidden: document.getElementById('ble-modal').hidden,
        result: await window.__auroraTest.evalActive('document.getElementById("ble-result").textContent')
      }))()`);
      check(
        '取消蓝牙设备选择后请求被拒绝并关闭面板',
        afterCancel.modalHidden === true && afterCancel.result.includes('请求失败'),
        JSON.stringify(afterCancel)
      );
    } else {
      log('INFO | 真实蓝牙请求已被自动选中的设备或直接失败，不出现扫描弹窗，无需点击取消');
    }
  } catch (err) {
    check('网页 Web Bluetooth requestDevice() 触发主进程设备选择接管', false, err.message);
  }

  // 网页 fetch 跨域访问本地设备信息
  await exec(`window.__auroraTest.evalActive('document.getElementById("btn-local-test").click()')`);
  await waitFor(
    'local fetch result',
    () =>
      exec(`window.__auroraTest.evalActive('(() => { const t = document.getElementById("local-result").textContent; return t.includes("跨域访问成功") || t.includes("访问失败"); })()')`),
    8000
  );
  const localText = await exec(`window.__auroraTest.evalActive('document.getElementById("local-result").textContent')`);
  check('网页可跨域访问本地设备接口（localhost → 127.0.0.1）', localText.includes('跨域访问成功') && localText.includes('HTTP 200'), localText);

  // 网页 fetch 直传固件
  const uploadsBeforeWeb = hooks.getInfo().uploads.length;
  await exec(`window.__auroraTest.evalActive('document.getElementById("btn-web-ota").click()')`);
  await waitFor(
    'web ota result',
    () =>
      exec(`window.__auroraTest.evalActive('(() => { const t = document.getElementById("ota-result").textContent; return t.includes("网页直传成功") || t.includes("上传失败"); })()')`),
    10000
  );
  const webOtaText = await exec(`window.__auroraTest.evalActive('document.getElementById("ota-result").textContent')`);
  const uploadsAfterWeb = hooks.getInfo().uploads.length;
  check(
    '网页 fetch() 直传 256KB 固件成功',
    webOtaText.includes('网页直传成功') && uploadsAfterWeb === uploadsBeforeWeb + 1,
    `${webOtaText} | uploads ${uploadsBeforeWeb} -> ${uploadsAfterWeb}`
  );

  // ---------------------------------------------------------------------
  // 4. 地址栏输入与历史后退
  // ---------------------------------------------------------------------
  const healthUrl = `127.0.0.1:${summary.appInfo.localPort}/health`;
  await exec(`(() => {
    const input = document.getElementById('address-input');
    input.focus();
    input.value = ${JSON.stringify(healthUrl)};
    input.dispatchEvent(new Event('input', { bubbles: true }));
    const form = document.getElementById('address-form');
    form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
  })()`);
  await waitFor(
    'health navigated',
    () =>
      exec(`(() => {
        const a = window.__auroraTest.getActive();
        return !!(a && a.url.includes('/health') && !a.loading);
      })()`),
    10000
  );
  const healthState = await exec(`({
    active: window.__auroraTest.getActive(),
    addr: document.getElementById('address-input').value,
    backDisabled: document.getElementById('btn-back').disabled
  })`);
  check(
    '地址栏输入 127.0.0.1:端口/health 并自动补全 http://',
    healthState.active.url === `http://127.0.0.1:${summary.appInfo.localPort}/health` &&
      healthState.addr === healthState.active.url &&
      healthState.backDisabled === false,
    JSON.stringify(healthState)
  );

  await exec(`document.getElementById('btn-back').click()`);
  await waitFor(
    'go back to demo',
    () =>
      exec(`(() => {
        const a = window.__auroraTest.getActive();
        return !!(a && a.url.includes('/demo') && !a.loading);
      })()`),
    10000
  );
  const backState = await exec(`window.__auroraTest.getActive()`);
  check('后退按钮返回自检页', backState.url.includes('/demo'), JSON.stringify(backState));

  // ---------------------------------------------------------------------
  // 5. 蓝牙设备选择接管：手动列表 + 自动选择第一个设备
  // ---------------------------------------------------------------------
  await exec(`window.aurora.settings.set({ autoSelectBluetooth: false })`);
  await sleep(300);
  const simManual = hooks.simulateBle([
    { deviceId: 'ble-dev-1', deviceName: 'ESP32-OTA-A1' },
    { deviceId: 'ble-dev-2', deviceName: 'ESP32-OTA-B2' },
  ]);
  check('蓝牙设备选择事件被接管（preventDefault / 暂不回调）', simManual.prevented === true && simManual.called === false, JSON.stringify(simManual));
  await sleep(450);
  const modal1 = await exec(`({
    hidden: document.getElementById('ble-modal').hidden,
    count: document.querySelectorAll('.ble-device').length,
    names: Array.from(document.querySelectorAll('.ble-device-name')).map((e) => e.textContent),
    sub: document.getElementById('ble-sub').textContent
  })`);
  check(
    '手动模式弹出设备选择面板（列出 2 个设备）',
    modal1.hidden === false && modal1.count === 2 && modal1.names.includes('ESP32-OTA-A1'),
    JSON.stringify(modal1)
  );
  await shot('05-ble-chooser.png');

  // 先验证「取消」路径：callback('') 终止请求，弹窗关闭
  await exec(`document.getElementById('ble-cancel').click()`);
  await sleep(500);
  const cancelPick = hooks.getSmokeBlePick();
  const modalAfterCancel = await exec(`document.getElementById('ble-modal').hidden`);
  check(
    '取消蓝牙选择：callback 收到空字符串并关闭弹窗',
    cancelPick.called === true && cancelPick.picked === '' && modalAfterCancel === true,
    JSON.stringify({ cancelPick, modalAfterCancel })
  );

  // 再次模拟请求，改为点击第一个设备
  hooks.simulateBle([
    { deviceId: 'ble-dev-1', deviceName: 'ESP32-OTA-A1' },
    { deviceId: 'ble-dev-2', deviceName: 'ESP32-OTA-B2' },
  ]);
  await sleep(500);
  await exec(`document.querySelector('.ble-device').click()`);
  await sleep(500);
  const pick1 = hooks.getSmokeBlePick();
  const modalClosed = await exec(`document.getElementById('ble-modal').hidden`);
  check(
    '点击设备后回调返回 deviceId 并关闭弹窗',
    pick1.called === true && pick1.picked === 'ble-dev-1' && modalClosed === true,
    JSON.stringify({ pick1, modalClosed })
  );

  await exec(`window.aurora.settings.set({ autoSelectBluetooth: true })`);
  await sleep(300);
  const simAuto = hooks.simulateBle([
    { deviceId: 'ble-auto-1', deviceName: 'ESP32-Auto' },
    { deviceId: 'ble-auto-2', deviceName: 'ESP32-Other' },
  ]);
  await sleep(450);
  const toastText = await exec(`document.getElementById('toast-stack').innerText`);
  check(
    '自动模式立即选择第一个蓝牙设备并弹出提示',
    simAuto.called === true && simAuto.picked === 'ble-auto-1' && toastText.includes('ESP32-Auto'),
    JSON.stringify({ simAuto, toastText })
  );

  // ---------------------------------------------------------------------
  // 6. 权限中心浮层
  // ---------------------------------------------------------------------
  await exec(`document.getElementById('btn-perm').click()`);
  await sleep(400);
  const pop = await exec(`({
    hidden: document.getElementById('perm-popover').hidden,
    items: document.querySelectorAll('.perm-item').length,
    logItems: document.querySelectorAll('.perm-log-item').length,
    autoChecked: document.getElementById('toggle-auto-ble').checked,
    logText: document.getElementById('perm-log').innerText.slice(0, 200)
  })`);
  const permLog = hooks.getInfo().permissionsLog;
  check(
    '权限中心显示 8 类放行能力与最近授权记录',
    pop.hidden === false && pop.items === 8 && pop.autoChecked === true && permLog.length > 0 && pop.logItems > 0,
    JSON.stringify(pop)
  );
  await shot('06-perms.png');
  await exec(`window.__auroraTest.closePermPopover()`);

  // ---------------------------------------------------------------------
  // 7. 多标签：新建起始页标签 → 关闭 → 回到之前的网页
  // ---------------------------------------------------------------------
  const tabsBefore = await exec(`window.__auroraTest.state.tabs.length`);
  await exec(`document.getElementById('tab-add').click()`);
  await sleep(450);
  const afterAdd = await exec(`({
    len: window.__auroraTest.state.tabs.length,
    active: window.__auroraTest.getActive(),
    startVisible: !document.getElementById('start-view').hidden,
    tabs: document.querySelectorAll('.tab').length
  })`);
  check(
    '新建标签页并显示起始页',
    afterAdd.len === tabsBefore + 1 && afterAdd.active.isStart === true && afterAdd.startVisible === true && afterAdd.tabs === tabsBefore + 1,
    JSON.stringify(afterAdd)
  );

  await exec(`document.querySelector('.tab.active .tab-close').click()`);
  await sleep(500);
  const afterClose = await exec(`({
    len: window.__auroraTest.state.tabs.length,
    active: window.__auroraTest.getActive(),
    startVisible: !document.getElementById('start-view').hidden
  })`);
  check(
    '关闭当前标签后回到之前的网页标签',
    afterClose.len === tabsBefore && afterClose.active.isStart === false && afterClose.active.url.includes('/demo') && afterClose.startVisible === false,
    JSON.stringify(afterClose)
  );

  // 收集权限日志摘要
  const finalLog = hooks.getInfo().permissionsLog;
  const labels = Array.from(new Set(finalLog.map((x) => x.label)));
  check(
    '权限事件日志覆盖蓝牙等授权记录',
    finalLog.length > 0 && labels.includes('蓝牙'),
    `共 ${finalLog.length} 条，涉及：${labels.join(' / ')}`
  );
}

async function finish() {
  const failed = checks.filter((c) => !c.pass);
  let info = null;
  try {
    info = global.__auroraTest ? global.__auroraTest.getInfo() : null;
  } catch {
    /* ignore */
  }
  const report = {
    finishedAt: new Date().toISOString(),
    electron: process.versions.electron,
    chrome: process.versions.chrome,
    node: process.versions.node,
    platform: process.platform,
    total: checks.length,
    passed: checks.length - failed.length,
    failed: failed.length,
    checks,
    screenshots,
    info: info
      ? {
          port: info.port,
          baseUrl: info.baseUrl,
          uploads: info.uploads,
          mock: info.mock,
          permissionEvents: info.permissionsLog.length,
          settings: info.settings,
          requestCount: info.requests.length,
        }
      : null,
  };
  fs.writeFileSync(REPORT, JSON.stringify(report, null, 2), 'utf8');
  log(`RESULT: ${report.passed}/${report.total} passed, ${report.failed} failed`);
  app.exit(failed.length ? 1 : 0);
}

(async () => {
  try {
    await run();
  } catch (err) {
    check('冒烟流程未抛异常', false, (err && err.stack) || String(err));
  }
  await finish();
})();
