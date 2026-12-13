// 预设 ID 池单测：node --test preset.test.mjs
// 口径：注册随机抽一个私发本人、用过作废不重复、未发放不可抢填、
// claim 绑真实 tg（退群失效同正常路）。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { handleRequest, drawPresetId } from './worker.js';

async function makeEnv() {
  const pair = await crypto.subtle.generateKey(
    { name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const jwk = await crypto.subtle.exportKey('jwk', pair.privateKey);
  const map = new Map();
  const kv = {
    map,
    async get(k) { return map.get(k) ?? null; },
    async put(k, v) { map.set(k, v); },
    async delete(k) { map.delete(k); },
  };
  map.set('config:chat_id', '-1003922090397');
  map.set('preset:pool', JSON.stringify({
    v: 1, exp: Math.floor(Date.now() / 1000) + 86400,
    ids: { PRESETAAA2: 0, PRESETBBB3: 0, PRESETCCC4: -1 },
  }));
  return {
    TG_AUTH: kv,
    BOT_TOKEN: 'test-bot-token',
    SOURCE_KEY: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
    SIGNING_KEY_JWK: JSON.stringify(jwk),
    WEBHOOK_SECRET: 'hook-secret',
    CHAT_ID: '-1004456248152',
  };
}
const req = (path, body) => new Request(`https://x${path}`, {
  method: 'POST', headers: { 'content-type': 'application/json' },
  body: JSON.stringify(body),
});
const memberFetch = async () => ({
  ok: true, status: 200,
  json: async () => ({ ok: true, result: { status: 'member' } }),
});
const DEV1 = 'device-000000000001';
const DEV2 = 'device-000000000002';
const now = () => Math.floor(Date.now() / 1000);

test('随机抽发绑本人+claim 一次性+未发放不可抢+已用作废', async () => {
  const env = await makeEnv();
  // 未发放的预设 ID 直接填不认（防抢）
  let r = await (await handleRequest(
    req('/bind/claim', { device_id: DEV1, reg_id: 'PRESETAAA2' }),
    env, { fetch: memberFetch })).json();
  assert.equal(r.reason, 'invalid_reg');
  // 已作废的拒
  r = await (await handleRequest(
    req('/bind/claim', { device_id: DEV1, reg_id: 'PRESETCCC4' }),
    env, { fetch: memberFetch })).json();
  assert.equal(r.reason, 'used_reg');
  // 随机抽发给 111，池里标本人
  const drawn = await drawPresetId(env, 111, null, now);
  assert.ok(['PRESETAAA2', 'PRESETBBB3'].includes(drawn));
  let pool = JSON.parse(env.TG_AUTH.map.get('preset:pool'));
  assert.equal(pool.ids[drawn], 111);
  // claim 绑真实 tg 发凭证
  r = await (await handleRequest(
    req('/bind/claim', { device_id: DEV1, reg_id: drawn }),
    env, { fetch: memberFetch })).json();
  assert.equal(r.in_group, true);
  assert.equal(r.tg_id, 111);
  assert.ok(r.credential);
  pool = JSON.parse(env.TG_AUTH.map.get('preset:pool'));
  assert.equal(pool.ids[drawn], -1);
  // 同设备幂等补发、异设备已用
  r = await (await handleRequest(
    req('/bind/claim', { device_id: DEV1, reg_id: drawn }),
    env, { fetch: memberFetch })).json();
  assert.equal(r.in_group, true);
  r = await (await handleRequest(
    req('/bind/claim', { device_id: DEV2, reg_id: drawn }),
    env, { fetch: memberFetch })).json();
  assert.equal(r.reason, 'used_reg');
  // check 走原查群路续期
  r = await (await handleRequest(
    req('/check', { device_id: DEV1 }), env, { fetch: memberFetch })).json();
  assert.equal(r.in_group, true);
  // 池抽空回 null（回落原随机生成）
  await drawPresetId(env, 222, null, now);
  assert.equal(await drawPresetId(env, 333, null, now), null);
});

test('池存储读抛错不放大成 quota：假码 invalid_reg、抽发回落', async () => {
  // 2026-12-13 线上定根：Blob 高级额度烧完后 preset:pool 内容
  // 读抛错，假码 claim 回 quota_exceeded、真 ID 全连不上。
  const env = await makeEnv();
  const origGet = env.TG_AUTH.get.bind(env.TG_AUTH);
  env.TG_AUTH.get = async (k) => {
    if (k === 'preset:pool') throw new Error('blob access denied');
    return origGet(k);
  };
  const r = await (await handleRequest(
    req('/bind/claim', { device_id: DEV1, reg_id: 'ZZZZZZZZZZ' }),
    env, { fetch: memberFetch })).json();
  assert.equal(r.reason, 'invalid_reg');
  assert.equal(await drawPresetId(env, 111, null, now), null);
});

test('分片池30万口径：抽发/claim只读写中片+未发放不可抢', async () => {
  const { presetShardOf } = await import('./worker.js');
  const env = await makeEnv();
  const shards = 300;
  const ids = ['SHARDAAA22'];
  // 每片填一个未用 ID（生产 30 万/300 片每片约 1000 条）
  for (let i = 0; ids.length < 3000; i++) {
    let n=i,sfx='';const AB='ABCDEFGHJKMNPQRSTUVWXYZ23456789';for(let k=0;k<5;k++){sfx=AB[n%AB.length]+sfx;n=Math.floor(n/AB.length);}ids.push(`SHARD${sfx}`);
  }
  const byShard = new Map();
  for (const id of ids) {
    const idx = presetShardOf(id, shards);
    if (!byShard.has(idx)) byShard.set(idx, { ids: {} });
    byShard.get(idx).ids[id] = 0;
  }
  env.TG_AUTH.map.delete('preset:pool');
  env.TG_AUTH.map.set('preset:meta', JSON.stringify({
    v: 2, total: 300000, shards, exp: now() + 86400,
  }));
  for (const [idx, shard] of byShard) {
    env.TG_AUTH.map.set(`preset:shard:${idx}`, JSON.stringify(shard));
  }
  // 未发放不可抢
  let r = await (await handleRequest(
    req('/bind/claim', { device_id: DEV1, reg_id: ids[0] }),
    env, { fetch: memberFetch })).json();
  assert.equal(r.reason, 'invalid_reg');
  const drawn = await drawPresetId(env, 111, null, now);
  assert.ok(ids.includes(drawn));
  const idx = presetShardOf(drawn, shards);
  let shard = JSON.parse(env.TG_AUTH.map.get(`preset:shard:${idx}`));
  assert.equal(shard.ids[drawn], 111);
  r = await (await handleRequest(
    req('/bind/claim', { device_id: DEV1, reg_id: drawn }),
    env, { fetch: memberFetch })).json();
  assert.equal(r.in_group, true);
  shard = JSON.parse(env.TG_AUTH.map.get(`preset:shard:${idx}`));
  assert.equal(shard.ids[drawn], -1);
});
