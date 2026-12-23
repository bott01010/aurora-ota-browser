'use strict';

/**
 * 生成应用图标 assets/icon.png（纯 Node 实现，无第三方依赖）
 * 造型：蓝紫渐变圆角方块 + 白色芯片 + 三排引脚，呼应“固件 OTA”主题。
 * 用法：node scripts/make-icon.js
 */

const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');

const SIZE = 256;
const SS = 4; // 4x4 超采样抗锯齿

const CRC_TABLE = (() => {
  const table = new Int32Array(256);
  for (let n = 0; n < 256; n += 1) {
    let c = n;
    for (let k = 0; k < 8; k += 1) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    table[n] = c;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i += 1) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function pngChunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const typeBuf = Buffer.from(type, 'ascii');
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([len, typeBuf, data, crcBuf]);
}

function encodePng(width, height, rgba) {
  const sig = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const stride = width * 4;
  const raw = Buffer.alloc((stride + 1) * height);
  for (let y = 0; y < height; y += 1) {
    raw[y * (stride + 1)] = 0; // filter: none
    rgba.copy(raw, y * (stride + 1) + 1, y * stride, (y + 1) * stride);
  }
  const idat = zlib.deflateSync(raw, { level: 9 });
  return Buffer.concat([sig, pngChunk('IHDR', ihdr), pngChunk('IDAT', idat), pngChunk('IEND', Buffer.alloc(0))]);
}

// ---------- 形状与颜色工具 ----------
function inRoundedRect(x, y, cx, cy, w, h, r) {
  const dx = Math.abs(x - cx) - (w / 2 - r);
  const dy = Math.abs(y - cy) - (h / 2 - r);
  if (dx > r || dy > r) return false;
  if (dx <= 0 || dy <= 0) return true;
  return dx * dx + dy * dy <= r * r;
}

function mix(a, b, t) {
  const k = Math.max(0, Math.min(1, t));
  return [a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k];
}

// 预乘 alpha 合成：dst = src over dst
function over(dst, src) {
  const outA = src[3] + dst[3] * (1 - src[3]);
  if (outA <= 0) return [0, 0, 0, 0];
  const r = src[0] * src[3] + dst[0] * (1 - src[3]);
  const g = src[1] * src[3] + dst[1] * (1 - src[3]);
  const b = src[2] * src[3] + dst[2] * (1 - src[3]);
  return [r, g, b, outA];
}

const C_TOP = [0x4a, 0xa8, 0xff];
const C_MID = [0x12, 0x74, 0xff];
const C_BOTTOM = [0x5a, 0x4f, 0xf3];

function sampleColor(sx, sy) {
  // sx, sy ∈ [0, 256)
  let px = [0, 0, 0, 0];

  // 1) 背景圆角方块
  const bgR = 58;
  if (!inRoundedRect(sx, sy, 128, 128, 248, 248, bgR)) return px;
  const t = (sx * 0.35 + sy * 0.65) / SIZE;
  let bg = t < 0.5 ? mix(C_TOP, C_MID, t / 0.5) : mix(C_MID, C_BOTTOM, (t - 0.5) / 0.5);
  // 左上角柔和高光
  const hx = (sx - 74) / 130;
  const hy = (sy - 52) / 110;
  const glow = Math.exp(-(hx * hx + hy * hy) * 2.2) * 0.22;
  bg = mix(bg, [255, 255, 255], glow);
  // 底部轻微压暗，增加层次
  const shade = Math.max(0, (sy - 150) / 106) * 0.12;
  bg = mix(bg, [25, 20, 90], shade);
  px = over(px, [bg[0], bg[1], bg[2], 1]);

  // 2) 芯片引脚（三排，上下左右）
  const pinColor = [255, 255, 255, 0.94];
  for (const c of [98, 128, 158]) {
    if (inRoundedRect(sx, sy, c, 52, 13, 46, 6.5)) px = over(px, pinColor);
    if (inRoundedRect(sx, sy, c, 204, 13, 46, 6.5)) px = over(px, pinColor);
    if (inRoundedRect(sx, sy, 52, c, 46, 13, 6.5)) px = over(px, pinColor);
    if (inRoundedRect(sx, sy, 204, c, 46, 13, 6.5)) px = over(px, pinColor);
  }

  // 3) 芯片主体（白色圆角方块）
  if (inRoundedRect(sx, sy, 128, 128, 128, 128, 33)) {
    const bodyT = (sy - 70) / 116;
    const body = mix([255, 255, 255], [233, 239, 255], Math.max(0, Math.min(1, bodyT)));
    px = over(px, [body[0], body[1], body[2], 0.98]);
  }

  // 4) 芯片内核（蓝紫渐变小方块）
  if (inRoundedRect(sx, sy, 128, 128, 52, 52, 14)) {
    const coreT = (sx + sy - 128 * 2 + 52) / 104;
    const core = coreT < 0.5 ? mix([0x46, 0xa8, 0xff], [0x14, 0x76, 0xff], coreT / 0.5) : mix([0x14, 0x76, 0xff], [0x6a, 0x4f, 0xf6], (coreT - 0.5) / 0.5);
    px = over(px, [core[0], core[1], core[2], 1]);
  }
  // 5) 内核中心小亮点
  if (inRoundedRect(sx, sy, 128, 128, 14, 14, 7)) {
    px = over(px, [255, 255, 255, 0.92]);
  }

  return px;
}

function render() {
  const rgba = Buffer.alloc(SIZE * SIZE * 4);
  const inv = 1 / (SS * SS);
  for (let y = 0; y < SIZE; y += 1) {
    for (let x = 0; x < SIZE; x += 1) {
      // 预乘累加
      let r = 0;
      let g = 0;
      let b = 0;
      let a = 0;
      for (let sy = 0; sy < SS; sy += 1) {
        for (let sx = 0; sx < SS; sx += 1) {
          const c = sampleColor(x + (sx + 0.5) / SS, y + (sy + 0.5) / SS);
          r += c[0];
          g += c[1];
          b += c[2];
          a += c[3];
        }
      }
      r *= inv;
      g *= inv;
      b *= inv;
      a *= inv;
      const idx = (y * SIZE + x) * 4;
      if (a > 0.0001) {
        rgba[idx] = Math.max(0, Math.min(255, Math.round(r / a)));
        rgba[idx + 1] = Math.max(0, Math.min(255, Math.round(g / a)));
        rgba[idx + 2] = Math.max(0, Math.min(255, Math.round(b / a)));
        rgba[idx + 3] = Math.max(0, Math.min(255, Math.round(a * 255)));
      }
    }
  }
  return rgba;
}

const outDir = path.join(__dirname, '..', 'assets');
fs.mkdirSync(outDir, { recursive: true });
const outFile = path.join(outDir, 'icon.png');
fs.writeFileSync(outFile, encodePng(SIZE, SIZE, render()));
console.log(`icon written: ${outFile}`);
