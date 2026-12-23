'use strict';

/**
 * 生成 iOS AppIcon（1024x1024，RGB 无透明通道，满幅背景由系统自动裁圆角）
 * 用法：node scripts/make-ios-icon.js
 * 输出：ios/AuroraOTA/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png
 */

const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');

const SIZE = 1024;
const BASE = 256; // sampleColor 内部使用 256 坐标系
const SS = 2;

const CRC_TABLE = (() => {
  const table = new Int32Array(256);
  for (let n = 0; n < 256; n += 1) {
    let c = n;
    for (let k = 0; k < 8; k += 1) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    table[n] = c >>> 0;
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

function encodePngRGB(width, height, rgb) {
  const sig = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 2; // RGB
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const stride = width * 3;
  const raw = Buffer.alloc((stride + 1) * height);
  for (let y = 0; y < height; y += 1) {
    raw[y * (stride + 1)] = 0;
    rgb.copy(raw, y * (stride + 1) + 1, y * stride, (y + 1) * stride);
  }
  const idat = zlib.deflateSync(raw, { level: 9 });
  return Buffer.concat([sig, pngChunk('IHDR', ihdr), pngChunk('IDAT', idat), pngChunk('IEND', Buffer.alloc(0))]);
}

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

const C_TOP = [0x4a, 0xa8, 0xff];
const C_MID = [0x12, 0x74, 0xff];
const C_BOTTOM = [0x5a, 0x4f, 0xf3];

// 输入 256 坐标系下的采样点，返回 [r,g,b]
function sample(sx, sy) {
  // 1) 满幅渐变背景
  const t = (sx * 0.35 + sy * 0.65) / BASE;
  let bg = t < 0.5 ? mix(C_TOP, C_MID, t / 0.5) : mix(C_MID, C_BOTTOM, (t - 0.5) / 0.5);
  const hx = (sx - 74) / 130;
  const hy = (sy - 52) / 110;
  const glow = Math.exp(-(hx * hx + hy * hy) * 2.2) * 0.24;
  bg = mix(bg, [255, 255, 255], glow);
  const shade = Math.max(0, (sy - 150) / 106) * 0.12;
  bg = mix(bg, [25, 20, 90], shade);

  // 2) 白色芯片主体、引脚、内核（按预乘方式叠加）
  const paint = (base, cx, cy, w, h, rad, col, alpha) => {
    if (!inRoundedRect(sx, sy, cx, cy, w, h, rad)) return base;
    return [
      base[0] + (col[0] - base[0]) * alpha,
      base[1] + (col[1] - base[1]) * alpha,
      base[2] + (col[2] - base[2]) * alpha,
    ];
  };

  let px = bg;
  const pinColor = [255, 255, 255];
  for (const c of [98, 128, 158]) {
    px = paint(px, c, 52, 14, 48, 7, pinColor, 0.95);
    px = paint(px, c, 204, 14, 48, 7, pinColor, 0.95);
    px = paint(px, 52, c, 48, 14, 7, pinColor, 0.95);
    px = paint(px, 204, c, 48, 14, 7, pinColor, 0.95);
  }
  // 主体
  if (inRoundedRect(sx, sy, 128, 128, 130, 130, 34)) {
    const bodyT = Math.max(0, Math.min(1, (sy - 70) / 116));
    const body = mix([255, 255, 255], [233, 239, 255], bodyT);
    px = paint(px, 128, 128, 130, 130, 34, body, 1);
  }
  // 内核
  if (inRoundedRect(sx, sy, 128, 128, 54, 54, 15)) {
    const coreT = (sx + sy - 128 * 2 + 54) / 108;
    const core = coreT < 0.5
      ? mix([0x46, 0xa8, 0xff], [0x14, 0x76, 0xff], coreT / 0.5)
      : mix([0x14, 0x76, 0xff], [0x6a, 0x4f, 0xf6], (coreT - 0.5) / 0.5);
    px = paint(px, 128, 128, 54, 54, 15, core, 1);
  }
  // 中心亮点
  px = paint(px, 128, 128, 15, 15, 7.5, [255, 255, 255], 0.94);
  return px;
}

function render() {
  const rgb = Buffer.alloc(SIZE * SIZE * 3);
  const inv = 1 / (SS * SS);
  const k = BASE / SIZE;
  for (let y = 0; y < SIZE; y += 1) {
    for (let x = 0; x < SIZE; x += 1) {
      let r = 0;
      let g = 0;
      let b = 0;
      for (let sy = 0; sy < SS; sy += 1) {
        for (let sx = 0; sx < SS; sx += 1) {
          const c = sample((x + (sx + 0.5) / SS) * k, (y + (sy + 0.5) / SS) * k);
          r += c[0];
          g += c[1];
          b += c[2];
        }
      }
      const idx = (y * SIZE + x) * 3;
      rgb[idx] = Math.max(0, Math.min(255, Math.round(r * inv)));
      rgb[idx + 1] = Math.max(0, Math.min(255, Math.round(g * inv)));
      rgb[idx + 2] = Math.max(0, Math.min(255, Math.round(b * inv)));
    }
  }
  return rgb;
}

const outDir = path.join(__dirname, '..', 'ios', 'AuroraOTA', 'Assets.xcassets', 'AppIcon.appiconset');
fs.mkdirSync(outDir, { recursive: true });
const outFile = path.join(outDir, 'AppIcon-1024.png');
fs.writeFileSync(outFile, encodePngRGB(SIZE, SIZE, render()));
console.log(`ios icon written: ${outFile} (${fs.statSync(outFile).size} bytes)`);
