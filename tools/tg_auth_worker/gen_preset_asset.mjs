// 预置 30 万鉴权 ID 加密池资产生成（2026-12-16 用户令）。
// 用法: node gen_preset_asset.mjs <auth_id_hashes.json> <输出.bin>
// 只加密 ID 哈希排序二进制，明文 ID 不进包；壳 lib/auth/preset_pool.dart 同口径。
import { readFileSync, writeFileSync } from 'node:fs';
import { createHash, createCipheriv, randomBytes } from 'node:crypto';

const [input, output] = process.argv.slice(2);
if (!input || !output) {
  console.error('用法: node gen_preset_asset.mjs <auth_id_hashes.json> <输出.bin>');
  process.exit(1);
}
const data = JSON.parse(readFileSync(input, 'utf8'));
const hashes = [...data.hashes].sort();
if (hashes.length !== data.count) throw new Error('count mismatch');
const plain = Buffer.concat(hashes.map((h) => Buffer.from(h, 'hex')));
const key = createHash('sha256').update('hongmeng-preset-pool-v1').digest();
const nonce = randomBytes(12);
const cipher = createCipheriv('aes-256-gcm', key, nonce);
const ct = Buffer.concat([cipher.update(plain), cipher.final()]);
const header = Buffer.alloc(16);
header.write('HSP1', 0, 'ascii');
header.writeUInt32LE(hashes.length, 4);
header.writeBigUInt64LE(BigInt(data.exp), 8);
writeFileSync(output, Buffer.concat([header, nonce, ct, cipher.getAuthTag()]));
console.log(`preset pool ${hashes.length} exp=${data.exp} -> ${output}`);
