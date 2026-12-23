'use strict';

/* global aurora */

(() => {
  const $ = (id) => document.getElementById(id);

  const svgWrap = (inner) =>
    `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">${inner}</svg>`;

  const ICONS = {
    sparkles: svgWrap(
      '<path d="M12 3l1.9 5.4L19.3 10l-5.4 1.9L12 17.3l-1.9-5.4L4.7 10l5.4-1.6L12 3z"/><path d="M18.6 15.2l.9 2.3 2.3.9-2.3.9-.9 2.3-.9-2.3-2.3-.9 2.3-.9.9-2.3z"/>'
    ),
    globe: svgWrap('<circle cx="12" cy="12" r="9"/><path d="M3 12h18"/><path d="M12 3a14 14 0 0 1 0 18a14 14 0 0 1 0-18z"/>'),
    close: svgWrap('<path d="M6 6l12 12M18 6L6 18"/>'),
    reload: svgWrap('<path d="M20.5 12a8.5 8.5 0 1 1-2.5-6"/><path d="M20.5 4.5V10H15"/>'),
    check: svgWrap('<path d="M5 12.5l4.5 4.5L19 7.5"/>'),
    shield: svgWrap('<path d="M12 3l7 3v5.4c0 4.4-2.9 8-7 9.6-4.1-1.6-7-5.2-7-9.6V6l7-3z"/><path d="M9 12l2.2 2.2L15.4 10"/>'),
    chip: svgWrap(
      '<rect x="6.5" y="6.5" width="11" height="11" rx="2.4"/><rect x="10" y="10" width="4" height="4" rx=".9" fill="currentColor" stroke="none"/><path d="M9.2 3.2v3.3M14.8 3.2v3.3M9.2 17.5v3.3M14.8 17.5v3.3M3.2 9.2h3.3M3.2 14.8h3.3M17.5 9.2h3.3M17.5 14.8h3.3"/>'
    ),
    bluetooth: svgWrap('<path d="M7 7l10 10-5 4V3l5 4L7 17"/>'),
    serial: svgWrap(
      '<path d="M6.5 8v8M4.5 9.5v5M17.5 8v8M19.5 9.5v5"/><rect x="8.5" y="6.5" width="7" height="11" rx="2"/><path d="M12 9.5v5"/>'
    ),
    usb: svgWrap('<path d="M12 20V5"/><path d="M12 11l4.2-3.1V4.6"/><path d="M12 14l-4.2-3.1V7.4"/><circle cx="12" cy="20" r="1.6" fill="currentColor" stroke="none"/><circle cx="16.2" cy="4" r="1" fill="currentColor" stroke="none"/><rect x="6.4" y="6.2" width="2.8" height="2.8" rx=".7" fill="currentColor" stroke="none"/>'),
    wifi: svgWrap('<path d="M3.5 9.5a13 13 0 0 1 17 0"/><path d="M6.5 13a8.5 8.5 0 0 1 11 0"/><path d="M9.5 16.3a4 4 0 0 1 5 0"/><circle cx="12" cy="19" r="1" fill="currentColor" stroke="none"/>'),
    search: svgWrap('<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/>'),
    upload: svgWrap('<path d="M12 16V4"/><path d="M7 9l5-5 5 5"/><path d="M4 16v3a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-3"/>'),
    lock: svgWrap('<rect x="5" y="11" width="14" height="9" rx="2.5"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>'),
  };

  const FAVORITES = [
    { key: 'ota', label: 'OTA 控制台', icon: 'chip', bg: 'linear-gradient(140deg,#3ea2ff,#0a6cff 55%,#5a4ff3)' },
    { key: 'demo', label: '权限自检', icon: 'shield', bg: 'linear-gradient(140deg,#4be37a,#16b364 55%,#0aa58b)' },
    { key: 'ble', label: '蓝牙测试', icon: 'bluetooth', bg: 'linear-gradient(140deg,#4ba6ff,#0a5bff 60%,#3b5bff)' },
    { key: 'serial', label: '串口 / USB', icon: 'serial', bg: 'linear-gradient(140deg,#ffb340,#ff8a00 55%,#ff6a3d)' },
    { key: 'mock', label: '模拟设备', icon: 'wifi', bg: 'linear-gradient(140deg,#c36bff,#8e5cf6 55%,#6f46e8)' },
    { key: 'example', label: 'Example', icon: 'globe', bg: 'linear-gradient(140deg,#a7a7ad,#6e6e73 60%,#48484d)' },
    { key: 'github', label: 'GitHub', icon: 'globe', bg: 'linear-gradient(140deg,#5b6472,#24292f)' },
    { key: 'bing', label: 'Bing', icon: 'search', bg: 'linear-gradient(140deg,#39c2ff,#0078d4)' },
  ];

  const PERM_CAPS = [
    '蓝牙 Web Bluetooth',
    '串口 Web Serial',
    'USB WebUSB',
    'HID WebHID',
    '本地网络 / Wi-Fi',
    '自签名 HTTPS',
    '定位 / 通知',
    '媒体 / 剪贴板',
  ];

  const state = {
    appInfo: null,
    settings: { autoSelectBluetooth: true, allowLocalNetwork: true, autoGrantPermissions: true },
    tabs: [],
    activeId: null,
    nextId: 1,
    permissionsLog: [],
    ble: { open: false },
    ota: {
      open: false,
      uploading: false,
      uploadId: null,
      firmware: null,
      progress: 0,
      tab: 'wifi',
      logReady: false,
      probeSeq: 0,
    },
  };

  // -------------------------------------------------------------------------
  // 基础工具
  // -------------------------------------------------------------------------
  function activeTab() {
    return state.tabs.find((t) => t.id === state.activeId) || null;
  }

  function escapeHtml(value) {
    return String(value == null ? '' : value)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function formatBytes(n) {
    const num = Number(n) || 0;
    if (num >= 1024 * 1024) return `${(num / 1024 / 1024).toFixed(2)} MB`;
    if (num >= 1024) return `${(num / 1024).toFixed(1)} KB`;
    return `${num} B`;
  }

  function formatTime(ts) {
    const d = new Date(ts || Date.now());
    const pad = (x) => String(x).padStart(2, '0');
    return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
  }

  function hostOf(origin) {
    try {
      return new URL(origin).host;
    } catch {
      return String(origin || '未知来源');
    }
  }

  function toast(message) {
    const stack = $('toast-stack');
    if (!stack) return;
    const node = document.createElement('div');
    node.className = 'toast';
    node.textContent = message;
    stack.appendChild(node);
    while (stack.children.length > 3) stack.removeChild(stack.firstChild);
    setTimeout(() => {
      if (node.parentNode) node.parentNode.removeChild(node);
    }, 3300);
  }

  function localBase() {
    return (state.appInfo && state.appInfo.localBase) || 'http://127.0.0.1:47800';
  }

  // -------------------------------------------------------------------------
  // 时区问候与时钟
  // -------------------------------------------------------------------------
  function updateClock() {
    const now = new Date();
    const pad = (x) => String(x).padStart(2, '0');
    const clock = $('hero-clock');
    if (clock) clock.textContent = `${pad(now.getHours())}:${pad(now.getMinutes())}`;
    const weekdays = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六'];
    const date = $('hero-date');
    if (date) date.textContent = `${now.getMonth() + 1}月${now.getDate()}日 ${weekdays[now.getDay()]}`;
    const h = now.getHours();
    const greet =
      h < 5 ? '夜深了' : h < 9 ? '早上好' : h < 12 ? '上午好' : h < 14 ? '中午好' : h < 18 ? '下午好' : h < 23 ? '晚上好' : '夜深了';
    const g = $('hero-greet');
    if (g) g.textContent = greet;
  }

  // -------------------------------------------------------------------------
  // 标签页管理
  // -------------------------------------------------------------------------
  function attachWebview(tab, url) {
    const wv = document.createElement('webview');
    wv.className = 'tab-view';
    wv.setAttribute('partition', 'persist:aurora');
    wv.setAttribute('allowpopups', '');
    wv.setAttribute('src', url);

    const find = () => state.tabs.find((t) => t.id === tab.id) || null;

    wv.addEventListener('did-start-loading', () => {
      const t = find();
      if (!t) return;
      t.loading = true;
      t.error = null;
      if (state.activeId === t.id) {
        hideError();
        refreshToolbar();
        closePermPopover();
      }
    });

    wv.addEventListener('did-stop-loading', () => {
      const t = find();
      if (!t) return;
      t.loading = false;
      if (state.activeId === t.id) refreshToolbar();
    });

    wv.addEventListener('did-navigate', (e) => {
      const t = find();
      if (!t) return;
      t.url = e.url || t.url;
      t.error = null;
      if (state.activeId === t.id) refreshToolbar();
    });

    wv.addEventListener('did-navigate-in-page', (e) => {
      const t = find();
      if (!t || !e.isMainFrame) return;
      t.url = e.url || t.url;
      if (state.activeId === t.id) refreshToolbar();
    });

    wv.addEventListener('page-title-updated', (e) => {
      const t = find();
      if (!t) return;
      const title = String((e && e.title) || '').trim();
      t.title = title || hostOf(t.url) || '新标签页';
      renderTabs();
    });

    wv.addEventListener('page-favicon-updated', (e) => {
      const t = find();
      if (!t) return;
      const list = (e && e.favicons) || [];
      t.favicon = list.length ? list[list.length - 1] : null;
      renderTabs();
    });

    wv.addEventListener('did-fail-load', (e) => {
      const t = find();
      if (!t) return;
      if (!e.isMainFrame || e.errorCode === -3) return;
      t.loading = false;
      t.error = {
        code: e.errorCode,
        desc: e.errorDescription || '加载失败',
        url: e.validatedURL || t.url,
      };
      if (state.activeId === t.id) {
        refreshToolbar();
        showError(t.error);
      }
    });

    wv.addEventListener('dom-ready', () => {
      const t = find();
      if (t && state.activeId === t.id) refreshToolbar();
    });

    wv.addEventListener('render-process-gone', () => {
      const t = find();
      if (!t) return;
      toast('页面进程意外退出，已可重新载入');
    });

    tab.webview = wv;
    $('webviews').appendChild(wv);
  }

  function createTab(input, opts = {}) {
    const target = String(input || 'start').trim();
    const isStart = target === 'start';
    const tab = {
      id: state.nextId++,
      isStart,
      title: isStart ? '起始页' : '加载中…',
      url: isStart ? '' : target,
      loading: !isStart,
      favicon: null,
      error: null,
      webview: null,
    };
    if (!isStart) attachWebview(tab, target);
    state.tabs.push(tab);
    if (opts.activate !== false) {
      selectTab(tab.id);
    } else {
      renderTabs();
      syncContentVisibility();
    }
    return tab;
  }

  function selectTab(id) {
    const tab = state.tabs.find((t) => t.id === id);
    if (!tab) return;
    state.activeId = id;
    closePermPopover();
    renderTabs();
    syncContentVisibility();
    refreshToolbar();
  }

  function closeTab(id) {
    const idx = state.tabs.findIndex((t) => t.id === id);
    if (idx < 0) return;
    const [tab] = state.tabs.splice(idx, 1);
    if (tab.webview) {
      try {
        tab.webview.remove();
      } catch {
        /* ignore */
      }
    }
    if (!state.tabs.length) {
      createTab('start');
      return;
    }
    if (state.activeId === id) {
      const next = state.tabs[Math.min(idx, state.tabs.length - 1)];
      selectTab(next.id);
    } else {
      renderTabs();
      syncContentVisibility();
    }
  }

  function renderTabs() {
    const container = $('tabs');
    if (!container) return;
    const frag = document.createDocumentFragment();
    for (const tab of state.tabs) {
      const el = document.createElement('div');
      el.className = 'tab' + (tab.id === state.activeId ? ' active' : '');
      el.dataset.id = String(tab.id);
      el.setAttribute('role', 'tab');
      el.title = tab.title || '';
      let fav;
      if (tab.isStart) {
        fav = `<span class="tab-favicon start">${ICONS.sparkles}</span>`;
      } else if (tab.favicon) {
        fav = `<span class="tab-favicon"><img src="${escapeHtml(tab.favicon)}" alt="" draggable="false"></span>`;
      } else {
        fav = `<span class="tab-favicon">${ICONS.globe}</span>`;
      }
      el.innerHTML = `${fav}<span class="tab-title">${escapeHtml(tab.title || '新标签页')}</span><button class="tab-close" type="button" title="关闭标签页" aria-label="关闭标签页">${ICONS.close}</button>`;
      frag.appendChild(el);
    }
    container.innerHTML = '';
    container.appendChild(frag);
  }

  function syncContentVisibility() {
    const active = activeTab();
    const showStart = !active || active.isStart;
    $('app').classList.toggle('is-start', !!showStart);
    $('app').classList.toggle('is-web', !showStart);
    $('start-view').hidden = !showStart;

    for (const tab of state.tabs) {
      if (!tab.webview) continue;
      const visible = !!active && tab.id === active.id && !tab.error && !tab.isStart;
      tab.webview.classList.toggle('active', visible);
    }
    if (showStart) hideError();
    else if (active && active.error) showError(active.error);
    else hideError();
  }

  // -------------------------------------------------------------------------
  // 地址栏与导航
  // -------------------------------------------------------------------------
  function normalizeInput(raw) {
    const text = String(raw || '').trim();
    if (!text) return null;

    // 带协议的输入
    if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(text)) {
      try {
        const u = new URL(text);
        if (u.protocol === 'http:' || u.protocol === 'https:') return u.href;
        if (u.protocol === 'file:') return null; // 安全策略：不主动打开本地文件
      } catch {
        /* 落回搜索 */
      }
      if (!/^https?:/i.test(text)) {
        return `https://www.bing.com/search?q=${encodeURIComponent(text)}`;
      }
    }

    if (/^(localhost|127\.0\.0\.1|\[::1\])(:\d+)?(\/.*)?$/i.test(text)) return `http://${text}`;
    if (/^(\d{1,3}\.){3}\d{1,3}(:\d+)?(\/.*)?$/.test(text)) return `http://${text}`;
    if (!/\s/.test(text) && /^[^\s/]+\.[a-zA-Z]{2,}(:\d+)?(\/.*)?$/.test(text)) return `https://${text}`;
    return `https://www.bing.com/search?q=${encodeURIComponent(text)}`;
  }

  function openUrl(url, opts = {}) {
    const active = activeTab();
    if (!opts.newTab && active && active.isStart) {
      // 把起始页就地升级成网页标签，保留标签位置
      active.isStart = false;
      active.url = url;
      active.title = '加载中…';
      active.loading = true;
      active.error = null;
      active.favicon = null;
      attachWebview(active, url);
      syncContentVisibility();
      refreshToolbar();
      renderTabs();
      return active;
    }
    return createTab(url);
  }

  function navigateActive(url) {
    const active = activeTab();
    if (!active || active.isStart || !active.webview) return openUrl(url);
    active.error = null;
    active.loading = true;
    active.url = url;
    hideError();
    syncContentVisibility();
    refreshToolbar();
    try {
      active.webview.loadURL(url);
    } catch {
      active.webview.setAttribute('src', url);
    }
    return active;
  }

  function navigateFromInput(text) {
    const url = normalizeInput(text);
    if (!url) return;
    const active = activeTab();
    if (active && active.isStart) openUrl(url);
    else navigateActive(url);
    const input = $('address-input');
    input.blur();
  }

  function openStart() {
    const active = activeTab();
    if (active && active.isStart) return;
    createTab('start');
    setTimeout(() => {
      const input = $('address-input');
      if (input) input.focus();
    }, 30);
  }

  function refreshToolbar() {
    const active = activeTab();
    const isWeb = !!(active && !active.isStart && active.webview);
    const input = $('address-input');

    if (document.activeElement !== input) {
      input.value = isWeb ? active.url || '' : '';
    }
    $('address-pill').classList.toggle('has-value', !!input.value);

    let canBack = false;
    let canFwd = false;
    if (isWeb) {
      try {
        canBack = active.webview.canGoBack();
        canFwd = active.webview.canGoForward();
      } catch {
        /* webview 尚未 ready */
      }
    }
    $('btn-back').disabled = !canBack;
    $('btn-forward').disabled = !canFwd;

    const reloadBtn = $('btn-reload');
    const loading = !!(isWeb && active.loading);
    reloadBtn.innerHTML = loading ? ICONS.close : ICONS.reload;
    reloadBtn.title = loading ? '停止加载' : '重新载入 (Ctrl+R)';

    if (!isWeb) hideError();
  }

  function showError(err) {
    const desc = $('error-desc');
    const parts = [];
    if (err && err.code != null) parts.push(`错误代码 ${err.code}`);
    if (err && err.desc) parts.push(err.desc);
    if (err && err.url) parts.push(err.url);
    desc.textContent = parts.join(' · ') || '页面加载失败';
    $('error-view').hidden = false;
    const active = activeTab();
    if (active && active.webview) active.webview.classList.remove('active');
  }

  function hideError() {
    const view = $('error-view');
    if (view) view.hidden = true;
  }

  function reloadOrStop() {
    const active = activeTab();
    if (!active || active.isStart || !active.webview) return;
    if (active.loading) {
      try {
        active.webview.stop();
      } catch {
        /* ignore */
      }
    } else {
      active.error = null;
      hideError();
      syncContentVisibility();
      try {
        active.webview.reload();
      } catch {
        /* ignore */
      }
    }
  }

  function focusAddress() {
    const input = $('address-input');
    input.focus();
    input.select();
  }

  // -------------------------------------------------------------------------
  // 起始页
  // -------------------------------------------------------------------------
  function renderFavorites() {
    const wrap = $('favorites');
    if (!wrap) return;
    wrap.innerHTML = FAVORITES.map(
      (f, i) => `
      <button class="fav" type="button" data-fav="${i}" title="${escapeHtml(f.label)}">
        <span class="fav-icon" style="background:${f.bg}">${ICONS[f.icon] || ICONS.globe}</span>
        <span class="fav-label">${escapeHtml(f.label)}</span>
      </button>`
    ).join('');
  }

  async function handleFavorite(key) {
    switch (key) {
      case 'ota':
        openOtaPanel('wifi');
        break;
      case 'ble':
        openUrl(`${localBase()}/demo#ble`);
        break;
      case 'serial':
        openUrl(`${localBase()}/demo#serial`);
        break;
      case 'mock':
        openOtaPanel('wifi');
        $('ota-url').value = `${localBase()}/mock-device`;
        probeDevice();
        break;
      case 'example':
        openUrl('https://example.com');
        break;
      case 'github':
        openUrl('https://github.com');
        break;
      case 'bing':
        openUrl('https://www.bing.com');
        break;
      case 'demo':
      default:
        openUrl(`${localBase()}/demo`);
        break;
    }
  }

  // -------------------------------------------------------------------------
  // 权限中心浮层
  // -------------------------------------------------------------------------
  function renderPermPopover() {
    const list = $('perm-list');
    if (list) {
      list.innerHTML = PERM_CAPS.map(
        (name) => `<div class="perm-item">${ICONS.check}<span>${escapeHtml(name)}</span></div>`
      ).join('');
    }
    const logBox = $('perm-log');
    if (logBox) {
      if (!state.permissionsLog.length) {
        logBox.innerHTML = '<div class="perm-log-empty">暂无授权记录，打开自检页并请求蓝牙 / 串口权限试试</div>';
      } else {
        logBox.innerHTML = state.permissionsLog
          .slice(0, 8)
          .map(
            (item) =>
              `<div class="perm-log-item"><span class="t">${formatTime(item.at)}</span><span class="d">${escapeHtml(
                item.label
              )} · ${escapeHtml(hostOf(item.origin))}${item.detail ? ' · ' + escapeHtml(item.detail) : ''}</span></div>`
          )
          .join('');
      }
    }
    const toggle = $('toggle-auto-ble');
    if (toggle) toggle.checked = !!state.settings.autoSelectBluetooth;
  }

  function openPermPopover() {
    renderPermPopover();
    $('perm-popover').hidden = false;
    $('btn-perm').classList.add('active');
  }

  function closePermPopover() {
    const pop = $('perm-popover');
    if (!pop || pop.hidden) return;
    pop.hidden = true;
    $('btn-perm').classList.remove('active');
  }

  function togglePermPopover() {
    if ($('perm-popover').hidden) openPermPopover();
    else closePermPopover();
  }

  // -------------------------------------------------------------------------
  // 蓝牙设备弹窗
  // -------------------------------------------------------------------------
  function showBleModal(payload) {
    state.ble.open = true;
    const modal = $('ble-modal');
    modal.hidden = false;
    $('ble-sub').textContent = `来源：${payload.origin || '当前网页'}`;
    const list = payload.list || [];
    const listEl = $('ble-list');
    if (!list.length) {
      listEl.innerHTML = '<div class="ble-scanning"><span class="spinner"></span><span>正在扫描附近的蓝牙设备…</span></div>';
    } else {
      listEl.innerHTML = list
        .map(
          (d) =>
            `<button class="ble-device" type="button" data-id="${escapeHtml(d.deviceId)}">
               <span class="ble-device-icon">${ICONS.bluetooth}</span>
               <span class="ble-device-text">
                 <span class="ble-device-name">${escapeHtml(d.deviceName || '未命名蓝牙设备')}</span>
                 <span class="ble-device-id">${escapeHtml(String(d.deviceId || ''))}</span>
               </span>
             </button>`
        )
        .join('');
    }
  }

  function hideBleModal() {
    state.ble.open = false;
    $('ble-modal').hidden = true;
  }

  // -------------------------------------------------------------------------
  // OTA 控制台
  // -------------------------------------------------------------------------
  function setOtaTab(tab) {
    state.ota.tab = tab === 'ble' ? 'ble' : 'wifi';
    document.querySelectorAll('#ota-tabs .seg-btn').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.tab === state.ota.tab);
    });
    $('ota-tab-wifi').classList.toggle('active', state.ota.tab === 'wifi');
    $('ota-tab-ble').classList.toggle('active', state.ota.tab === 'ble');
  }

  function openOtaPanel(tab) {
    state.ota.open = true;
    if (tab) setOtaTab(tab);
    const panel = $('ota-panel');
    panel.classList.add('open');
    panel.setAttribute('aria-hidden', 'false');
    $('btn-ota').classList.add('active');
    closePermPopover();
    if (!state.ota.logReady) {
      state.ota.logReady = true;
      otaLog('OTA 控制台已就绪，已自动填入内置模拟设备地址', 'blue');
      otaLog('提示：可点击「检测设备」确认链路，再选择固件开始升级', 'dim');
    }
  }

  function closeOtaPanel() {
    state.ota.open = false;
    const panel = $('ota-panel');
    panel.classList.remove('open');
    panel.setAttribute('aria-hidden', 'true');
    $('btn-ota').classList.remove('active');
  }

  function toggleOtaPanel() {
    if (state.ota.open) closeOtaPanel();
    else openOtaPanel();
  }

  function otaLog(text, tone) {
    const box = $('ota-log');
    if (!box) return;
    const line = document.createElement('div');
    line.className = 'log-line' + (tone ? ` ${tone}` : '');
    const time = document.createElement('span');
    time.className = 'log-time';
    time.textContent = formatTime(Date.now());
    const body = document.createElement('span');
    body.textContent = String(text);
    line.appendChild(time);
    line.appendChild(body);
    box.appendChild(line);
    while (box.children.length > 180) box.removeChild(box.firstChild);
    box.scrollTop = box.scrollHeight;
  }

  function setProbeResult(text, tone) {
    const el = $('probe-result');
    if (!el) return;
    el.hidden = false;
    el.className = 'probe-result' + (tone && tone !== 'ok' ? ` ${tone}` : '');
    el.textContent = text;
  }

  async function probeDevice() {
    const base = $('ota-url').value.trim().replace(/\/+$/, '');
    if (!base) {
      toast('请先填写设备地址');
      return;
    }
    if (!/^https?:\/\//i.test(base)) {
      setProbeResult('连接失败：设备地址需以 http:// 或 https:// 开头', 'err');
      otaLog('检测失败：设备地址需以 http:// 或 https:// 开头', 'err');
      return;
    }
    const seq = ++state.ota.probeSeq;
    setProbeResult('正在探测设备…', 'pending');
    otaLog(`正在探测 ${base}/api/info …`, 'dim');
    let res;
    try {
      res = await window.aurora.ota.probe(`${base}/api/info`);
    } catch (err) {
      res = { ok: false, error: (err && err.message) || '探测失败' };
    }
    if (seq !== state.ota.probeSeq) return;

    if (res && res.ok) {
      let summary = `HTTP ${res.status}`;
      try {
        const j = JSON.parse(res.body);
        summary = `${j.device || '设备'} · 固件 ${j.firmware || j.version || '未知'} · ${j.chip || '未知芯片'}`;
      } catch {
        summary = String(res.body || '').slice(0, 120) || summary;
      }
      setProbeResult(`已连接：${summary}`, 'ok');
      otaLog(`检测成功（${res.status}，${res.durationMs || 0}ms）：${summary}`, 'ok');
    } else {
      const msg = res && res.status ? `HTTP ${res.status}：${String(res.body || '').slice(0, 140)}` : (res && res.error) || '无法连接';
      setProbeResult(`连接失败：${msg}`, 'err');
      otaLog(`检测失败：${msg}`, 'err');
    }
  }

  function setFirmware(fw) {
    state.ota.firmware = fw;
    $('fw-name').textContent = fw.name;
    $('fw-sub').textContent = `${formatBytes(fw.bytes.length)} · 已准备好，点击「开始升级」上传`;
    $('btn-pick-file').classList.add('has-file');
  }

  function clearFirmware() {
    state.ota.firmware = null;
    $('ota-file').value = '';
    $('fw-name').textContent = '点击选择固件文件';
    $('fw-sub').textContent = '也可以先生成一份测试固件来体验完整流程';
    $('btn-pick-file').classList.remove('has-file');
  }

  async function handleFirmwareFile(file) {
    if (!file) return;
    if (file.size === 0) {
      toast('固件文件为空，请重新选择');
      return;
    }
    if (file.size > 64 * 1024 * 1024) {
      toast('固件超过 64MB 限制');
      $('ota-file').value = '';
      return;
    }
    try {
      const buffer = await file.arrayBuffer();
      setFirmware({ name: file.name, bytes: new Uint8Array(buffer) });
      otaLog(`已选择固件：${file.name}（${formatBytes(file.size)}）`, 'blue');
    } catch (err) {
      toast('读取固件失败：' + ((err && err.message) || '未知错误'));
    }
  }

  function generateTestFirmware() {
    const size = Math.round(1.5 * 1024 * 1024);
    const bytes = new Uint8Array(size);
    const head = new TextEncoder().encode('AURORA-FW-DEMO\0');
    bytes.set(head, 0);
    for (let i = head.length; i < size; i += 1) {
      bytes[i] = (i * 31 + 7) & 0xff;
    }
    setFirmware({ name: 'aurora-demo-1.5MB.bin', bytes });
    otaLog(`已生成测试固件 aurora-demo-1.5MB.bin（${formatBytes(size)}）`, 'blue');
    toast('已生成 1.5MB 测试固件');
  }

  function setUploadUi(phase, percent, text) {
    const wrap = $('ota-progress');
    wrap.classList.remove('done', 'error');
    if (phase === 'done') wrap.classList.add('done');
    if (phase === 'error') wrap.classList.add('error');
    const pct = Math.max(0, Math.min(100, Math.round(Number(percent) || 0)));
    $('upload-fill').style.width = `${pct}%`;
    $('upload-pct').textContent = `${pct}%`;
    $('upload-status').textContent = text || (phase === 'uploading' ? '正在写入固件' : '等待开始');
  }

  async function startUpload() {
    if (state.ota.uploading) return;
    if (!state.ota.firmware) {
      toast('请先选择固件文件，或点击生成测试固件');
      otaLog('未选择固件，已取消升级', 'err');
      return;
    }
    const base = $('ota-url').value.trim().replace(/\/+$/, '');
    if (!/^https?:\/\//i.test(base)) {
      toast('设备地址需以 http:// 或 https:// 开头');
      otaLog('升级失败：设备地址不合法', 'err');
      return;
    }

    const fw = state.ota.firmware;
    const mode = $('ota-mode').value === 'form' ? 'form' : 'raw';
    const id = `up-${Date.now()}`;
    state.ota.uploading = true;
    state.ota.uploadId = id;
    state.ota.progress = 0;
    $('btn-upload').disabled = true;
    $('btn-upload').textContent = '升级中…';
    setUploadUi('uploading', 0, '正在建立连接…');
    otaLog(`开始升级 → ${base}/update`, 'blue');
    otaLog(`固件：${fw.name}（${formatBytes(fw.bytes.length)}）· 方式：${mode === 'form' ? 'multipart 表单字段 firmware' : '原始二进制 POST'}`, 'dim');

    const startedAt = performance.now();
    let res;
    try {
      res = await window.aurora.ota.upload({
        id,
        url: `${base}/update`,
        method: 'POST',
        mode,
        field: 'firmware',
        filename: fw.name,
        bytes: fw.bytes,
      });
    } catch (err) {
      res = { ok: false, error: (err && err.message) || '上传调用失败' };
    }
    const cost = Math.round(performance.now() - startedAt);
    state.ota.uploading = false;
    state.ota.uploadId = null;
    $('btn-upload').disabled = false;
    $('btn-upload').textContent = '开始升级';

    if (res && res.ok) {
      let summary = '';
      try {
        const j = JSON.parse(res.body);
        summary = j.message
          ? `${j.message}（${formatBytes(j.bytes || res.bytes)}，SHA ${String(j.sha256 || '').slice(0, 8)}）`
          : res.body;
      } catch {
        summary = String(res.body || '').slice(0, 200);
      }
      setUploadUi('done', 100, '升级完成，设备已重启');
      otaLog(`升级成功 · HTTP ${res.status} · 耗时 ${cost}ms`, 'ok');
      if (summary) otaLog(`设备返回：${summary}`, 'dim');
      toast('固件升级成功');
    } else {
      const msg = res && res.error ? res.error : res && res.status ? `HTTP ${res.status}：${String(res.body || '').slice(0, 160)}` : '未知错误';
      setUploadUi('error', state.ota.progress, '升级失败');
      otaLog(`升级失败：${msg}`, 'err');
      toast('固件升级失败');
    }
  }

  // -------------------------------------------------------------------------
  // 快捷键动作
  // -------------------------------------------------------------------------
  function cycleTab(dir) {
    if (state.tabs.length < 2) return;
    const idx = state.tabs.findIndex((t) => t.id === state.activeId);
    const next = (idx + dir + state.tabs.length) % state.tabs.length;
    selectTab(state.tabs[next].id);
  }

  function handleShortcut(action) {
    const active = activeTab();
    const web = active && !active.isStart && active.webview ? active.webview : null;
    switch (action) {
      case 'new-tab':
        createTab('start');
        setTimeout(focusAddress, 40);
        break;
      case 'close-tab':
        if (active) closeTab(active.id);
        break;
      case 'focus-address':
        focusAddress();
        break;
      case 'reload':
        reloadOrStop();
        break;
      case 'home':
        openStart();
        break;
      case 'back':
        if (web) {
          try {
            if (web.canGoBack()) web.goBack();
          } catch {
            /* ignore */
          }
        }
        break;
      case 'forward':
        if (web) {
          try {
            if (web.canGoForward()) web.goForward();
          } catch {
            /* ignore */
          }
        }
        break;
      case 'next-tab':
        cycleTab(1);
        break;
      case 'prev-tab':
        cycleTab(-1);
        break;
      case 'toggle-ota':
        toggleOtaPanel();
        break;
      case 'devtools':
        if (web) {
          try {
            web.openDevTools();
          } catch {
            /* ignore */
          }
        }
        break;
      default:
        break;
    }
  }

  // -------------------------------------------------------------------------
  // 事件绑定
  // -------------------------------------------------------------------------
  function bindEvents() {
    // 窗口控制
    $('tl-close').addEventListener('click', () => window.aurora.window.close());
    $('tl-min').addEventListener('click', () => window.aurora.window.minimize());
    $('tl-max').addEventListener('click', () => window.aurora.window.toggleMaximize());

    // 导航
    $('btn-back').addEventListener('click', () => {
      const active = activeTab();
      if (active && active.webview) {
        try {
          if (active.webview.canGoBack()) active.webview.goBack();
        } catch {
          /* ignore */
        }
      }
    });
    $('btn-forward').addEventListener('click', () => {
      const active = activeTab();
      if (active && active.webview) {
        try {
          if (active.webview.canGoForward()) active.webview.goForward();
        } catch {
          /* ignore */
        }
      }
    });
    $('btn-reload').addEventListener('click', reloadOrStop);
    $('btn-home').addEventListener('click', openStart);

    // 地址栏
    $('address-form').addEventListener('submit', (e) => {
      e.preventDefault();
      navigateFromInput($('address-input').value);
    });
    $('address-input').addEventListener('input', () => {
      $('address-pill').classList.toggle('has-value', !!$('address-input').value);
      closePermPopover();
    });
    $('address-input').addEventListener('focus', () => {
      $('address-input').select();
      closePermPopover();
    });
    $('address-input').addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        const active = activeTab();
        $('address-input').value = active && !active.isStart ? active.url || '' : '';
        $('address-input').blur();
      }
    });

    // 弹层按钮
    $('btn-perm').addEventListener('click', (e) => {
      e.stopPropagation();
      togglePermPopover();
    });
    $('btn-ota').addEventListener('click', () => toggleOtaPanel());
    $('ota-close').addEventListener('click', closeOtaPanel);

    // 标签栏
    $('tabs').addEventListener('click', (e) => {
      const tabEl = e.target.closest('.tab');
      if (!tabEl) return;
      const id = Number(tabEl.dataset.id);
      if (e.target.closest('.tab-close')) {
        e.stopPropagation();
        closeTab(id);
      } else {
        selectTab(id);
      }
    });
    $('tabs').addEventListener('mousedown', (e) => {
      if (e.button !== 1) return;
      const tabEl = e.target.closest('.tab');
      if (!tabEl) return;
      e.preventDefault();
      closeTab(Number(tabEl.dataset.id));
    });
    $('tab-add').addEventListener('click', () => {
      createTab('start');
      setTimeout(focusAddress, 40);
    });

    // 起始页
    $('start-search-form').addEventListener('submit', (e) => {
      e.preventDefault();
      const value = $('start-search-input').value;
      $('start-search-input').blur();
      navigateFromInput(value);
    });
    $('favorites').addEventListener('click', (e) => {
      const btn = e.target.closest('.fav');
      if (!btn) return;
      const fav = FAVORITES[Number(btn.dataset.fav)];
      if (fav) handleFavorite(fav.key);
    });
    $('card-btn-ota').addEventListener('click', () => openOtaPanel('wifi'));
    $('card-btn-demo').addEventListener('click', () => openUrl(`${localBase()}/demo`));
    $('card-btn-perm').addEventListener('click', () => openPermPopover());

    // 错误页
    $('error-retry').addEventListener('click', () => {
      const active = activeTab();
      if (!active || active.isStart || !active.webview) return;
      const target = active.url;
      active.error = null;
      active.loading = true;
      hideError();
      syncContentVisibility();
      refreshToolbar();
      try {
        active.webview.loadURL(target);
      } catch {
        /* ignore */
      }
    });
    $('error-home').addEventListener('click', openStart);

    // OTA 面板
    $('ota-tabs').addEventListener('click', (e) => {
      const btn = e.target.closest('.seg-btn');
      if (btn) setOtaTab(btn.dataset.tab);
    });
    $('btn-probe').addEventListener('click', probeDevice);
    $('ota-url').addEventListener('keydown', (e) => {
      if (e.key === 'Enter') {
        e.preventDefault();
        probeDevice();
      }
    });
    $('btn-pick-file').addEventListener('click', () => $('ota-file').click());
    $('ota-file').addEventListener('change', () => {
      const file = $('ota-file').files && $('ota-file').files[0];
      handleFirmwareFile(file);
    });
    $('btn-gen-fw').addEventListener('click', generateTestFirmware);
    $('btn-upload').addEventListener('click', startUpload);
    $('btn-open-ble-demo').addEventListener('click', () => openUrl(`${localBase()}/demo#ble`));
    $('btn-open-serial-demo').addEventListener('click', () => openUrl(`${localBase()}/demo#serial`));

    // 权限开关
    $('toggle-auto-ble').addEventListener('change', async (e) => {
      const checked = !!e.target.checked;
      state.settings.autoSelectBluetooth = checked;
      await window.aurora.settings.set({ autoSelectBluetooth: checked });
      toast(checked ? '已开启：自动选择第一个蓝牙设备' : '已关闭：请求蓝牙时会弹出设备列表');
    });

    // 蓝牙弹窗
    $('ble-list').addEventListener('click', (e) => {
      const btn = e.target.closest('.ble-device');
      if (!btn) return;
      window.aurora.ble.select(btn.dataset.id);
    });
    $('ble-cancel').addEventListener('click', () => {
      window.aurora.ble.cancel();
      hideBleModal();
    });
    $('ble-backdrop').addEventListener('click', () => {
      window.aurora.ble.cancel();
      hideBleModal();
    });

    // 全局点击 / 键盘
    document.addEventListener('pointerdown', (e) => {
      const pop = $('perm-popover');
      if (pop.hidden) return;
      if (pop.contains(e.target) || $('btn-perm').contains(e.target)) return;
      closePermPopover();
    });
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        if (!$('ble-modal').hidden) {
          window.aurora.ble.cancel();
          hideBleModal();
        } else if (!$('perm-popover').hidden) {
          closePermPopover();
        } else if (state.ota.open) {
          closeOtaPanel();
        }
      }
    });

    // 来自主进程的事件
    window.aurora.tabs.onOpen((url) => {
      if (/^https?:\/\//i.test(url)) createTab(url);
    });
    window.aurora.tabs.onShortcut((action) => handleShortcut(action));

    window.aurora.permissions.onEvent((entry) => {
      state.permissionsLog.unshift(entry);
      if (state.permissionsLog.length > 60) state.permissionsLog.pop();
      renderPermPopover();
    });

    window.aurora.ble.onDevices((payload) => showBleModal(payload || {}));
    window.aurora.ble.onResolved(() => hideBleModal());
    window.aurora.ble.onAutoSelected((payload) => {
      hideBleModal();
      toast(`已自动选择蓝牙设备：${(payload && payload.deviceName) || '未知设备'}`);
    });

    window.aurora.settings.onChanged((next) => {
      state.settings = { ...state.settings, ...(next || {}) };
      const toggle = $('toggle-auto-ble');
      if (toggle) toggle.checked = !!state.settings.autoSelectBluetooth;
    });

    window.aurora.ota.onProgress((p) => {
      if (!state.ota.uploading || !p || p.id !== state.ota.uploadId) return;
      if (p.phase === 'uploading') {
        state.ota.progress = p.percent;
        setUploadUi('uploading', p.percent, `正在写入固件 ${formatBytes(p.sent)} / ${formatBytes(p.total)}`);
      }
    });

    window.aurora.window.onMaximized((value) => {
      $('app').classList.toggle('maximized', !!value);
      $('tl-max').title = value ? '还原' : '最大化';
    });
  }

  // -------------------------------------------------------------------------
  // 启动
  // -------------------------------------------------------------------------
  async function init() {
    if (!window.aurora) {
      document.body.innerHTML = '<p style="padding:24px;font-family:sans-serif">请在 Electron 中启动本应用（npm start）</p>';
      return;
    }

    bindEvents();
    updateClock();
    setInterval(updateClock, 1000);

    try {
      state.appInfo = await window.aurora.app.info();
      state.settings = await window.aurora.settings.get();
      state.permissionsLog = await window.aurora.permissions.recent();
    } catch (err) {
      console.error('初始化失败', err);
    }

    const base = localBase();
    const otaUrl = $('ota-url');
    if (otaUrl) otaUrl.value = `${base}/mock-device`;

    renderFavorites();
    renderPermPopover();
    $('perm-count').textContent = String(PERM_CAPS.length);
    $('perm-chips').innerHTML = ['蓝牙', '串口', 'USB', 'HID', '本地网络', '自签名 HTTPS']
      .map((name) => `<span class="perm-chip">${name}</span>`)
      .join('');

    createTab('start');
    window.__auroraReady = true;

    // 供自动化冒烟测试驱动（用户正常使用时无影响）
    window.__auroraTest = {
      state,
      createTab,
      closeTab,
      selectTab,
      openUrl,
      openStart,
      openOtaPanel,
      closeOtaPanel,
      openPermPopover,
      closePermPopover,
      navigateFromInput,
      probeDevice,
      setFirmware,
      generateTestFirmware,
      startUpload,
      setOtaTab,
      getActive: () => {
        const t = activeTab();
        if (!t) return null;
        return { id: t.id, title: t.title, url: t.url, isStart: t.isStart, loading: t.loading, hasError: !!t.error };
      },
      getSummary: () => ({
        tabs: state.tabs.map((t) => ({ id: t.id, title: t.title, url: t.url, isStart: t.isStart, loading: t.loading })),
        activeId: state.activeId,
        ota: { open: state.ota.open, uploading: state.ota.uploading, firmware: state.ota.firmware ? state.ota.firmware.name : null, progress: state.ota.progress },
        settings: { ...state.settings },
        appInfo: state.appInfo,
        permissionsLogCount: state.permissionsLog.length,
      }),
      evalActive: async (code) => {
        const t = activeTab();
        if (!t || !t.webview) throw new Error('当前不是网页标签');
        return t.webview.executeJavaScript(code, true);
      },
      click: (id) => {
        const el = $(id);
        if (!el) throw new Error(`找不到元素 ${id}`);
        el.click();
      },
    };
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
