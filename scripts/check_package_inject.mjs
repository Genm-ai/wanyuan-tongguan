// 个人包注入自检（CI）：对刚构建的正式签名 APK 注入一条测试
// 个人标识，再 apksigner verify，证明 v1/v2/v3 双签包注入后
// 签名不失效（机器人个人版分发地基）。用法：
// node scripts/check_package_inject.mjs <apk> <apksigner路径>
//
// 个人包落盘回读断言（personal-package.yml 注入后硬闸，不过
// 不吐包）：读已注入的个人包文件，断言签名块个人标识与 payload
// 逐字一致且带 token/tg，再 apksigner verify 本体。用法：
// node scripts/check_package_inject.mjs --readback <个人包> <payload文件> <apksigner路径>
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import {
  injectPackageAuth,
  parseApkSigningBlock,
} from '../tools/tg_auth_worker/worker.js';

function verifyWithApksigner(apksigner, apkPath) {
  const out = execFileSync(apksigner, ['verify', '--verbose', apkPath],
    { encoding: 'utf8' });
  console.log(out.split('\n').slice(0, 8).join('\n'));
  if (!/^Verifies/m.test(out)) {
    console.error('apksigner verify 未回 Verifies');
    process.exit(1);
  }
}

const args = process.argv.slice(2);
if (args[0] === '--readback') {
  const [, apkPath, payloadPath, apksigner] = args;
  if (!apkPath || !payloadPath || !apksigner) {
    console.error(
      'usage: check_package_inject.mjs --readback <apk> <payload文件> <apksigner>');
    process.exit(2);
  }
  const payloadText = fs.readFileSync(payloadPath, 'utf8').trim();
  const ident = JSON.parse(payloadText);
  if (!ident.token || !ident.tg) {
    console.error('payload 缺 token/tg，拒绝吐包');
    process.exit(1);
  }
  const apk = new Uint8Array(fs.readFileSync(apkPath));
  const plan = parseApkSigningBlock(apk, apk.length);
  if (!plan?.existing) {
    console.error('个人包解析不到个人标识，拒绝吐包');
    process.exit(1);
  }
  const readBack = new TextDecoder().decode(apk.subarray(
    plan.existing.start + 12, plan.existing.start + plan.existing.len));
  if (readBack !== payloadText) {
    console.error('个人包标识落盘回读不一致，拒绝吐包');
    process.exit(1);
  }
  verifyWithApksigner(apksigner, apkPath);
  console.log('个人包回读断言通过：标识一致、签名有效');
  process.exit(0);
}

const [apkPath, apksigner] = args;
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
  verifyWithApksigner(apksigner, tmp);
  console.log('个人包注入自检通过：注入后签名仍有效');
} finally {
  fs.rmSync(tmp, { force: true });
}
