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

// 2026-12-13 实际部署曾改用 Vercel Blob private store 当 KV，
// 当天即爆：Blob Hobby 高级操作（put/list/copy）月额度只有
// 2000、简单操作（内容读/head）10000，旧实现每 KV get 先
// list 一次、每 put 再 list+del 清旧版本，鉴权流量（约 1 万
// 请求/日）半天烧完高级额度，Blob 内容读被封 30 天（list 仍
// 回空/旧、get 抛错），claim 假码也回 quota_exceeded、真 ID
// 全连不上。定版：生产存储走 Upstash Redis（makeKv 优先认
// KV_REST_API_*/UPSTASH_*，免费 50 万命令/月）；Blob 只作
// 无 Redis 时的降级兜底，且改确定 pathname 直读直写——get
// 不再 list（零高级操作）、put 同名覆盖（1 高级操作），把
// 兜底路的额度消耗压到最低。旧版本化 pathname 的存量数据
// 默认不读（被封 store 内容也读不出来，绑定从 CF KV 迁
// Redis、预设池重生成，见 REPORT_CLAIM_QUOTA.md）；确需读
// 旧版式时设 BLOB_LEGACY_READ=1（每次 miss 多一次 list）。
export function makeBlobKv(env = process.env, sdk = null) {
  const pathOf = (key) =>
    `kv/${Buffer.from(key).toString('base64url')}.json`;
  const prefixOf = (key) =>
    `kv/${Buffer.from(key).toString('base64url')}/`;
  async function loadSdk() {
    if (sdk) return sdk;
    return import('@vercel/blob');
  }
  async function readPath(pathname) {
    const { get } = await loadSdk();
    const result = await get(pathname, {
      access: 'private', useCache: false,
    });
    if (!result || result.statusCode !== 200) return null;
    const text = await new Response(result.stream).text();
    const wrapped = JSON.parse(text);
    if (wrapped.exp && wrapped.exp * 1000 < Date.now()) return null;
    return wrapped.v ?? null;
  }
  return {
    async get(key) {
      const direct = await readPath(pathOf(key));
      if (direct != null || env.BLOB_LEGACY_READ !== '1') return direct;
      const { list } = await loadSdk();
      const { blobs } = await list({ prefix: prefixOf(key), limit: 100 });
      if (!blobs.length) return null;
      blobs.sort((a, b) =>
        String(b.pathname).localeCompare(String(a.pathname)));
      return readPath(blobs[0].pathname);
    },
    async put(key, value, opts = {}) {
      const { put } = await loadSdk();
      const wrapped = JSON.stringify({
        v: value,
        exp: opts.expirationTtl
          ? Math.floor(Date.now() / 1000) + opts.expirationTtl
          : null,
      });
      await put(pathOf(key), wrapped, {
        access: 'private',
        addRandomSuffix: false,
        allowOverwrite: true,
        contentType: 'application/json',
        cacheControlMaxAge: 60,
      });
    },
    async delete(key) {
      const { del } = await loadSdk();
      await del(pathOf(key));
    },
  };
}


// GitHub 私有仓 KV 兜底（2026-12-13：Blob 额度封、Upstash 待用户
// 接受条款时启用；令牌只存 Vercel env，壳不带令牌）。每 key 一文件，
// 内存缓存 60 秒节流防刷 API 额度；写带 sha 乐观锁，冲突重试一次。
export function makeGithubKv(env = process.env, fetchImpl = fetch) {
  const repo = env.GH_KV_REPO, token = env.GH_KV_TOKEN;
  const cache = new Map();
  const pathOf = (key) => `kv/${Buffer.from(key).toString('base64url')}.json`;
  async function api(method, path, body) {
    const res = await fetchImpl(`https://api.github.com/repos/${repo}/contents/${path}`, {
      method, headers: { authorization: `Bearer ${token}`, accept: 'application/vnd.github+json', 'content-type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (res.status === 404) return null;
    const data = await res.json().catch(() => null);
    if (!res.ok) throw new Error(`github kv ${method} ${res.status}`);
    return data;
  }
  async function readRaw(key) {
    const data = await api('GET', pathOf(key));
    if (!data) return null;
    const wrapped = JSON.parse(Buffer.from(data.content, 'base64').toString());
    return { sha: data.sha, wrapped };
  }
  return {
    async get(key) {
      const hit = cache.get(key);
      // 负缓存只留 5 秒（12.118）：绑定在别的实例刚写好，本实例
      // 60 秒负缓存会让壳 /check 一直 unbound、面板显已绑定壳
      // 却弹窗。正缓存 60 秒节流不变。
      const ttl = hit?.v == null ? 5000 : 60000;
      if (hit && Date.now() - hit.at < ttl) return hit.v;
      const raw = await readRaw(key);
      let v = null;
      if (raw && !(raw.wrapped.exp && raw.wrapped.exp * 1000 < Date.now())) v = raw.wrapped.v ?? null;
      cache.set(key, { v, at: Date.now(), sha: raw?.sha });
      return v;
    },
    async put(key, value, opts = {}) {
      const wrapped = JSON.stringify({ v: value, exp: opts.expirationTtl ? Math.floor(Date.now()/1000)+opts.expirationTtl : null });
      const body = { message: 'kv', content: Buffer.from(wrapped).toString('base64') };
      const sha = cache.get(key)?.sha ?? (await readRaw(key))?.sha;
      if (sha) body.sha = sha;
      try { const d = await api('PUT', pathOf(key), body); cache.set(key,{v:value,at:Date.now(),sha:d.content.sha}); }
      catch (_) { const cur = await readRaw(key); if (cur) body.sha = cur.sha; const d = await api('PUT', pathOf(key), body); cache.set(key,{v:value,at:Date.now(),sha:d.content.sha}); }
    },
    async delete(key) {
      const sha = cache.get(key)?.sha ?? (await readRaw(key))?.sha;
      cache.delete(key);
      if (sha) await api('DELETE', pathOf(key), { message: 'kv del', sha });
    },
  };
}

export function makeKv(env = process.env, fetchImpl = fetch) {
  if (env.UPSTASH_REDIS_REST_URL || env.KV_REST_API_URL) return makeRedisKv(env, fetchImpl);
  if (env.GH_KV_REPO && env.GH_KV_TOKEN) return makeGithubKv(env, fetchImpl);
  return makeBlobKv(env);
}
