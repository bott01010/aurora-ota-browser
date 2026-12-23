#!/usr/bin/env node
'use strict';

/**
 * 把 ios-xtool/webbluetooth-shim.js 内嵌成 Swift 源码（WebBluetoothShim.swift）。
 * WKWebView 注入脚本需要字符串常量；为避免工程打包资源路径差异，直接生成 Swift 原始字符串。
 *
 * 用法：node scripts/embed-ios-shim.js
 */
const fs = require('fs');
const path = require('path');

const root = path.resolve(__dirname, '..');
const jsPath = path.join(root, 'ios-xtool', 'webbluetooth-shim.js');
const js = fs.readFileSync(jsPath, 'utf8').replace(/\r\n/g, '\n');

if (js.includes('"""')) {
  throw new Error('webbluetooth-shim.js 不能包含三个连续双引号（会破坏 Swift 原始字符串）');
}
if (js.includes('\\#(')) {
  throw new Error('webbluetooth-shim.js 不能包含 Swift 原始字符串插值序列 \\#(');
}
if (!js.endsWith('\n')) {
  throw new Error('webbluetooth-shim.js 应以换行结尾');
}

const banner = [
  '// 本文件由 scripts/embed-ios-shim.js 从 ios-xtool/webbluetooth-shim.js 自动生成，请勿手改。',
  '// 修改 JS 后运行：node scripts/embed-ios-shim.js',
  '',
  'enum WebBluetoothShim {',
  '    static let source: String = #"""',
].join('\n');

const swift = banner + '\n' + js + '"""#\n}\n';

const targets = [
  path.join(root, 'ios-xtool', 'Sources', 'AuroraOTA', 'WebBluetoothShim.swift'),
  path.join(root, 'ios', 'AuroraOTA', 'WebBluetoothShim.swift'),
];

for (const target of targets) {
  fs.writeFileSync(target, swift, 'utf8');
  console.log('wrote', path.relative(root, target), Buffer.byteLength(swift, 'utf8'), 'bytes');
}
console.log('shim js:', Buffer.byteLength(js, 'utf8'), 'bytes,', js.split('\n').length - 1, 'lines');
