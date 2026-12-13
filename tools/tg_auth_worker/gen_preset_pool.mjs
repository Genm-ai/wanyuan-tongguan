// 生成预设注册 ID 池（2026-12-13 用户令：频道预设 2000 个先让他们用）。
// 用法：node gen_preset_pool.mjs [数量] [有效天数] [输出目录]
// 产出（输出目录，勿进仓）：
//   preset_pool.json  整池单 key 的值，写 KV/Upstash 的 preset:pool（只写 1 次）
//   preset_ids.txt    2000 个 ID 一行一个，频道公布清单
// ID 格式与正常注册 ID 一致：10 位大写去易混字符，软件填法不变。
import { writeFileSync, mkdirSync } from 'node:fs';
import { randomInt } from 'node:crypto';

const count = Number(process.argv[2] || 2000);
const days = Number(process.argv[3] || 90);
const outDir = process.argv[4] || '.';
const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const ids = new Set();
while (ids.size < count) {
  let id = '';
  for (let i = 0; i < 10; i++) id += alphabet[randomInt(alphabet.length)];
  ids.add(id);
}
const list = [...ids];
const pool = {
  v: 1,
  created: Math.floor(Date.now() / 1000),
  exp: Math.floor(Date.now() / 1000) + days * 86400,
  ids: Object.fromEntries(list.map((id) => [id, 0])),
};
mkdirSync(outDir, { recursive: true });
writeFileSync(`${outDir}/preset_pool.json`, JSON.stringify(pool));
writeFileSync(`${outDir}/preset_ids.txt`, list.join('\n') + '\n');
console.log(`生成 ${list.length} 个预设 ID，有效 ${days} 天 -> ${outDir}`);
