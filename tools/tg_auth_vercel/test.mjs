// Vercel 适配单测：node --test test.mjs（Upstash/TG 全 mock）。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { makeBlobKv, makeRedisKv, redisConfig } from './lib/store.js';
import { handleRequest } from './lib/worker.js';

test('lib/worker.js 与 CF 版同源不漂移', () => {
  const a = readFileSync(new URL('./lib/worker.js', import.meta.url), 'utf8');
  const b = readFileSync(
    new URL('../tg_auth_worker/worker.js', import.meta.url), 'utf8');
  assert.equal(a, b, '先跑 scripts/sync_worker.sh 同步');
});

test('redisConfig 认 Upstash 与 Marketplace 两套变量名', () => {
  assert.deepEqual(
    redisConfig({ UPSTASH_REDIS_REST_URL: 'https://x/', UPSTASH_REDIS_REST_TOKEN: 't' }),
    { url: 'https://x', token: 't' });
  assert.deepEqual(
    redisConfig({ KV_REST_API_URL: 'https://y', KV_REST_API_TOKEN: 'u' }),
    { url: 'https://y', token: 'u' });
  assert.throws(() => redisConfig({}), /缺 Upstash/);
});

test('KV 接口映射 Redis 命令：GET/SET EX/DEL', async () => {
  const calls = [];
  const store = new Map();
  const fetchMock = async (url, init) => {
    const args = JSON.parse(init.body);
    calls.push({ url, auth: init.headers.authorization, args });
    let result = null;
    if (args[0] === 'GET') result = store.get(args[1]) ?? null;
    if (args[0] === 'SET') { store.set(args[1], args[2]); result = 'OK'; }
    if (args[0] === 'DEL') { store.delete(args[1]); result = 1; }
    return { ok: true, json: async () => ({ result }) };
  };
  const kv = makeRedisKv(
    { UPSTASH_REDIS_REST_URL: 'https://redis.example', UPSTASH_REDIS_REST_TOKEN: 'tok' },
    fetchMock);
  await kv.put('reg:ABC', '{"tg_id":1}', { expirationTtl: 4200 });
  assert.deepEqual(calls[0].args, ['SET', 'reg:ABC', '{"tg_id":1}', 'EX', '4200']);
  assert.equal(calls[0].auth, 'Bearer tok');
  assert.equal(await kv.get('reg:ABC'), '{"tg_id":1}');
  await kv.delete('reg:ABC');
  assert.equal(await kv.get('reg:ABC'), null);
});

test('Upstash 报错抛错（worker 降级口径接得住）', async () => {
  const kv = makeRedisKv(
    { UPSTASH_REDIS_REST_URL: 'https://redis.example', UPSTASH_REDIS_REST_TOKEN: 'tok' },
    async () => ({ ok: false, status: 429,
      json: async () => ({ error: 'ERR max requests limit exceeded' }) }));
  await assert.rejects(() => kv.put('k', 'v'), /max requests/);
});

test('Blob 兜底直读直写不 list（高级额度 2000/月烧不起）', async () => {
  const files = new Map();
  let listCalls = 0;
  const sdk = {
    async list() { listCalls++; return { blobs: [] }; },
    async put(pathname, body) { files.set(pathname, body); },
    async get(pathname) {
      if (!files.has(pathname)) return null;
      return { statusCode: 200, stream: new Response(files.get(pathname)).body };
    },
    async del(pathname) { files.delete(pathname); },
  };
  const kv = makeBlobKv({}, sdk);
  assert.equal(await kv.get('preset:pool'), null);
  await kv.put('preset:pool', '{"ids":{}}');
  assert.equal(await kv.get('preset:pool'), '{"ids":{}}');
  await kv.put('reg:ABC', 'v', { expirationTtl: -1 });
  assert.equal(await kv.get('reg:ABC'), null, 'TTL 到期自判');
  await kv.delete('preset:pool');
  assert.equal(await kv.get('preset:pool'), null);
  assert.equal(listCalls, 0, 'get/put/delete 全程零 list');
});

test('全链冒烟：/api/ping、/panel、未绑定 /check', async () => {
  const store = new Map([['config:chat_id', '-1003922090397']]);
  const kv = {
    async get(k) { return store.get(k) ?? null; },
    async put(k, v) { store.set(k, v); },
    async delete(k) { store.delete(k); },
  };
  const env = { TG_AUTH: kv, BOT_TOKEN: 'x', WEBHOOK_SECRET: 's' };
  const ping = await handleRequest(
    new Request('https://tgauth.example/api/ping'), env);
  assert.equal((await ping.json()).ok, true);
  const panel = await handleRequest(
    new Request('https://tgauth.example/panel'), env);
  assert.match(await panel.text(), /万源同观 · 鉴权助手/);
  const check = await handleRequest(new Request('https://tgauth.example/check', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ device_id: 'abcdefghijklmnop' }),
  }), env);
  assert.deepEqual(await check.json(), { in_group: false, reason: 'unbound' });
});
