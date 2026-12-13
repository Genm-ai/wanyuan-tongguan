// Upstash Redis REST 存储适配：实现 Worker 代码用的 KV 接口
// get(key) / put(key, value, {expirationTtl}) / delete(key)，
// worker.js 零改动。Vercel KV 已于 2024-12 并入 Upstash，
// 新项目从 Vercel Marketplace 装 Upstash Redis 集成，自动注入
// KV_REST_API_URL / KV_REST_API_TOKEN（或 UPSTASH_REDIS_REST_*）。
//
// 免费档（2026-12 查）：50 万命令/月、250MB、10GB 流量。
// 对比 CF KV 免费写 1000/日：注册/check 写不再是瓶颈。
// 文件式存储不适用：Vercel 函数文件系统只读且实例不共享，
// 绑定数据必须放外部 KV，这就是 Upstash 的位置。

export function redisConfig(env = process.env) {
  const url = env.UPSTASH_REDIS_REST_URL || env.KV_REST_API_URL;
  const token = env.UPSTASH_REDIS_REST_TOKEN || env.KV_REST_API_TOKEN;
  if (!url || !token) {
    throw new Error(
      '缺 Upstash 环境变量：UPSTASH_REDIS_REST_URL/TOKEN' +
      '（或 Marketplace 注入的 KV_REST_API_URL/TOKEN）');
  }
  return { url: url.replace(/\/$/, ''), token };
}

export function makeRedisKv(env = process.env, fetchImpl = fetch) {
  const { url, token } = redisConfig(env);
  async function cmd(args) {
    const res = await fetchImpl(url, {
      method: 'POST',
      headers: {
        authorization: `Bearer ${token}`,
        'content-type': 'application/json',
      },
      body: JSON.stringify(args),
    });
    const data = await res.json().catch(() => null);
    if (!res.ok || !data || data.error) {
      // 抛错口径与 CF KV 额度满一致：worker.js 的 safePut/handleRequest
      // 已有降级（回 quota_exceeded 明示、不 500 风暴）。
      throw new Error(`upstash ${args[0]} failed: ${data?.error ?? res.status}`);
    }
    return data.result;
  }
  return {
    async get(key) {
      const v = await cmd(['GET', key]);
      return v ?? null;
    },
    async put(key, value, opts = {}) {
      const args = ['SET', key, value];
      if (opts.expirationTtl) args.push('EX', String(opts.expirationTtl));
      await cmd(args);
    },
    async delete(key) {
      await cmd(['DEL', key]);
    },
    // 数据迁移脚本用：SCAN 分页列 key（业务代码不用）。
    async scan(cursor, match) {
      const [next, keys] = await cmd(
        ['SCAN', String(cursor), 'MATCH', match, 'COUNT', '200']);
      return { cursor: Number(next), keys };
    },
  };
}

// 2026-12-13 实际部署口径：Upstash 集成要用户在 Marketplace 手装，
// 改用 Vercel Blob private store（API 可建、连项目自动注入
// BLOB_READ_WRITE_TOKEN），经官方 @vercel/blob SDK 读写（裸 REST
// 私有访问头口径不稳）。Blob 当 KV：每 key 一目录、每次写新版本
// pathname（唯一 URL 不吃 CDN 陈旧），get 走 list 取最新版本再
// SDK get；TTL 包装在内容里到期自判。节流口径不变（业务层写
// 节流全保留），Blob 操作额度远高于 CF KV 写 1000/日。
export function makeBlobKv(env = process.env, sdk = null) {
  const prefixOf = (key) =>
    `kv/${Buffer.from(key).toString('base64url')}/`;
  async function loadSdk() {
    if (sdk) return sdk;
    return import('@vercel/blob');
  }
  async function listVersions(key) {
    const { list } = await loadSdk();
    const { blobs } = await list({ prefix: prefixOf(key), limit: 100 });
    return blobs.sort((a, b) =>
      String(b.pathname).localeCompare(String(a.pathname)));
  }
  return {
    async get(key) {
      const versions = await listVersions(key);
      if (!versions.length) return null;
      const { get } = await loadSdk();
      const result = await get(versions[0].pathname, {
        access: 'private', useCache: false,
      });
      if (!result || result.statusCode !== 200) return null;
      const text = await new Response(result.stream).text();
      const wrapped = JSON.parse(text);
      if (wrapped.exp && wrapped.exp * 1000 < Date.now()) return null;
      return wrapped.v ?? null;
    },
    async put(key, value, opts = {}) {
      const { put, del } = await loadSdk();
      const stamp = `${Date.now().toString(36).padStart(9, '0')}-` +
        Math.random().toString(36).slice(2, 8);
      const wrapped = JSON.stringify({
        v: value,
        exp: opts.expirationTtl
          ? Math.floor(Date.now() / 1000) + opts.expirationTtl
          : null,
      });
      await put(`${prefixOf(key)}${stamp}.json`, wrapped, {
        access: 'private',
        addRandomSuffix: false,
        allowOverwrite: true,
        contentType: 'application/json',
        cacheControlMaxAge: 60,
      });
      const versions = await listVersions(key).catch(() => []);
      const old = versions.slice(1).map((b) => b.url);
      if (old.length) await del(old).catch(() => null);
    },
    async delete(key) {
      const { del } = await loadSdk();
      const versions = await listVersions(key);
      if (versions.length) await del(versions.map((b) => b.url));
    },
  };
}

export function makeKv(env = process.env, fetchImpl = fetch) {
  if (env.UPSTASH_REDIS_REST_URL || env.KV_REST_API_URL) {
    return makeRedisKv(env, fetchImpl);
  }
  return makeBlobKv(env);
}
