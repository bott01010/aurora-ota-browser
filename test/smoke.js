'use strict';

// 冒烟测试入口：以 Electron 主进程方式运行真正的应用，再由 smoke-runner 驱动验证
process.env.AURORA_SMOKE = '1';
require('../src/main/main.js');
