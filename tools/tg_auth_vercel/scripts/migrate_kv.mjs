// CF KV -> Upstash 数据迁移：已绑定设备无感切换的前提。
// 迁 device:* / tg:* / config:chat_id（绑定与群号）；
// reg:* 一次性码、cache:release 缓存不迁（自然重建）。
//
// env（只临时用、不落盘）：
//   CF_TOKEN CF_ACCOUNT_ID CF_KV_NAMESPACE_ID
//   UPSTASH_REDIS_REST_URL UPSTASH_REDIS_REST_TOKEN（或 KV_REST_API_*）
// 用法：node scripts/migrate_kv.mjs [--dry-run]
import { makeRedisKv } from '../lib/store.js';

const dryRun = process.argv.includes('--dry-run');
const { CF_TOKEN, CF_ACCOUNT_ID, CF_KV_NAMESPACE_ID } = process.env;
if (!CF_TOKEN || !CF_ACCOUNT_ID || !CF_KV_NAMESPACE_ID) {
  console.error('缺 CF_TOKEN / CF_ACCOUNT_ID / CF_KV_NAMESPACE_ID');
  process.exit(1);
}
const kv = makeRedisKv();
const base = `https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT_ID}` +
  `/storage/kv/namespaces/${CF_KV_NAMESPACE_ID}`;
const headers = { authorization: `Bearer ${CF_TOKEN}` };

async function listKeys(prefix) {
  const keys = [];
  let cursor = '';
  for (;;) {
    const url = `${base}/keys?prefix=${encodeURIComponent(prefix)}&limit=1000` +
      (cursor ? `&cursor=${encodeURIComponent(cursor)}` : '');
    const res = await fetch(url, { headers });
    const data = await res.json();
    if (!data.success) throw new Error(`CF list ${prefix}: ${JSON.stringify(data.errors)}`);
    keys.push(...data.result.map((k) => k.name));
    cursor = data.result_info?.cursor ?? '';
    if (!cursor) return keys;
  }
}

let moved = 0;
for (const prefix of ['device:', 'tg:', 'config:']) {
  for (const key of await listKeys(prefix)) {
    const res = await fetch(`${base}/values/${encodeURIComponent(key)}`, { headers });
    if (!res.ok) { console.error(`读 ${key} 失败 ${res.status}，跳过`); continue; }
    const value = await res.text();
    if (dryRun) { console.log(`[dry-run] ${key} (${value.length}B)`); moved++; continue; }
    await kv.put(key, value);
    moved++;
  }
}
console.log(`${dryRun ? '[dry-run] 将迁' : '已迁'} ${moved} 条（device/tg/config）`);
