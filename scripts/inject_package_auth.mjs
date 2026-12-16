// 云构建最后一步注入（personal-package.yml）：把机器人绑定的
// 鉴权 payload 注入预构建基础包 Signing Block，生成个人安装包，
// 回读断言标识一致。用法：
// node scripts/inject_package_auth.mjs <base.apk> <out.apk> <payload文件>
import fs from 'node:fs';
import {
  injectPackageAuth,
  parseApkSigningBlock,
} from '../tools/tg_auth_worker/worker.js';

const [basePath, outPath, payloadPath] = process.argv.slice(2);
if (!basePath || !outPath || !payloadPath) {
  console.error('usage: inject_package_auth.mjs <base.apk> <out.apk> <payload文件>');
  process.exit(2);
}
const payloadText = fs.readFileSync(payloadPath, 'utf8').trim();
const ident = JSON.parse(payloadText);
if (!ident.token || !ident.tg) {
  console.error('payload 缺 token/tg，拒绝生成无鉴权包');
  process.exit(1);
}
const base = new Uint8Array(fs.readFileSync(basePath));
const injected = injectPackageAuth(base, payloadText);
const plan = parseApkSigningBlock(injected, injected.length);
if (!plan?.existing) {
  console.error('注入后解析不到个人标识');
  process.exit(1);
}
const readBack = new TextDecoder().decode(injected.subarray(
  plan.existing.start + 12, plan.existing.start + plan.existing.len));
if (readBack !== payloadText) {
  console.error('注入标识回读不一致');
  process.exit(1);
}
fs.writeFileSync(outPath, injected);
console.log(`个人包注入完成：${outPath} ${injected.length} B，标识回读一致`);
