// 个人包注入自检（CI）：对刚构建的正式签名 APK 注入一条测试
// 个人标识，再 apksigner verify，证明 v1/v2/v3 双签包注入后
// 签名不失效（机器人个人版分发地基）。用法：
// node scripts/check_package_inject.mjs <apk> <apksigner路径>
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import {
  injectPackageAuth,
  parseApkSigningBlock,
} from '../tools/tg_auth_worker/worker.js';

const [apkPath, apksigner] = process.argv.slice(2);
if (!apkPath || !apksigner) {
  console.error('usage: check_package_inject.mjs <apk> <apksigner>');
  process.exit(2);
}
const apk = new Uint8Array(fs.readFileSync(apkPath));
const injected = injectPackageAuth(apk, JSON.stringify({
  v: 1, token: 'ci.selfcheck', tg: 0, ver: 'ci', exp: 1799999999,
}));
const plan = parseApkSigningBlock(injected, injected.length);
if (!plan?.existing) {
  console.error('注入后解析不到个人标识');
  process.exit(1);
}
const tmp = path.join(os.tmpdir(), `personal-selfcheck-${process.pid}.apk`);
fs.writeFileSync(tmp, injected);
try {
  const out = execFileSync(apksigner, ['verify', '--verbose', tmp],
    { encoding: 'utf8' });
  console.log(out.split('\n').slice(0, 8).join('\n'));
  if (!out.includes('Verifies')) process.exit(1);
  console.log('个人包注入自检通过：注入后签名仍有效');
} finally {
  fs.rmSync(tmp, { force: true });
}
