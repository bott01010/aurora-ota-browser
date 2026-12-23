'use strict';

/**
 * 启动器：用系统 Node 启动真正的 Electron 可执行文件。
 * 作用：
 *  1) 兼容设置了 ELECTRON_RUN_AS_NODE 的终端环境（否则 Electron 会退化成普通 Node）；
 *  2) 跨平台（Windows / macOS / Linux）都能通过 npm start 启动。
 * 用法：node scripts/start.js [入口文件，默认 .]
 */

const { spawn } = require('node:child_process');
const path = require('node:path');

const electronPath = require('electron');

const args = process.argv.slice(2);
if (args.length === 0) args.push('.');

const env = { ...process.env };
delete env.ELECTRON_RUN_AS_NODE;

const child = spawn(electronPath, args, {
  stdio: 'inherit',
  env,
  cwd: path.join(__dirname, '..'),
});

child.on('error', (err) => {
  console.error('启动 Electron 失败：', err.message);
  process.exit(1);
});

child.on('exit', (code, signal) => {
  if (signal) {
    process.exit(0);
    return;
  }
  process.exit(code == null ? 0 : code);
});
