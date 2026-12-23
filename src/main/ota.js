'use strict';

/**
 * 本地 OTA 服务模块
 * ------------------------------------------------------------
 * 1. 内置一个只监听 127.0.0.1 的 HTTP 服务：
 *    - /             → 权限自检页面（Web Bluetooth / Web Serial / WebUSB / 本地网络）
 *    - /mock-device  → 模拟一台 ESP32 设备（GET /api/info，POST /update 接收固件）
 * 2. 提供主进程侧的真实上传通道：不受 CORS / 混合内容 / 私有网络策略限制，
 *    可以把固件直接 POST 到局域网内的真实设备（默认原始二进制，也支持 multipart 表单）。
 */

const http = require('node:http');
const https = require('node:https');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const state = {
  server: null,
  port: 0,
  pagesDir: '',
  requests: [],
  uploads: [],
  mock: { version: '1.4.2', bootCount: 0, lastSize: 0, lastSha: '' },
};

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, OPTIONS, HEAD',
  'Access-Control-Allow-Headers': 'Content-Type, X-OTA-Filename, X-Requested-With, *',
  'Access-Control-Expose-Headers': '*',
};

function json(res, status, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Cache-Control': 'no-store',
    ...CORS_HEADERS,
  });
  res.end(body);
}

function readBody(req, limitBytes = 64 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > limitBytes) {
        reject(new Error('请求体过大'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

function serveStatic(res, filePath, contentType) {
  fs.readFile(filePath, (err, data) => {
    if (err) {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('404 Not Found');
      return;
    }
    res.writeHead(200, {
      'Content-Type': contentType,
      'Content-Length': data.length,
      'Cache-Control': 'no-store',
    });
    res.end(data);
  });
}

function handleRequest(req, res) {
  const u = new URL(req.url, 'http://127.0.0.1');
  const pathname = u.pathname;
  state.requests.push({ at: Date.now(), method: req.method, path: pathname });
  if (state.requests.length > 200) state.requests.shift();

  if (req.method === 'OPTIONS') {
    res.writeHead(204, CORS_HEADERS);
    res.end();
    return;
  }

  // ---------- 模拟设备 ----------
  if (pathname === '/mock-device/api/info' && req.method === 'GET') {
    json(res, 200, {
      ok: true,
      device: 'Aurora Mock ESP32-S3',
      chip: 'ESP32-S3 (模拟)',
      firmware: state.mock.version,
      flashSizeKB: 8192,
      freeHeapKB: 212,
      supportsOta: true,
      bootCount: state.mock.bootCount,
      ip: '127.0.0.1',
      note: '这是浏览器内置的模拟设备，用来验证 Wi-Fi OTA 全链路',
    });
    return;
  }

  if ((pathname === '/mock-device/update' || pathname === '/mock-device') && ['POST', 'PUT'].includes(req.method)) {
    const fail = String(req.headers['x-ota-fail'] || '') === '1' || u.searchParams.get('fail') === '1';
    readBody(req)
      .then((buf) => {
        if (fail) {
          json(res, 500, { ok: false, error: '模拟写入失败（已按请求返回错误）' });
          return;
        }
        if (buf.length === 0) {
          json(res, 400, { ok: false, error: '固件内容为空' });
          return;
        }
        const sha = crypto.createHash('sha256').update(buf).digest('hex').slice(0, 16);
        state.mock.bootCount += 1;
        state.mock.version = `1.4.2+ota.${state.mock.bootCount}`;
        state.mock.lastSize = buf.length;
        state.mock.lastSha = sha;
        state.uploads.push({ at: Date.now(), bytes: buf.length, sha });
        json(res, 200, {
          ok: true,
          bytes: buf.length,
          sha256: sha,
          message: '固件校验通过，模拟设备已重启',
          firmware: state.mock.version,
        });
      })
      .catch((err) => json(res, 413, { ok: false, error: err.message }));
    return;
  }

  // ---------- 本地页面 ----------
  if (req.method === 'GET' || req.method === 'HEAD') {
    if (pathname === '/' || pathname === '/demo' || pathname === '/demo/' || pathname === '/index.html') {
      serveStatic(res, path.join(state.pagesDir, 'demo.html'), 'text/html; charset=utf-8');
      return;
    }
    if (pathname === '/health') {
      json(res, 200, { ok: true, port: state.port, name: 'aurora-local' });
      return;
    }
  }

  json(res, 404, { ok: false, error: 'Not Found' });
}

function startLocalServer({ pagesDir, preferredPort = 47800 }) {
  state.pagesDir = pagesDir;
  return new Promise((resolve, reject) => {
    let port = preferredPort;
    let attempts = 0;

    const tryListen = () => {
      const server = http.createServer(handleRequest);
      server.once('error', (err) => {
        if (err && err.code === 'EADDRINUSE' && attempts < 20) {
          attempts += 1;
          port += 1;
          tryListen();
        } else {
          reject(err);
        }
      });
      server.listen(port, '127.0.0.1', () => {
        state.server = server;
        state.port = port;
        resolve({ port, url: `http://127.0.0.1:${port}` });
      });
    };

    tryListen();
  });
}

// ---------------------------------------------------------------------------
// 主进程侧 HTTP 通道（探测设备 / 上传固件）
// ---------------------------------------------------------------------------

function isHttpUrl(urlStr) {
  try {
    const u = new URL(urlStr);
    return u.protocol === 'http:' || u.protocol === 'https:';
  } catch {
    return false;
  }
}

function probeDevice(urlStr, timeoutMs = 5000) {
  return new Promise((resolve) => {
    const started = Date.now();
    if (!isHttpUrl(urlStr)) {
      resolve({ ok: false, error: '只支持 http:// 或 https:// 地址' });
      return;
    }
    let u;
    try {
      u = new URL(urlStr);
    } catch (e) {
      resolve({ ok: false, error: '地址格式不正确' });
      return;
    }
    const transport = u.protocol === 'https:' ? https : http;
    const req = transport.request(
      {
        protocol: u.protocol,
        hostname: u.hostname,
        port: u.port || (u.protocol === 'https:' ? 443 : 80),
        path: u.pathname + u.search,
        method: 'GET',
        headers: { Accept: 'application/json, text/plain, */*' },
        rejectUnauthorized: false,
      },
      (res) => {
        const chunks = [];
        let size = 0;
        res.on('data', (c) => {
          size += c.length;
          if (size < 256 * 1024) chunks.push(c);
        });
        res.on('end', () => {
          const body = Buffer.concat(chunks).toString('utf8');
          resolve({
            ok: res.statusCode >= 200 && res.statusCode < 300,
            status: res.statusCode,
            body: body.slice(0, 4000),
            durationMs: Date.now() - started,
          });
        });
      }
    );
    req.setTimeout(timeoutMs, () => req.destroy(new Error(`连接超时（${timeoutMs}ms）`)));
    req.on('error', (err) => {
      resolve({ ok: false, error: err.message || '网络错误', durationMs: Date.now() - started });
    });
    req.end();
  });
}

function buildMultipart(field, filename, bytes) {
  const boundary = '----AuroraOTABoundary' + crypto.randomBytes(8).toString('hex');
  const safeName = String(filename || 'firmware.bin').replace(/["\r\n]/g, '_');
  const head = Buffer.from(
    `--${boundary}\r\n` +
      `Content-Disposition: form-data; name="${String(field || 'firmware').replace(/["\r\n]/g, '_')}"; filename="${safeName}"\r\n` +
      `Content-Type: application/octet-stream\r\n\r\n`
  );
  const tail = Buffer.from(`\r\n--${boundary}--\r\n`);
  return {
    body: Buffer.concat([head, bytes, tail]),
    contentType: `multipart/form-data; boundary=${boundary}`,
  };
}

function toBuffer(input) {
  if (!input) return Buffer.alloc(0);
  if (Buffer.isBuffer(input)) return input;
  if (input instanceof Uint8Array) return Buffer.from(input.buffer, input.byteOffset, input.byteLength);
  if (input instanceof ArrayBuffer) return Buffer.from(new Uint8Array(input));
  if (Array.isArray(input)) return Buffer.from(input);
  if (typeof input === 'string') return Buffer.from(input, 'utf8');
  return Buffer.alloc(0);
}

const delay = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * 上传固件
 * @param {object} payload { url, method, mode: 'raw'|'form', field, filename, bytes }
 * @param {object} hooks { onProgress(info), cancel: { aborted: boolean } }
 */
function uploadFirmware(payload, hooks = {}) {
  const { onProgress } = hooks;
  const cancel = hooks.cancel || { aborted: false };
  return new Promise((resolve) => {
    const started = Date.now();
    if (!isHttpUrl(payload.url)) {
      resolve({ ok: false, error: '升级地址必须是 http:// 或 https://' });
      return;
    }
    const fileBytes = toBuffer(payload.bytes);
    if (fileBytes.length === 0) {
      resolve({ ok: false, error: '固件内容为空，请重新选择固件文件' });
      return;
    }
    if (fileBytes.length > 64 * 1024 * 1024) {
      resolve({ ok: false, error: '固件超过 64MB 限制' });
      return;
    }

    let u;
    try {
      u = new URL(payload.url);
    } catch {
      resolve({ ok: false, error: '升级地址格式不正确' });
      return;
    }

    const mode = payload.mode === 'form' ? 'form' : 'raw';
    let body = fileBytes;
    let contentType = 'application/octet-stream';
    if (mode === 'form') {
      const mp = buildMultipart(payload.field || 'firmware', payload.filename, fileBytes);
      body = mp.body;
      contentType = mp.contentType;
    }

    const transport = u.protocol === 'https:' ? https : http;
    let settled = false;
    const finish = (result) => {
      if (settled) return;
      settled = true;
      resolve(result);
    };

    const req = transport.request(
      {
        protocol: u.protocol,
        hostname: u.hostname,
        port: u.port || (u.protocol === 'https:' ? 443 : 80),
        path: u.pathname + u.search,
        method: String(payload.method || 'POST').toUpperCase(),
        headers: {
          'Content-Type': contentType,
          'Content-Length': body.length,
          'X-OTA-Filename': encodeURIComponent(payload.filename || 'firmware.bin'),
          'Cache-Control': 'no-cache',
          Connection: 'close',
        },
        rejectUnauthorized: false,
      },
      (res) => {
        const chunks = [];
        let size = 0;
        res.on('data', (c) => {
          size += c.length;
          if (size <= 1024 * 1024) chunks.push(c);
        });
        res.on('end', () => {
          const text = Buffer.concat(chunks).toString('utf8');
          const ok = res.statusCode >= 200 && res.statusCode < 300;
          if (onProgress) {
            onProgress({
              phase: ok ? 'done' : 'error',
              sent: body.length,
              total: body.length,
              percent: 100,
            });
          }
          finish({
            ok,
            status: res.statusCode,
            body: text.slice(0, 4000),
            bytes: fileBytes.length,
            encodedBytes: body.length,
            durationMs: Date.now() - started,
          });
        });
        res.on('error', (err) => finish({ ok: false, error: err.message || '读取响应失败' }));
      }
    );

    req.setTimeout(120000, () => req.destroy(new Error('设备响应超时（120s）')));
    req.on('error', (err) => {
      if (onProgress) onProgress({ phase: 'error', sent: 0, total: body.length, percent: 0 });
      finish({
        ok: false,
        error: cancel.aborted ? '已取消升级' : err.message || '网络错误',
        durationMs: Date.now() - started,
      });
    });

    // 分块写入并上报进度（64KB 一块，块间 8ms 让进度条更平滑，实际吞吐仍 > 6MB/s）
    (async () => {
      const chunkSize = 64 * 1024;
      let sent = 0;
      try {
        if (onProgress) {
          onProgress({ phase: 'uploading', sent: 0, total: body.length, percent: 0 });
        }
        while (sent < body.length) {
          if (cancel.aborted) {
            req.destroy(new Error('用户取消了升级'));
            return;
          }
          if (settled) return;
          const chunk = body.subarray(sent, Math.min(sent + chunkSize, body.length));
          const canContinue = req.write(chunk);
          sent += chunk.length;
          if (onProgress) {
            onProgress({
              phase: 'uploading',
              sent,
              total: body.length,
              percent: Math.min(100, Math.floor((sent / body.length) * 100)),
            });
          }
          if (!canContinue) {
            await new Promise((r) => req.once('drain', r));
          }
          if (sent < body.length) await delay(8);
        }
        req.end();
      } catch (err) {
        finish({ ok: false, error: err.message || '发送固件失败' });
      }
    })();
  });
}

function getInfo() {
  return {
    port: state.port,
    baseUrl: `http://127.0.0.1:${state.port}`,
    requests: state.requests,
    uploads: state.uploads,
    mock: { ...state.mock },
  };
}

function stopLocalServer() {
  if (state.server) {
    try {
      state.server.close();
    } catch {
      /* ignore */
    }
    state.server = null;
  }
}

module.exports = { startLocalServer, stopLocalServer, probeDevice, uploadFirmware, getInfo };
