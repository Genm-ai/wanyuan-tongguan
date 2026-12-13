// 预设池扩容（2026-12-13 用户令：id 预设 300000 条）。
// 用法：node expand_preset_pool.mjs <现有preset_ids.txt> <目标总数> <输出目录> [有效天数]
// 保留现有 ID（已发放/已用状态由同步侧合并线上池），补生成到目标数。
// 产出（输出目录，勿进仓，ID 清单不公布）：
//   preset_ids.txt        全部 ID 一行一个
//   preset_pool.json      整池（本地备份/旧口径）
//   preset_shards.json    分片池 {meta, shards:[{ids,assigned}]}
//                         机器人同步写 preset:meta + preset:shard:<n>
//   auth_id_hashes.json   公开仓哈希全清单（兼容旧壳，约 20MB）
//   auth_hashes/<0-f>.json 哈希首字符 16 分片（新壳只拉一片节流）
// ID 格式与正常注册 ID 一致：10 位大写去易混字符。
import { writeFileSync, mkdirSync, readFileSync } from 'node:fs';
import { randomInt, createHash } from 'node:crypto';
import { presetShardOf } from './worker.js';

const [existingFile, targetArg, outDir, daysArg] = process.argv.slice(2);
const target = Number(targetArg || 300000);
const days = Number(daysArg || 90);
const SHARDS = 300;
const SALT = 'hongmeng-reg-id-v1:';
const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

const existing = readFileSync(existingFile, 'utf8')
  .split(/\r?\n/).map((s) => s.trim()).filter(Boolean);
const ids = new Set(existing);
if (ids.size !== existing.length) throw new Error('现有 ID 有重复');
while (ids.size < target) {
  let id = '';
  for (let i = 0; i < 10; i++) id += alphabet[randomInt(alphabet.length)];
  ids.add(id);
}
const list = [...ids].slice(0, target);
const now = Math.floor(Date.now() / 1000);
const exp = now + days * 86400;

mkdirSync(`${outDir}/auth_hashes`, { recursive: true });
writeFileSync(`${outDir}/preset_ids.txt`, list.join('\n') + '\n');
writeFileSync(`${outDir}/preset_pool.json`, JSON.stringify({
  v: 1, created: now, exp,
  ids: Object.fromEntries(list.map((id) => [id, 0])),
}));

const shards = Array.from({ length: SHARDS }, () => ({ ids: {}, assigned: {} }));
for (const id of list) shards[presetShardOf(id, SHARDS)].ids[id] = 0;
writeFileSync(`${outDir}/preset_shards.json`, JSON.stringify({
  meta: { v: 2, total: list.length, shards: SHARDS, exp },
  shards,
}));

const hashes = list
  .map((id) => createHash('sha256').update(SALT + id).digest('hex'))
  .sort();
writeFileSync(`${outDir}/auth_id_hashes.json`, JSON.stringify({
  v: 2, algo: 'sha256', salt: SALT, count: hashes.length, exp, hashes,
}));
for (const c of '0123456789abcdef') {
  const part = hashes.filter((h) => h[0] === c);
  writeFileSync(`${outDir}/auth_hashes/${c}.json`, JSON.stringify({
    v: 2, algo: 'sha256', salt: SALT, count: part.length, exp,
    hashes: part,
  }));
}
console.log(`预设 ${existing.length} -> ${list.length}，分片 ${SHARDS}，有效 ${days} 天 -> ${outDir}`);
