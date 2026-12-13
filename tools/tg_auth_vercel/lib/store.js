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
