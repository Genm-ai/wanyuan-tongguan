// TG 鉴权 Worker（2026-12-12 定版；12-13 用户令：查群号即可，无需关注频道）。
//
// 唯一鉴权：原签名鉴权链（仓库 feed.txt → CF hmauth → 24h 缓存）
// 已整项移除。流程：用户私聊机器人要一次性注册 ID（在鸿蒙群内才发，无需关注频道）
// → 回软件填 ID → 本 Worker 校验绑定 device ↔ tg → 下发签名凭证
// + 内置源密钥。未验证软件 2 分钟退出（壳侧），退群拿不到续期。
//
// 机器人面板：按钮面板（/start 欢迎语+内联按钮）与 Mini App
// 网页面板（GET /panel，鸿蒙视界面板）并存——按钮管要注册 ID/
// 查状态/说明，Mini App 管我的绑定/站点大厅/软件下载三页签，
// 菜单按钮打开面板（setChatMenuButton 部署侧执行，见 README）。
//
// 密钥只放 Worker secret，绝不进仓、绝不进包：
//   BOT_TOKEN / SOURCE_KEY / SIGNING_KEY_JWK / WEBHOOK_SECRET
// 新机器人注册路（2026-12-13 用户令「使用另一个机器人做新的注册」，
// 旧机器人面板残留旧按钮恒 1027）：BOT_TOKEN_2 / BOT_USERNAME_2 /
// WEBHOOK_SECRET_2 可选，配了才启用 /bot2；与旧机器人共用同一
// 存储/绑定/预设池，initData 双 token 验签，查群双机器人互备。
//
// 接口：
//   POST /bind/claim {device_id, reg_id} → {in_group, credential?, source_key?}
//   POST /check      {device_id}         → {in_group, credential?, source_key?}
//   POST /bot        Telegram webhook（secret 头校验；消息+callback_query）
//   POST /bot2       新机器人 webhook（同上，回复走新机器人）
//   GET  /panel      Mini App 面板页（鸿蒙视界面板）
//   POST /api/panel  {initData}          → 面板数据（initData HMAC 验签）
//   POST /api/reg    {initData}          → 面板内要注册 ID
//   POST /api/checkin {initData}         → 面板签到保活（连签/积分/等级/榜）
//   POST /api/feedback {initData,text,version?} → 面板个人中心反馈
//   GET  /api/ping                       → 线路测速探针
// 旧 /bind/start 发码 + /bind/poll 轮询已下线（壳侧同步改注册 ID）。
//
// 存储：KV 命名空间 TG_AUTH。
//   reg:<ID>       → {tg_id, exp}       一次性注册 ID、24 小时
//   regof:<tg_id>  → <ID>               每人同时只留一个有效注册 ID
//   device:<id>    → {tg_id, bound_at, last_seen, device_name}
//   tg:<tg_id>     → {device_id, bound_at, last_seen, device_name}
//                    一号一设备；已绑定再要注册 ID 须走换设备重绑
//                    （二次确认），发码即作废旧绑定，旧凭证不能续期
//   cache:release  → 最新 Release 缓存（10 分钟，防 GitHub 限流）
//   preset:pool    → {exp, ids:{<ID>:0|tg_id|-1}, assigned:{<ID>:exp}}
//                    预设注册 ID 池 300000 个分片存 preset:meta+preset:shard:<n>；注册时
//                    随机抽一个私发本人，用过作废不重复，未发放不可抢。
//   checkin:<tg_id> → {day, streak, points, total_days, last_at, name}
//                    每日签到保活（2026-12-14 用户令）：当天没签到
//                    软件盖提示页去群里签到，签完才进界面；每人每天
//                    只写一次，重复签到读缓存回执不重写不重发群。
//   checkin:board  → {entries:{<tg_id>:{name,points,streak,day}}}
//                    积分榜聚合（只在签到成功时写、留前 100 名）。
//   profile:<tg_id> → {first_at}  首次开户（第一次打开面板落盘）
//   visits         → {day, today, total, ids:[今日已记 tg_id]}
//                    面板访问计数（2026-12-14 面板改版）：每人每天
//                    只记一次、一次一写，重复打开零写不烧额度。
//   notified:release → {tag, at}  新版群通知已发标记（防重复发同一版）
//   feedback:log   → {items:[{id,tg_id,name,username,text,photo_file_id,
//                    version,device,source,at}]}  用户反馈/bug 收集
//                    （2026-12-14 用户令段德收反馈）：只留最近 200 条，
//                    管理员 /bugs 拉清单派工改善；每人每天限 5 条防刷。
//   feedback:pending:<tg_id> → {exp}  点了反馈按钮/发了空 /feedback 后
//                    10 分钟内下一条私聊文字/截图按反馈收。
//   checkin:pending_delete → [{chat_id, message_id, delete_at, bot}]
//                    签到战绩卡待删队列（2026-12-14 用户令「签到
//                    信息发群里停留60秒自动消失」）：发卡即落队列，
//                    waitUntil 延时删 + 后续请求顺带清过期双保险。

const REG_TTL_SECONDS = 24 * 3600; // 未绑定 ID 有效期 24 小时（2026-12-13 用户令），过期作废；一号只领一个，换 ID 旧报废
// KV 多留 1 小时：过期码能明示 expired、已用码能幂等回放/明示 used，
// 不再和不存在的码混成 invalid（群反馈填了无效分不清原因）。
const REG_KV_TTL_SECONDS = REG_TTL_SECONDS + 3600;
const CREDENTIAL_TTL_SECONDS = 24 * 3600;
// 省额度（2026-12-13 KV 写满定根：免费版 KV 写 1000/日先满，
// Workers 请求/KV 读远未满）：Release 缓存 60 秒一写满流量下
// 1440 写/日自己就能爆，拉长到 10 分钟（≤144 写/日）+ 内存缓存。
const RELEASE_CACHE_SECONDS = 600;
// /check 最近验证落盘节流：此前每次 check 写 device+tg 两次，
// 是写额度主耗之一。12 小时才刷新一次且只写 tg 一条（面板读它），
// 写失败也不锁已绑定用户（见 /check）。
const LAST_SEEN_WRITE_SECONDS = 12 * 3600;
// 查群正缓存 30 秒（仅 /check 路径）：挡重试风暴的重复
// getChatMember+KV 读；退群主路靠 webhook 删绑定立即失效，
// 注册/claim/面板发码不走缓存、实时查群。
const MEMBER_CACHE_MS = 30 * 1000;
const GROUP_ID_CACHE_MS = 10 * 60 * 1000;
// isolate 内存缓存（按 KV 绑定对象隔离，单测多 env 不串）：
// 群号/查群结果/Release 都不落 KV，不吃写额度。
const groupIdCache = new WeakMap();
const memberCache = new WeakMap();
const releaseMemCache = new WeakMap();
const notifiedMemCache = new WeakMap();
const INITDATA_MAX_AGE_SECONDS = 24 * 3600;
// 面板直达 Vercel（2026-12-13 用户报面板 1027）：CF 额度满时
// tgauth 面板页直接 1027 打不开，菜单/机器人按钮一律指 Vercel。
const DEFAULT_PANEL_URL = 'https://hongmeng-tg-auth.vercel.app/panel';
// env 里残留旧 CF 面板地址一律不认（额度满 1027），强制 Vercel 直达。
function panelUrlOf(env) {
  const u = (env && env.PANEL_URL) || '';
  return u && !u.includes('tgauth.ystv.top') ? u : DEFAULT_PANEL_URL;
}
// 双机器人：旧 @minsaav_bot + 新机器人（BOT_TOKEN_2，待用户
// BotFather 建好给 token 后配 env 启用）。面板 initData 是按
// 打开它的那个机器人 token 签的，验签必须两个都试；回复/查群
// 走收到消息的那个机器人，查群失败再换另一个互备（新机器人
// 还没进鸿蒙群时旧机器人仍能查，不挡注册）。
function botTokensOf(env) {
  return [...new Set([env?.BOT_TOKEN, env?.BOT_TOKEN_2].filter(Boolean))];
}
function botUsernameOf(env) {
  return String(env?.BOT_USERNAME || 'minsaav_bot').replace(/^@/, '');
}
function scopedBotEnv(env, isSecond) {
  if (isSecond) {
    return { ...env, BOT_TOKEN: env.BOT_TOKEN_2,
      BOT_USERNAME: env.BOT_USERNAME_2 || 'wodepachon_bot',
      BOT_TOKEN_ALT: env.BOT_TOKEN };
  }
  return { ...env, BOT_TOKEN_ALT: env.BOT_TOKEN_2 };
}
const DEFAULT_GROUP_URL = 'https://t.me/+KcwQEM-7SqA0M2Rl'; // 鸿蒙群邀请链接
const DEFAULT_RELEASE_REPO = 'hoyittvggfh45/wanyuan-tongguan';

// 2026-12-13（用户报「领取失败，稍后再试」）：CF KV 有每日写入额度，
// 额度满/瞬时抖动时 put 会抛错——以前一路抛到 handleRequest 外面变成
// 500，面板只能显示「领取失败」。改成写失败不炸、由调用处决定降级：
// 凭证下发、check 续期这类写不是为了结果正确性（读到的旧记录照样能
// 签凭证），写失败绝不该让用户用不了。
async function safeGet(env, key) {
  try { return await env.TG_AUTH.get(key); } catch (_) { return null; }
}
async function safePut(env, key, value, opts) {
  try {
    await env.TG_AUTH.put(key, value, opts);
    return true;
  } catch (_) {
    return false;
  }
}

async function safeDelete(env, key) {
  try {
    await env.TG_AUTH.delete(key);
    return true;
  } catch (_) {
    return false;
  }
}

// /check 的 last_seen 刷新节流：软件每隔几分钟就 /check 一次，原来每次
// 写两条 KV，一天下来光刷新就能把免费额度写满。半小时内不重复写，
// 凭证照发（24h 有效，不靠 last_seen）。
const CHECK_TOUCH_SECONDS = 30 * 60;

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      // 面板智能切换鉴权线路：面板页在任一路打开，接口可跨路调
      // Vercel 主/CF 备（预设池只在 Vercel，机器人只抽 TG 版池）。
      'access-control-allow-origin': '*',
      'access-control-allow-methods': 'POST, GET, OPTIONS',
      'access-control-allow-headers': 'content-type',
    },
  });
}

function b64url(bytes) {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function randomRegId() {
  // 10 位大写字母+数字，去掉易混字符；一次性、24 小时过期。
  const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  const buf = new Uint8Array(10);
  crypto.getRandomValues(buf);
  return [...buf].map((b) => alphabet[b % alphabet.length]).join('');
}

function validDeviceId(id) {
  return typeof id === 'string' && /^[A-Za-z0-9_-]{16,128}$/.test(id);
}

function normalizeRegId(id) {
  return typeof id === 'string' ? id.trim().toUpperCase().replace(/[\s-]/g, '') : '';
}

// getChatMember 状态判定：群与频道同口径。
// creator/administrator/member 在；restricted 看 is_member；
// left/kicked 不在。频道订阅者 status=member，同样适用。
export function isInChat(member) {
  if (!member || typeof member.status !== 'string') return false;
  switch (member.status) {
    case 'creator':
    case 'administrator':
    case 'member':
      return true;
    case 'restricted':
      return member.is_member === true;
    default:
      return false;
  }
}

async function tgApi(env, method, payload, fetchImpl) {
  const res = await fetchImpl(
    `https://api.telegram.org/bot${env.BOT_TOKEN}/${method}`,
    {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(payload),
    },
  );
  return res.json();
}

async function sha256Hex(text) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function sourceKeyFingerprint(env) {
  const raw = Uint8Array.from(atob(env.SOURCE_KEY), (c) => c.charCodeAt(0));
  const digest = await crypto.subtle.digest('SHA-256', raw);
  return [...new Uint8Array(digest)]
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
    .slice(0, 16);
}

async function signCredential(env, payload) {
  const key = await crypto.subtle.importKey(
    'jwk',
    JSON.parse(env.SIGNING_KEY_JWK),
    { name: 'ECDSA', namedCurve: 'P-256' },
    false,
    ['sign'],
  );
  const body = b64url(new TextEncoder().encode(JSON.stringify(payload)));
  const sig = await crypto.subtle.sign(
    { name: 'ECDSA', hash: 'SHA-256' },
    key,
    new TextEncoder().encode(body),
  );
  return `${body}.${b64url(new Uint8Array(sig))}`;
}

// 鸿蒙群号：用户不知群号、只有邀请链接。机器人被拉进鸿蒙群后
// webhook（my_chat_member/群消息）自动识别 chat_id 存 KV
// config:chat_id，鉴权查该群成员。未识别前不锁已绑定（放行），
// env.CHAT_ID 仅作已识别值缺失时的旧兜底不启用——须先识别真群。
async function groupChatId(env) {
  const hit = groupIdCache.get(env.TG_AUTH);
  if (hit && Date.now() - hit.at < GROUP_ID_CACHE_MS) return hit.value;
  const value = (await safeGet(env, 'config:chat_id')) || null;
  groupIdCache.set(env.TG_AUTH, { value, at: Date.now() });
  return value;
}

async function checkMember(env, tgId, fetchImpl, { cachePositive = false } = {}) {
  const chatId = await groupChatId(env);
  if (!chatId) return { ok: true, inGroup: true, status: 'undiscovered' };
  if (cachePositive) {
    const hit = memberCache.get(env.TG_AUTH)?.get(String(tgId));
    if (hit && Date.now() - hit.at < MEMBER_CACHE_MS) return hit.value;
  }
  // TG API 偶发抖动/限流会让整次鉴权报 lookup_failed（用户看到「领取
  // 失败，稍后再试」）。查群成员是幂等只读，失败立刻重试一次即可，
  // 别让一次 5xx 把用户挡在门外。
  let res = await tgApi(
    env,
    'getChatMember',
    { chat_id: chatId, user_id: tgId },
    fetchImpl,
  );
  if (!res.ok) {
    res = await tgApi(
      env,
      'getChatMember',
      { chat_id: chatId, user_id: tgId },
      fetchImpl,
    );
  }
  // 双机器人互备：本机器人查不到（还没进群/被移出）换另一个查，
  // 任一查到即认；两个都查不到才 lookup_failed。
  const altToken = env.BOT_TOKEN_ALT ||
    (env.BOT_TOKEN_2 && env.BOT_TOKEN_2 !== env.BOT_TOKEN
      ? env.BOT_TOKEN_2 : null);
  if (!res.ok && altToken && altToken !== env.BOT_TOKEN) {
    res = await tgApi(
      { ...env, BOT_TOKEN: altToken },
      'getChatMember',
      { chat_id: chatId, user_id: tgId },
      fetchImpl,
    );
  }
  if (!res.ok) return { ok: false, inGroup: false };
  const value = { ok: true, inGroup: isInChat(res.result), status: res.result?.status };
  if (cachePositive && value.inGroup) {
    let perKv = memberCache.get(env.TG_AUTH);
    if (!perKv) { perKv = new Map(); memberCache.set(env.TG_AUTH, perKv); }
    perKv.set(String(tgId), { value, at: Date.now() });
  }
  return value;
}

async function issueUnlock(env, deviceId, tgId, now, fetchImpl = fetch) {
  // 2026-12-13 迁 Vercel 混合口径：SIGNING_KEY_JWK/SOURCE_KEY 只在
  // CF secret 里读不出来、壳内嵌公钥验签换钥必断旧版。Vercel 版
  // （面板/注册/存储，节流全保留）签凭证时代理回 CF 内部端点
  // /internal/issue，CF 只签名不写 KV（写额度不再卡注册）。
  // CF 版不设 SIGN_PROXY_URL，走本地签名原路。
  if (env.SIGN_PROXY_URL && env.INTERNAL_SECRET) {
    const res = await fetchImpl(env.SIGN_PROXY_URL, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'x-internal-secret': env.INTERNAL_SECRET,
        'user-agent': 'hongmeng-vercel/1.0',
      },
      body: JSON.stringify({ device_id: deviceId, tg_id: tgId }),
    });
    const data = await res.json().catch(() => null);
    if (!res.ok || !data?.credential) {
      throw new Error(`sign proxy failed: ${res.status}`);
    }
    return data;
  }
  const exp = now() + CREDENTIAL_TTL_SECONDS;
  const credential = await signCredential(env, {
    tg_id: tgId,
    device_id: deviceId,
    exp,
    key_fp: await sourceKeyFingerprint(env),
  });
  return {
    in_group: true,
    tg_id: tgId,
    credential,
    source_key: env.SOURCE_KEY,
    expires_at: exp,
  };
}

function cleanDeviceName(name) {
  return typeof name === 'string' ? name.trim().slice(0, 80) : '';
}

async function bindDevice(env, deviceId, tgId, now, deviceName = '') {
  // 一号一设备防共享：该号旧绑定的设备记录清掉，新绑顶旧绑。
  const oldRaw = await safeGet(env, `tg:${tgId}`);
  let sameDeviceOld = null;
  if (oldRaw) {
    const old = JSON.parse(oldRaw);
    if (old.device_id === deviceId) {
      sameDeviceOld = old;
      // 幂等重放（claim 超时重试/同设备重复验证）：绑定没变不重写
      // KV，省写额度；设备名有更新才落盘。但必须 device: 一条
      // 真在才算绑好（12.118）：两条记录非原子写，tg: 写成
      // device: 没写成时面板显已绑定、壳 /check 恒 unbound
      // 重复弹窗，旧幂等口径还把半写当成功永不补。
      const devRaw = await safeGet(env, `device:${deviceId}`);
      if (devRaw &&
          (!cleanDeviceName(deviceName) ||
           old.device_name === cleanDeviceName(deviceName))) {
        return true; // 幂等重放：两条都在，算写成功
      }
    } else {
      await safeDelete(env, `device:${old.device_id}`);
    }
  }
  const boundAt = sameDeviceOld?.bound_at ?? now();
  const name = cleanDeviceName(deviceName) ||
    sameDeviceOld?.device_name || '';
  // 两条记录缺一条都绑不成，所以这里必须都写成功才算成功；额度满时返回
  // false，由调用处回 busy（面板提示稍等），而不是抛 500 变「领取失败」。
  const okDevice = await safePut(
    env,
    `device:${deviceId}`,
    JSON.stringify({ tg_id: tgId, bound_at: boundAt, last_seen: boundAt, device_name: name }),
  );
  const okTg = await safePut(
    env,
    `tg:${tgId}`,
    JSON.stringify({ device_id: deviceId, bound_at: boundAt, last_seen: boundAt, device_name: name }),
  );
  return okDevice && okTg;
}

/// 2026-12-13 用户令「机器人注册自动注册」：面板从 Mini App 的
/// startapp 参数带上本机 device_id（壳子点「一键自动注册」时拼
/// `?startapp=dev_<deviceId>`），面板一打开就把 device <-> tg 绑好，
/// 用户不用复制注册 ID、不用回软件粘贴——壳子那边 3 秒轮一次 /check，
/// 绑上就自动解锁。
/// 返回 {ok:true, already} / {error:'not_member'|'already_bound'|'lookup_failed'|'busy'}。
async function autoBindByDevice(env, tgId, deviceId, now, fetchImpl, {
  rebind = false,
  deviceName = '',
  member: prefetchedMember = null,
} = {}) {
  if (!validDeviceId(deviceId)) return { error: 'bad_device' };
  const member = prefetchedMember ?? await checkMember(env, tgId, fetchImpl);
  if (!member.ok) return { error: 'lookup_failed' };
  if (!member.inGroup) return { error: 'not_member' };
  const bound = await boundRecord(env, tgId);
  if (bound) {
    if (bound.device_id === deviceId) {
      // 半写自愈（12.118）：绑定两条记录 device:/tg: 不是原子写，
      // tg: 写成 device: 没写成时面板显已绑定、壳 /check 恒
      // unbound 重复弹窗。已绑定再进面板顺手补齐 device: 一条。
      const devRaw = await safeGet(env, `device:${deviceId}`);
      if (!devRaw) {
        const wrote = await bindDevice(env, deviceId, tgId, now, deviceName);
        if (!wrote) return { error: 'busy' };
      }
      return { ok: true, already: true };
    }
    if (!rebind) return { error: 'already_bound' };
    await safeDelete(env, `device:${bound.device_id}`);
    await safeDelete(env, `tg:${tgId}`);
  }
  const wrote = await bindDevice(env, deviceId, tgId, now, deviceName);
  if (!wrote) return { error: 'busy' };
  return { ok: true, already: false };
}

// 已绑定记录（无则 null）。面板显设备信息、重绑门都走它。
async function boundRecord(env, tgId) {
  const raw = await safeGet(env, `tg:${tgId}`);
  if (!raw) return null;
  try { return JSON.parse(raw); } catch (_) { return null; }
}

// 绑定状态对账（2026-12-14 用户报「鉴权状态显示还没绑定，
// 软件也进去了」）：面板只读 tg: 一条，半写（device: 写成
// tg: 没写成）/负缓存时显还没绑定，壳却凭 device:/凭证缓存
// 已放行，状态与实际不一致。面板带 device_id 时两条都查：
// device: 指向本人即已绑定，顺手补齐 tg: 自愈（保留原绑定
// 时间/设备名）；两条都查不到才真未绑定。哈希路本机验证
// 放行服务端无绑定记录，面板文案单独说明不冒充未绑定。
async function resolveBound(env, tgId, deviceId = '') {
  const bound = await boundRecord(env, tgId);
  if (bound) return { bound, source: 'tg' };
  if (!validDeviceId(deviceId)) return { bound: null, source: null };
  const raw = await safeGet(env, `device:${deviceId}`);
  if (!raw) return { bound: null, source: null };
  let dev = null;
  try { dev = JSON.parse(raw); } catch (_) { return { bound: null, source: null }; }
  if (String(dev.tg_id) !== String(tgId)) return { bound: null, source: null };
  const healed = {
    device_id: deviceId,
    bound_at: dev.bound_at ?? null,
    last_seen: dev.last_seen ?? dev.bound_at ?? null,
    device_name: dev.device_name || '',
  };
  await safePut(env, `tg:${tgId}`, JSON.stringify(healed));
  return { bound: healed, source: 'device' };
}

// 退群立即失效：删绑定+设备记录+未用注册 ID，凭证不能再续期，
// 壳下次复查 /check 回 unbound/not_member 立即锁死。
async function unbindTg(env, tgId) {
  const bound = await boundRecord(env, tgId);
  if (bound?.device_id) await env.TG_AUTH.delete(`device:${bound.device_id}`);
  if (bound) await env.TG_AUTH.delete(`tg:${tgId}`);
  const regId = await safeGet(env, `regof:${tgId}`);
  if (regId) {
    await env.TG_AUTH.delete(`reg:${regId}`);
    await env.TG_AUTH.delete(`regof:${tgId}`);
  }
  // 退群清新人邀请记录，重新进群再发注册邀请。
  await safeDelete(env, `welcome:${tgId}`);
  memberCache.get(env.TG_AUTH)?.delete(String(tgId));
}


// ---------------------------------------------------------------------------
// 每日签到保活（2026-12-14 用户令「机器人面板新增签到保活鉴权ID
// 签到完成显示在群里」+「没有签到提示群里签到才能进软件界面」）
// 版式照同类群签到卡参考（等级/连签/签到分/成就/积分榜），名称
// 文案用咱们自己的。口径：
// - 在鸿蒙群内才可签（群外不回口径不变，面板显不在群）；退群
//   照常锁，签到不复活已报废/已过期 ID、不绕过退群失效。
// - 签到保活：已绑定刷新最近验证（12 小时节流同 /check）；未绑定
//   且手里有未过期注册 ID 的，把 ID 有效期续满 24 小时（剩余
//   >12 小时不重写，节流）。
// - 节流：每人每天只写一次签到记录（+榜单一次），重复签到走
//   isolate 内存缓存/读记录回执，不重复写、不重复发群防刷屏。
// - /check 与 claim 成功回执带 checkin 今日状态供壳判定盖不盖
//   签到提示页；字段缺失（旧服务端）壳不盖，不把人锁死。
// - 抗限流：签到走 Vercel 主路、CF 只是兜底（tgauth 反代 Vercel，
//   同一份存储，签到记录只有一份、按天幂等不双记）；任一路限流/
//   连不上时壳签到门不锁人（状态未知不盖页，凭证有效期内放行）；
//   整天签不了漏签 1 天自动补签不断连签（见 checkinStreakAliveDay）。
// - 战绩卡停留 60 秒自动消失（2026-12-14 用户令）：只删签到信息，
//   新版通知/注册邀请等其他群通知不自动删。服务端无长驻进程，
//   双保险：发卡先落待删队列（防函数回收丢删），waitUntil 延时
//   60 秒删；waitUntil 被平台回收/额度满落不了队列时，后续任意
//   请求顺带清过期队列补删。删失败不重试、不刷屏。
// ---------------------------------------------------------------------------

const CHECKIN_TZ_OFFSET_SECONDS = 8 * 3600; // 按北京时间算「今天」。
const CHECKIN_LEVELS = [
  [2500, '👑 元老'],
  [1000, '🏆 核心'],
  [500, '⭐ 老友'],
  [200, '🌿 熟客'],
  [50, '🍃 常客'],
  [0, '🌱 新客'],
];

export function checkinDay(nowSeconds) {
  return new Date((nowSeconds + CHECKIN_TZ_OFFSET_SECONDS) * 1000)
    .toISOString().slice(0, 10);
}

function checkinPrevDay(day, back = 1) {
  const t = Date.parse(`${day}T00:00:00Z`) - back * 24 * 3600 * 1000;
  return new Date(t).toISOString().slice(0, 10);
}

// 抗限流宽限（2026-12-14 用户问「万一CF又限流别人签到不了呢」）：
// 任一路限流/故障整天签不了，不该把连签清零——漏签 1 天下次签到
// 自动补上、连签不断（makeup 标记）；漏 2 天及以上才清零重计。
// 服务端无法区分「故障漏签」与「忘了签」，宽限一视同仁只宽 1 天，
// 积分只给签到当天一份，补签不补发漏掉那天的积分。
function checkinStreakAliveDay(day, today) {
  return day === today || day === checkinPrevDay(today) ||
    day === checkinPrevDay(today, 2);
}

export function checkinLevel(points) {
  for (const [min, name] of CHECKIN_LEVELS) {
    if (points >= min) return name;
  }
  return '🌱 新客';
}

export function checkinPointsFor(streak) {
  return 10 + Math.min(streak, 10) * 2;
}

function checkinAchievement(rec) {
  if (rec.streak >= 30) return '🔥 连签 30 天';
  if (rec.streak >= 7) return '🔥 连签一周';
  if (rec.total_days >= 30) return '📆 累计签到 30 天';
  if (rec.total_days >= 7) return '📆 累计签到一周';
  return '🌱 坚持签到攒积分';
}

// 重复签到回执缓存（isolate 内存，按 KV 绑定隔离）：当天已签的
// 人再点签到直接回缓存，不读不写 KV、不重发群。
const checkinCache = new WeakMap();

async function checkinRecord(env, tgId) {
  const raw = await safeGet(env, `checkin:${tgId}`);
  if (!raw) return null;
  try { return JSON.parse(raw); } catch (_) { return null; }
}

async function checkinStatus(env, tgId, now) {
  const today = checkinDay(now());
  const rec = await checkinRecord(env, tgId);
  const signedToday = rec?.day === today;
  const streakAlive = rec && checkinStreakAliveDay(rec.day, today);
  return {
    day: today,
    signed_today: signedToday,
    streak: streakAlive ? (rec.streak ?? 0) : 0,
    points: rec?.points ?? 0,
    total_days: rec?.total_days ?? 0,
    level: checkinLevel(rec?.points ?? 0),
  };
}

// 给 /check、claim 成功回执附今日签到状态（壳据此盖签到提示页）
// + 最新版摘要（壳鉴权页/签到页有新版显「提示更新软件」入口），
// 并顺带查发新版群通知（防重复标记，见 maybeNotifyRelease）。
async function withCheckin(env, unlock, tgId, now, fetchImpl = fetch) {
  let out = unlock;
  try {
    out = { ...out, checkin: await checkinStatus(env, tgId, now) };
  } catch (_) {
    // 签到状态读不到不挡鉴权回执，壳字段缺失不盖页。
  }
  try {
    const release = await latestRelease(env, fetchImpl, now);
    const latest = latestSummary(release);
    if (latest) out = { ...out, latest };
    await maybeNotifyRelease(env, fetchImpl, now, release);
  } catch (_) {
    // 最新版读不到壳不显更新提示，不挡鉴权。
  }
  return out;
}

async function checkinBoard(env) {
  const raw = await safeGet(env, 'checkin:board');
  if (!raw) return {};
  try {
    const board = JSON.parse(raw);
    return board && typeof board.entries === 'object' && board.entries
      ? board.entries : {};
  } catch (_) { return {}; }
}

function boardSorted(entries) {
  return Object.entries(entries)
    .map(([tgId, e]) => ({ tg_id: tgId, ...e }))
    .sort((a, b) => (b.points ?? 0) - (a.points ?? 0) ||
      (b.streak ?? 0) - (a.streak ?? 0));
}

async function checkinBoardView(env, tgId) {
  const sorted = boardSorted(await checkinBoard(env));
  const idx = sorted.findIndex((e) => String(e.tg_id) === String(tgId));
  return {
    rank: idx >= 0 ? idx + 1 : null,
    top: sorted.slice(0, 10).map((e, i) => ({
      rank: i + 1,
      name: e.name || '群友',
      points: e.points ?? 0,
      streak: e.streak ?? 0,
      level: checkinLevel(e.points ?? 0),
    })),
  };
}

// 榜单只在签到成功时写一次，留前 100 名防单 key 膨胀。
async function updateCheckinBoard(env, tgId, name, rec) {
  const entries = await checkinBoard(env);
  entries[String(tgId)] = {
    name: name || entries[String(tgId)]?.name || '群友',
    points: rec.points,
    streak: rec.streak,
    day: rec.day,
  };
  const sorted = boardSorted(entries).slice(0, 100);
  const pruned = {};
  for (const e of sorted) {
    const { tg_id, ...rest } = e;
    pruned[tg_id] = rest;
  }
  await safePut(env, 'checkin:board', JSON.stringify({ entries: pruned }));
  const idx = sorted.findIndex((e) => String(e.tg_id) === String(tgId));
  return idx >= 0 ? idx + 1 : null;
}

// 签到保活鉴权 ID：已绑定刷最近验证（节流同 /check）；未绑定手里
// 有未过期注册 ID 的续满 24 小时。已过期/已作废的不复活。
async function keepaliveOnCheckin(env, tgId, now) {
  const bound = await boundRecord(env, tgId);
  if (bound) {
    const lastSeen = bound.last_seen ?? bound.bound_at ?? 0;
    if (now() - lastSeen >= LAST_SEEN_WRITE_SECONDS) {
      await safePut(env, `tg:${tgId}`, JSON.stringify({
        ...bound, last_seen: now(),
      }));
    }
    return 'bound';
  }
  const regId = await safeGet(env, `regof:${tgId}`);
  if (!regId) return 'none';
  const raw = await safeGet(env, `reg:${regId}`);
  if (raw) {
    try {
      const rec = JSON.parse(raw);
      if (rec.tg_id === tgId && rec.exp > now()) {
        if (rec.exp < now() + 12 * 3600) {
          await safePut(env, `reg:${regId}`,
            JSON.stringify({ tg_id: tgId, exp: now() + REG_TTL_SECONDS }),
            { expirationTtl: REG_KV_TTL_SECONDS });
          await safePut(env, `regof:${tgId}`, regId,
            { expirationTtl: REG_KV_TTL_SECONDS });
          return 'reg_extended';
        }
        return 'reg';
      }
    } catch (_) {}
    return 'none'; // 过期/对不上不复活。
  }
  // 预设池 ID：assigned 未过期才续，过期作废不复活。
  const meta = await presetMeta(env);
  if (meta) {
    const idx = presetShardOf(regId, Number(meta.shards));
    const shard = await presetShard(env, idx);
    const exp = shard?.assigned?.[regId] ?? 0;
    if (shard && shard.ids[regId] === tgId && exp > now()) {
      if (exp < now() + 12 * 3600) {
        shard.assigned[regId] = now() + REG_TTL_SECONDS;
        await safePut(env, `preset:shard:${idx}`, JSON.stringify(shard));
        await safePut(env, `regof:${tgId}`, regId,
          { expirationTtl: REG_KV_TTL_SECONDS });
        return 'reg_extended';
      }
      return 'reg';
    }
    return 'none';
  }
  const pool = await presetPool(env);
  const exp = pool?.assigned?.[regId] ?? 0;
  if (pool && pool.ids[regId] === tgId && exp > now()) {
    if (exp < now() + 12 * 3600) {
      pool.assigned[regId] = now() + REG_TTL_SECONDS;
      await safePut(env, 'preset:pool', JSON.stringify(pool));
      await safePut(env, `regof:${tgId}`, regId,
        { expirationTtl: REG_KV_TTL_SECONDS });
      return 'reg_extended';
    }
    return 'reg';
  }
  return 'none';
}

function checkinCardText(user, card) {
  const esc = (s) => String(s ?? '').replace(/&/g, '&amp;')
    .replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const name = esc(user.first_name || user.username || '群友');
  return '📅 鸿蒙视界 · 今日签到\n' +
    `👤 <a href="tg://user?id=${user.id}">${name}</a>\n` +
    `🏅 等级：${card.level}（累计 ${card.points} 分）\n` +
    `🔥 连续签到：${card.streak} 天 · 今日 +${card.gained} 分\n` +
    `🎖 成就：${card.achievement}\n` +
    `📆 累计签到：${card.total_days} 天` +
    (card.rank ? ` · 积分榜第 ${card.rank} 名` : '') + '\n' +
    '✅ 鉴权 ID 已保活。没签到的点下面打开面板签到，' +
    '签到后才能进软件界面。';
}

// 战绩卡 60 秒自动消失：待删队列落存储 + waitUntil 延时删 +
// 后续请求顺带清过期。队列只装签到卡，其他群通知不进队列。
const CHECKIN_CARD_DELETE_SECONDS = 60;
const CHECKIN_PENDING_DELETE_KEY = 'checkin:pending_delete';
const CHECKIN_PENDING_DELETE_MAX = 500;
// 顺带清节流：同一 isolate 10 秒内只查一次队列，/check 等高频
// 请求不被拖慢；群里签到高峰请求密，过期卡最迟多停几秒。
const CHECKIN_SWEEP_THROTTLE_SECONDS = 10;
const checkinSweepAt = new WeakMap();
// 队列读写串行化（同 isolate 内）：入队与清队列并发不互相覆写丢条。
const checkinQueueLocks = new WeakMap();
function withCheckinQueueLock(env, fn) {
  const prev = checkinQueueLocks.get(env.TG_AUTH) ?? Promise.resolve();
  const run = prev.then(fn, fn);
  checkinQueueLocks.set(env.TG_AUTH, run.catch(() => {}));
  return run;
}

async function checkinPendingDeletes(env) {
  const raw = await safeGet(env, CHECKIN_PENDING_DELETE_KEY);
  if (!raw) return [];
  try {
    const list = JSON.parse(raw);
    return Array.isArray(list)
      ? list.filter((e) => e && e.chat_id != null && e.message_id != null)
      : [];
  } catch (_) { return []; }
}

// 发卡的机器人是哪台：删消息必须用发卡那台的 token（机器人删
// 自己消息不用管理员权限，跨机器人删要管理员且易失败）。
function checkinCardBotSlot(env) {
  return env.BOT_TOKEN_2 && env.BOT_TOKEN === env.BOT_TOKEN_2 ? '2' : '1';
}
function checkinDeleteEnv(env, entry) {
  const token = entry.bot === '2'
    ? (env.BOT_TOKEN_2 || env.BOT_TOKEN)
    : env.BOT_TOKEN;
  return token ? { ...env, BOT_TOKEN: token } : null;
}

async function deleteCheckinCard(env, fetchImpl, entry) {
  const denv = checkinDeleteEnv(env, entry);
  if (!denv) return false;
  try {
    const res = await tgApi(denv, 'deleteMessage', {
      chat_id: entry.chat_id,
      message_id: entry.message_id,
    }, fetchImpl);
    return res?.ok === true;
  } catch (_) { return false; }
}

// 清过期队列：到期的逐条删，成败都出队不重试（消息已被手动删/
// 超 48 小时删不掉时重试只会刷 API）。返回本轮处理过的 message_id
// 集合，供 waitUntil 路判断要不要直删兜底。
async function sweepCheckinCardDeletes(env, fetchImpl, now) {
  return withCheckinQueueLock(env, async () => {
    const queue = await checkinPendingDeletes(env);
    const due = queue.filter((e) => (e.delete_at ?? 0) <= now());
    if (!due.length) return new Set();
    const keep = queue.filter((e) => (e.delete_at ?? 0) > now());
    for (const entry of due) {
      await deleteCheckinCard(env, fetchImpl, entry);
    }
    if (keep.length) {
      await safePut(env, CHECKIN_PENDING_DELETE_KEY, JSON.stringify(keep));
    } else {
      await safeDelete(env, CHECKIN_PENDING_DELETE_KEY);
    }
    return new Set(due.map((e) => String(e.message_id)));
  });
}

// 后续请求顺带清：节流后查队列，过期即删。waitUntil 延时删被
// 平台回收时靠这条补删，群越活跃删得越准时。
async function maybeSweepCheckinCardDeletes(env, fetchImpl, now) {
  const last = checkinSweepAt.get(env.TG_AUTH) ?? 0;
  if (now() - last < CHECKIN_SWEEP_THROTTLE_SECONDS) return;
  checkinSweepAt.set(env.TG_AUTH, now());
  await sweepCheckinCardDeletes(env, fetchImpl, now).catch(() => {});
}

// 发卡后登记 60 秒自动删：先落队列（函数回收也不丢），再用
// waitUntil 延时删（平台支持时准时消失）；落队列失败（额度满）
// 仍靠 waitUntil 直删兜底，两条都丢才留卡，不假装已删。
async function scheduleCheckinCardDelete(env, fetchImpl, now, entry,
  { waitUntil = null, delay = null } = {}) {
  const queued = await withCheckinQueueLock(env, async () => {
    const queue = await checkinPendingDeletes(env);
    if (!queue.some((e) => String(e.message_id) === String(entry.message_id) &&
        String(e.chat_id) === String(entry.chat_id))) {
      queue.push(entry);
    }
    const trimmed = queue.slice(-CHECKIN_PENDING_DELETE_MAX);
    return safePut(env, CHECKIN_PENDING_DELETE_KEY, JSON.stringify(trimmed));
  }).catch(() => false);
  if (typeof waitUntil === 'function') {
    const wait = delay ??
      ((ms) => new Promise((resolve) => setTimeout(resolve, ms)));
    try {
      waitUntil((async () => {
        await wait(CHECKIN_CARD_DELETE_SECONDS * 1000);
        const done = await sweepCheckinCardDeletes(env, fetchImpl, now)
          .catch(() => new Set());
        if (!done.has(String(entry.message_id))) {
          await deleteCheckinCard(env, fetchImpl, entry);
        }
      })());
    } catch (_) {}
  }
  return queued;
}

async function sendCheckinCardToGroup(env, fetchImpl, user, card) {
  const chatId = await groupChatId(env);
  if (!chatId) return null;
  const res = await tgApi(env, 'sendMessage', {
    chat_id: chatId,
    parse_mode: 'HTML',
    text: checkinCardText(user, card),
    reply_markup: { inline_keyboard: [[
      { text: '打开面板签到',
        url: `https://t.me/${botUsernameOf(env)}?start=panel` },
      { text: '直接签到', callback_data: 'checkin' },
    ]] },
  }, fetchImpl);
  if (res?.ok !== true) return null;
  return {
    chat_id: res.result?.chat?.id ?? chatId,
    message_id: res.result?.message_id ?? null,
  };
}

// 签到主路：面板 /api/checkin 与机器人「直接签到」按钮共用。
// 返回 {ok, already, ...战绩卡} / {error}。
async function doCheckin(env, fetchImpl, now, user,
  { member: prefetched = null, waitUntil = null, delay = null } = {}) {
  // waitUntil/delay 由入口经 deps 注入 env（CF ctx / Vercel
  // request-context），面板与机器人两路签到共用。
  waitUntil = waitUntil ?? env.WAIT_UNTIL ?? null;
  delay = delay ?? env.BG_DELAY ?? null;
  const tgId = user.id;
  const today = checkinDay(now());
  let perKv = checkinCache.get(env.TG_AUTH);
  const cached = perKv?.get(String(tgId));
  if (cached && cached.day === today) return { ...cached, already: true };
  // 实时查群不走正缓存：退群的人签到不许保活/复活。
  const member = prefetched ?? await checkMember(env, tgId, fetchImpl);
  if (!member.ok) return { error: 'lookup_failed' };
  if (!member.inGroup) return { error: 'not_member' };
  const prev = await checkinRecord(env, tgId);
  if (prev?.day === today) {
    // 已签过（另一 isolate/重启后）：读记录回执，不重写不重发群。
    const view = await checkinBoardView(env, tgId);
    const card = {
      ok: true, already: true, day: today,
      streak: prev.streak ?? 1, gained: prev.gained ?? 0,
      points: prev.points ?? 0, total_days: prev.total_days ?? 1,
      level: checkinLevel(prev.points ?? 0),
      achievement: checkinAchievement(prev), rank: view.rank,
      keepalive: 'already',
    };
    if (!perKv) { perKv = new Map(); checkinCache.set(env.TG_AUTH, perKv); }
    perKv.set(String(tgId), card);
    return card;
  }
  const makeup = prev?.day === checkinPrevDay(today, 2);
  const streak = (prev?.day === checkinPrevDay(today) || makeup)
    ? (prev.streak ?? 0) + 1 : 1;
  const gained = checkinPointsFor(streak);
  const name = String(user.first_name || user.username || prev?.name || '')
    .slice(0, 40);
  const rec = {
    day: today,
    streak,
    gained,
    points: (prev?.points ?? 0) + gained,
    total_days: (prev?.total_days ?? 0) + 1,
    makeup,
    last_at: now(),
    name,
  };
  // 签到记录写不进去（额度满）明示，不假装签到成功、不发群卡。
  if (!await safePut(env, `checkin:${tgId}`, JSON.stringify(rec))) {
    return { error: 'quota_exceeded' };
  }
  const keepalive = await keepaliveOnCheckin(env, tgId, now);
  const rank = await updateCheckinBoard(env, tgId, name, rec);
  const card = {
    ok: true, already: false, day: today, streak, gained, makeup,
    points: rec.points, total_days: rec.total_days,
    level: checkinLevel(rec.points),
    achievement: checkinAchievement(rec), rank, keepalive,
  };
  if (!perKv) { perKv = new Map(); checkinCache.set(env.TG_AUTH, perKv); }
  perKv.set(String(tgId), card);
  // 签到完成显示在群里（用户令）；发群失败不回滚签到，
  // 重复签到不重发防刷屏。战绩卡停留 60 秒自动消失（用户令）：
  // 发卡拿到 message_id 即登记待删，拿不到 id 不登记不假装。
  const sentCard = await sendCheckinCardToGroup(env, fetchImpl, user, card)
    .catch(() => null);
  card.group_sent = Boolean(sentCard);
  if (sentCard?.message_id != null) {
    card.group_delete_at = now() + CHECKIN_CARD_DELETE_SECONDS;
    await scheduleCheckinCardDelete(env, fetchImpl, now, {
      chat_id: sentCard.chat_id,
      message_id: sentCard.message_id,
      delete_at: card.group_delete_at,
      bot: checkinCardBotSlot(env),
    }, { waitUntil, delay }).catch(() => false);
  }
  return card;
}

// 发注册 ID：先查鸿蒙群成员，在鸿蒙群内才发（无需关注频道）；每人同时只留一个有效 ID（旧的作废）。
// 一次性注册：已绑定默认不发（already_bound），只有换设备重绑
// （rebind=true，面板/机器人二次确认后）才发，且发码即作废旧绑定
// ——旧设备凭证不能再续期，/check 回 unbound。
async function issueRegId(env, tgId, fetchImpl, now,
  { rebind = false, reuse = false, member: prefetched = null } = {}) {
  const member = prefetched ?? await checkMember(env, tgId, fetchImpl);
  if (!member.ok) return { error: 'lookup_failed' };
  if (!member.inGroup) return { error: 'not_member' };
  const bound = await boundRecord(env, tgId);
  if (bound && !rebind) return { error: 'already_bound' };
  if (bound && rebind) {
    if (bound.device_id) await env.TG_AUTH.delete(`device:${bound.device_id}`);
    await env.TG_AUTH.delete(`tg:${tgId}`);
  }
  const oldId = await safeGet(env, `regof:${tgId}`);
  // 面板自动发码：已有未过期码直接复用同一串，重开面板不作废
  // 用户正在软件里填的码；手动领取/重绑仍发新码作废旧码。
  if (reuse && oldId) {
    const pool0 = await presetPool(env);
    if (pool0 && pool0.ids[oldId] === tgId &&
        (pool0.assigned?.[oldId] ?? 0) > now()) {
      return { regId: oldId, expiresIn: pool0.assigned[oldId] - now(), rebound: false };
    }
    const raw = await safeGet(env, `reg:${oldId}`);
    if (raw) {
      try {
        const rec = JSON.parse(raw);
        if (rec.tg_id === tgId && rec.exp > now()) {
          return { regId: oldId, expiresIn: rec.exp - now(), rebound: false };
        }
      } catch (_) {}
    }
  }
  if (oldId) await env.TG_AUTH.delete(`reg:${oldId}`);
  // 预设池优先：随机抽一个未用 ID 私发本人（用户令「用户注册从帖子
  // 上随机发ID」），抽中即绑定 tg、用过作废不重复；池空/无池回落
  // 原随机生成。旧预设码同时作废，防一人数码。
  const presetId = await drawPresetId(env, tgId, oldId, now);
  if (presetId) {
    await env.TG_AUTH.put(`regof:${tgId}`, presetId, {
      expirationTtl: REG_KV_TTL_SECONDS,
    });
    return { regId: presetId, expiresIn: REG_TTL_SECONDS, rebound: Boolean(bound && rebind) };
  }
  const regId = randomRegId();
  await env.TG_AUTH.put(
    `reg:${regId}`,
    JSON.stringify({ tg_id: tgId, exp: now() + REG_TTL_SECONDS }),
    { expirationTtl: REG_KV_TTL_SECONDS },
  );
  await env.TG_AUTH.put(`regof:${tgId}`, regId, {
    expirationTtl: REG_KV_TTL_SECONDS,
  });
  return { regId, expiresIn: REG_TTL_SECONDS, rebound: Boolean(bound && rebind) };
}


// ---------------------------------------------------------------------------
// 预设注册 ID 池（2026-12-13 用户令：预设扩 300000 条）
// 口径：机器人从池里随机抽一个未用 ID 私发本人，抽中即绑 tg_id、
// 用过作废不重复，未发放的 ID 填了也不认（防抢用）。claim 后绑
// 真实 tg，退群失效/一号一设备口径与正常注册完全一致。池抽空
// 回落原随机生成发码。ids 值：0 未用 / tg_id 已发放 / -1 已用
// 或作废；assigned 记发放过期时间（24 小时，同正常码）。
// 节流（30 万条单 key 约 4.5MB，每次抽发/claim 全量读+全量写
// 必爆存储额度）：分片存 preset:meta + preset:shard:<n>（每片
// 约 1000 条/15KB），ID 按 FNV 哈希定片，claim 只读一片、抽发
// 随机试片只写中片。无 meta 时回落旧单 key preset:pool（3000
// 条存量口径不变，迁移后旧 key 只作备份不再读）。
// ---------------------------------------------------------------------------

export function presetShardOf(id, shards) {
  let h = 0x811c9dc5;
  for (let i = 0; i < id.length; i++) {
    h ^= id.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h % shards;
}

let presetMetaCache = { at: 0, meta: null };
async function presetMeta(env) {
  // 只缓存正结果节流；无 meta 不缓存，迁移写入后立即生效。
  if (presetMetaCache.meta && Date.now() - presetMetaCache.at < 60000) {
    return presetMetaCache.meta;
  }
  let meta = null;
  try {
    const raw = await safeGet(env, 'preset:meta');
    if (raw) {
      const m = JSON.parse(raw);
      if (m && Number(m.shards) > 0) meta = m;
    }
  } catch (_) { meta = null; }
  presetMetaCache = { at: Date.now(), meta };
  return meta;
}

async function presetShard(env, idx) {
  let raw;
  try { raw = await safeGet(env, `preset:shard:${idx}`); }
  catch (_) { return null; }
  if (!raw) return null;
  try {
    const shard = JSON.parse(raw);
    if (!shard || typeof shard.ids !== 'object' || !shard.ids) return null;
    return shard;
  } catch (_) { return null; }
}

async function presetPool(env) {
  // 池只是预设通道、不是核心注册路：读不到按无池处理（发码
  // 回落随机生成、claim 回 invalid_reg 明示重领），绝不把可选
  // 通道的存储故障放大成全线额度满（2026-12-13 Blob 定根）。
  let raw;
  try { raw = await safeGet(env, 'preset:pool'); }
  catch (_) { return null; }
  if (!raw) return null;
  try {
    const pool = JSON.parse(raw);
    if (!pool || typeof pool.ids !== 'object' || !pool.ids) return null;
    return pool;
  } catch (_) { return null; }
}

function randomBelow(n) {
  const buf = new Uint32Array(1);
  crypto.getRandomValues(buf);
  return buf[0] % n;
}

// 随机抽一个未用预设 ID 发给 tgId；无池/池空/池过期回 null 走原路。
export async function drawPresetId(env, tgId, oldId, now) {
  // 三路鉴权单抽口径：Vercel 主路抽池，CF 兜底设 PRESET_DRAW=0
  // 不抽（两边各存一份池、都抽会同 ID 双发两人）。
  if (env.PRESET_DRAW === '0') return null;
  const meta = await presetMeta(env);
  if (meta) {
    if (meta.exp && meta.exp < now()) return null;
    const shards = Number(meta.shards);
    const tried = new Set();
    // 随机试片至多 12 片节流；30 万池未用率极高，首片即中。
    for (let attempt = 0; attempt < Math.min(shards, 12); attempt++) {
      const idx = randomBelow(shards);
      if (tried.has(idx)) continue;
      tried.add(idx);
      const shard = await presetShard(env, idx);
      if (!shard) continue;
      const free = Object.keys(shard.ids).filter((id) => shard.ids[id] === 0);
      if (!free.length) continue;
      const regId = free[randomBelow(free.length)];
      shard.ids[regId] = tgId;
      shard.assigned = shard.assigned || {};
      shard.assigned[regId] = now() + REG_TTL_SECONDS;
      if (oldId && oldId !== regId) {
        const oldIdx = presetShardOf(oldId, shards);
        if (oldIdx === idx) {
          if (shard.ids[oldId] === tgId) {
            shard.ids[oldId] = -1;
            delete shard.assigned[oldId];
          }
        } else {
          const oldShard = await presetShard(env, oldIdx);
          if (oldShard && oldShard.ids[oldId] === tgId) {
            oldShard.ids[oldId] = -1;
            if (oldShard.assigned) delete oldShard.assigned[oldId];
            await safePut(env, `preset:shard:${oldIdx}`,
              JSON.stringify(oldShard));
          }
        }
      }
      // 分片写失败不能把抽中的 ID 发出去（claim 时没记账必拒），
      // 回落随机发码；存储故障不挡核心注册路。
      if (!await safePut(env, `preset:shard:${idx}`,
        JSON.stringify(shard))) return null;
      return regId;
    }
    return null;
  }
  const pool = await presetPool(env);
  if (!pool || (pool.exp && pool.exp < now())) return null;
  const free = Object.keys(pool.ids).filter((id) => pool.ids[id] === 0);
  if (!free.length) return null;
  const regId = free[randomBelow(free.length)];
  pool.ids[regId] = tgId;
  pool.assigned = pool.assigned || {};
  pool.assigned[regId] = now() + REG_TTL_SECONDS;
  if (oldId && pool.ids[oldId] === tgId) {
    pool.ids[oldId] = -1;
    delete pool.assigned[oldId];
  }
  if (!await safePut(env, 'preset:pool', JSON.stringify(pool))) return null;
  return regId;
}

// 返回 null=不是预设 ID（走原 invalid 口径）；否则 {ok,tgId} / {error}
async function claimPreset(env, deviceId, regId, deviceName, now, fetchImpl) {
  const meta = await presetMeta(env);
  let holder = null; // {ids, assigned, save()}
  if (meta) {
    if (meta.exp && meta.exp < now()) return null;
    const idx = presetShardOf(regId, Number(meta.shards));
    const shard = await presetShard(env, idx);
    if (!shard || !(regId in shard.ids)) return null;
    holder = {
      ids: shard.ids, assigned: shard.assigned,
      save: async () => {
        if (shard.assigned) delete shard.assigned[regId];
        await safePut(env, `preset:shard:${idx}`, JSON.stringify(shard));
      },
    };
  } else {
    const pool = await presetPool(env);
    if (!pool || !(regId in pool.ids)) return null;
    holder = {
      ids: pool.ids, assigned: pool.assigned,
      save: async () => {
        if (pool.assigned) delete pool.assigned[regId];
        await safePut(env, 'preset:pool', JSON.stringify(pool));
      },
    };
  }
  const v = holder.ids[regId];
  if (v === -1) return { error: 'used_reg' };
  if (v === 0) return { error: 'invalid_reg' }; // 未发放不可抢填
  const tgId = v;
  if ((holder.assigned?.[regId] ?? 0) < now()) return { error: 'expired_reg' };
  const member = await checkMember(env, tgId, fetchImpl);
  if (!member.ok) return { error: 'lookup_failed' };
  if (!member.inGroup) return { error: 'not_member', tg_id: tgId };
  await safePut(env, `regdone:${regId}`,
    JSON.stringify({ device_id: deviceId, tg_id: tgId }),
    { expirationTtl: REG_KV_TTL_SECONDS });
  const wrote = await bindDevice(env, deviceId, tgId, now, deviceName);
  if (!wrote) return { error: 'quota_exceeded' };
  holder.ids[regId] = -1;
  await holder.save();
  await safeDelete(env, `regof:${tgId}`);
  return { ok: true, tgId };
}

// ---------------------------------------------------------------------------
// Mini App initData 验签（Telegram 官方算法，BOT_TOKEN 只在 secret）
// ---------------------------------------------------------------------------

async function hmacSha256(keyBytes, text) {
  const key = await crypto.subtle.importKey(
    'raw',
    keyBytes,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sig = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(text));
  return new Uint8Array(sig);
}

function hex(bytes) {
  return [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/// 验 initData：secret = HMAC("WebAppData", BOT_TOKEN)，
/// hash = HMAC(secret, 排序后的 k=v\n 串)。通过回 user 对象，
/// 伪造/过期回 null。
/// 2026-12-13 深定根：新版客户端 initData 带 Ed25519 `signature`
/// 字段，官方 data-check-string 须同时排除 hash 与 signature；
/// 此前只排 hash，带 signature 的客户端验签恒失败、面板恒显
/// 「没拿到 TG 身份」（initData 明明有）。一并回细分原因供面板
/// 诊断显因（empty/no_hash/bad_signature/expired/no_user），
/// 分清「真没带身份」与「带了但验不过」。
export async function verifyInitDataDetailed(initData, botToken, nowSeconds) {
  if (typeof initData !== 'string' || !initData) {
    return { user: null, reason: 'empty' };
  }
  // 2026-12-13 bad_signature 定根：官方算法自构造 initData 线上实测
  // 验通（排除 signature），用户真机 hash 来源 initData 长度 544 却
  // bad_signature——个别客户端 hash 里 tgWebAppData 多一层编码，
  // 前端解一层后仍是 %3D/%26 形态，或旧客户端 hash 把 signature
  // 计入 data-check-string。服务端多路兜底：原文/再解一层 ×
  // 排除/计入 signature，任一验通即认；伪造仍全路拒。
  const candidates = [initData];
  try {
    const decoded = decodeURIComponent(initData);
    if (decoded !== initData) candidates.push(decoded);
  } catch (_) { /* 非法编码只走原文 */ }
  let sawHash = false;
  for (const candidate of candidates) {
    const params = new URLSearchParams(candidate);
    const hash = params.get('hash');
    if (!hash) continue;
    sawHash = true;
    for (const excludeSignature of [true, false]) {
      const pairs = [];
      for (const [k, v] of params.entries()) {
        if (k === 'hash') continue;
        if (excludeSignature && k === 'signature') continue;
        pairs.push(`${k}=${v}`);
      }
      pairs.sort();
      const secret = await hmacSha256(
        new TextEncoder().encode('WebAppData'),
        botToken,
      );
      const expected = hex(await hmacSha256(secret, pairs.join('\n')));
      if (expected !== hash.toLowerCase()) continue;
      const authDate = Number(params.get('auth_date') ?? 0);
      if (!authDate || nowSeconds - authDate > INITDATA_MAX_AGE_SECONDS) {
        return { user: null, reason: 'expired' };
      }
      try {
        const user = JSON.parse(params.get('user') ?? 'null');
        if (!user || typeof user.id !== 'number') {
          return { user: null, reason: 'no_user' };
        }
        return { user, reason: null };
      } catch (_) {
        return { user: null, reason: 'no_user' };
      }
    }
  }
  return { user: null, reason: sawHash ? 'bad_signature' : 'no_hash' };
}

export async function verifyInitData(initData, botToken, nowSeconds) {
  return (await verifyInitDataDetailed(initData, botToken, nowSeconds)).user;
}

// ---------------------------------------------------------------------------
// 最新 Release（动态读 GitHub，KV 缓存防限流，不写死版本）
// 以后每版发布面板自动最新，用户在面板软件下载页签找下载。
// ---------------------------------------------------------------------------

export function releaseNotesExcerpt(body) {
  if (typeof body !== 'string') return '';
  const lines = body.split(/\r?\n/)
    .map((l) => l.replace(/^#+\s*/, '').replace(/^[-*]\s*/, '')
      .replace(/\*\*/g, '').trim())
    .filter((l) => l && !/^https?:\/\//.test(l));
  return lines.slice(0, 6).join('\n').slice(0, 600);
}

/// 壳更新提示用的最新版摘要（/check、claim 回执带 latest）：
/// 壳拿 tag 与本机版本比，有新版在鉴权页/签到页显「提示更新
/// 软件」入口（2026-12-14 用户令）。拉不到回 null，壳不显不锁。
function latestSummary(release) {
  if (!release?.tag) return null;
  return {
    tag: release.tag,
    page_url: release.page_url,
    apk_url: release.apk?.url ?? null,
    published_at: release.published_at ?? null,
  };
}

/// 发新版自动群通知（2026-12-14 用户令「每次发新版本机器人群里
/// 发通知」）：面板打开/软件 /check/机器人下载命令时顺带查最新
/// Release（10 分钟缓存），tag 与已通知标记不同才发；先落标记
/// 再发，标记写失败（额度满）就不发——宁可下次补发，不许同一
/// 版在群里刷屏。文案明示老版本装最新版、面板自动注册（群里
/// 鉴权进不去的是旧版本用户，截图还写频道鉴权，不查服务端）。
async function maybeNotifyRelease(env, fetchImpl, now, release) {
  try {
    if (!release?.tag) return false;
    const chatId = await groupChatId(env);
    if (!chatId) return false;
    if (notifiedMemCache.get(env.TG_AUTH) === release.tag) return false;
    const raw = await safeGet(env, 'notified:release');
    let notifiedTag = null;
    try { notifiedTag = raw ? JSON.parse(raw).tag : null; } catch (_) {}
    if (notifiedTag === release.tag) {
      notifiedMemCache.set(env.TG_AUTH, release.tag);
      return false;
    }
    const marked = await safePut(env, 'notified:release',
      JSON.stringify({ tag: release.tag, at: now() }));
    if (!marked) return false;
    notifiedMemCache.set(env.TG_AUTH, release.tag);
    const lines = [
      `📦 万源同观新版本 ${release.tag} 已发布`,
    ];
    if (release.notes) lines.push('', '更新要点：', release.notes);
    lines.push('',
      '老版本鉴权进不去的：装最新版后打开机器人面板自动注册，' +
      '不用再输旧注册 ID；已绑定的覆盖安装即可，数据不丢。',
      '点下面「打开面板下载」进软件下载页签，或直接下载安装包。');
    const rows = [[
      { text: '打开面板下载', url: `https://t.me/${botUsernameOf(env)}?start=panel` },
    ]];
    if (release.apk?.url) {
      rows[0].push({ text: '直接下载安装包', url: release.apk.url });
    }
    rows.push([{ text: '打开发布页', url: release.page_url }]);
    await tgApi(env, 'sendMessage', {
      chat_id: chatId,
      text: lines.join('\n'),
      reply_markup: { inline_keyboard: rows },
    }, fetchImpl);
    return true;
  } catch (_) {
    return false;
  }
}

/// 面板访问计数+首次开户（面板改版个人中心）：每人每天只记
/// 一次（visits.ids 今日名单判重），新访客才写一次 visits；
/// 首次打开面板落 profile 一次。写失败不挡面板（计数显旧值）。
async function panelVisitStats(env, tgId, now) {
  const today = checkinDay(now());
  let visits = { day: today, today: 0, total: 0, ids: [] };
  const raw = await safeGet(env, 'visits');
  if (raw) {
    try {
      const rec = JSON.parse(raw);
      if (rec && typeof rec.total === 'number') visits = rec;
    } catch (_) {}
  }
  if (visits.day !== today) {
    visits = { day: today, today: 0, total: visits.total || 0, ids: [] };
  }
  const id = String(tgId);
  if (!visits.ids.includes(id)) {
    visits.ids.push(id);
    if (visits.ids.length > 5000) visits.ids = visits.ids.slice(-5000);
    visits.today += 1;
    visits.total += 1;
    await safePut(env, 'visits', JSON.stringify(visits));
  }
  let firstAt = null;
  const profRaw = await safeGet(env, `profile:${tgId}`);
  if (profRaw) {
    try { firstAt = JSON.parse(profRaw).first_at ?? null; } catch (_) {}
  }
  if (!firstAt) {
    firstAt = now();
    await safePut(env, `profile:${tgId}`,
      JSON.stringify({ first_at: firstAt }));
  }
  return { today: visits.today, total: visits.total, first_at: firstAt };
}

export async function latestRelease(env, fetchImpl, now) {
  const repo = env.RELEASE_REPO || DEFAULT_RELEASE_REPO;
  const fallback = {
    repo,
    tag: null,
    name: null,
    published_at: null,
    page_url: `https://github.com/${repo}/releases/latest`,
    apk: null,
    sha256: null,
    sha256_url: null,
    dynamic: false,
  };
  const mem = releaseMemCache.get(env.TG_AUTH);
  if (mem && now() - mem.at < RELEASE_CACHE_SECONDS) return mem.data;
  let stale = mem?.data ?? null;
  const cached = await safeGet(env, 'cache:release');
  if (cached) {
    try {
      const rec = JSON.parse(cached);
      if (rec.data && rec.data.tag) stale = rec.data;
      if (now() - rec.at < RELEASE_CACHE_SECONDS) {
        releaseMemCache.set(env.TG_AUTH, rec);
        return rec.data;
      }
    } catch (_) {
      // 缓存坏了就现拉。
    }
  }
  try {
    const res = await fetchImpl(
      `https://api.github.com/repos/${repo}/releases/latest`,
      {
        headers: {
          'user-agent': 'hongmeng-tg-auth-worker',
          accept: 'application/vnd.github+json',
        },
      },
    );
    if (res.status !== 200) return stale ?? fallback; // GitHub 限流/抽风先显旧缓存，不显读取失败
    const rel = await res.json();
    const assets = Array.isArray(rel.assets) ? rel.assets : [];
    const apk = assets.find((a) => /\.apk$/i.test(a.name ?? ''));
    const shaAsset = assets.find((a) => /\.sha256$/i.test(a.name ?? ''));
    const data = {
      repo,
      tag: rel.tag_name ?? null,
      name: rel.name ?? null,
      published_at: rel.published_at ?? null,
      page_url: rel.html_url ?? fallback.page_url,
      apk: apk
        ? {
            name: apk.name,
            url: apk.browser_download_url,
            size: apk.size ?? null,
          }
        : null,
      // GitHub 资产 digest（sha256:…）与 .sha256 附件二选一同显。
      sha256:
        typeof apk?.digest === 'string' && apk.digest.startsWith('sha256:')
          ? apk.digest.slice('sha256:'.length)
          : null,
      sha256_url: shaAsset?.browser_download_url ?? null,
      // 更新要点摘录（发版群通知+面板下载页用）：发布说明前几行，
      // 去 markdown 标记截断，不编造。
      notes: releaseNotesExcerpt(rel.body),
      dynamic: true,
    };
    releaseMemCache.set(env.TG_AUTH, { at: now(), data });
    // KV 缓存写失败（写额度满）不抛错：内存缓存+旧缓存够用。
    try {
      await env.TG_AUTH.put(
        'cache:release',
        JSON.stringify({ at: now(), data }),
        { expirationTtl: 86400 },
      );
    } catch (_) {}
    return data;
  } catch (_) {
    return stale ?? fallback;
  }
}

// 站点大厅口径：env.SITES_JSON 可覆盖（[{name,desc,url?}]），
// 未配时给壳内分区清单（不编造站址），接口状态/线路测速面板实测。
function siteHall(env) {
  if (env.SITES_JSON) {
    try {
      const parsed = JSON.parse(env.SITES_JSON);
      if (Array.isArray(parsed)) return parsed;
    } catch (_) {
      // 配置坏了退回默认清单。
    }
  }
  return [
    { name: '影视区', desc: '内置影视站点，验证通过后在软件内打开' },
    { name: '短剧区', desc: '短剧与成人短剧档' },
    { name: '直播区', desc: '直播源安装后在软件内观看' },
    { name: '演员库', desc: '导入数据库后解锁女优库与影片榜' },
    { name: '插件市场', desc: '站点合集与插件在软件市场内安装' },
  ];
}

// ---------------------------------------------------------------------------
// 机器人按钮面板
// ---------------------------------------------------------------------------


// ---------------------------------------------------------------------------
// 反馈/bug 收集（2026-12-14 用户令「让段德接收反馈问题 给你 你收集
// bug 来改善」）：共用代码，/bot 与 /bot2（段德，接线即生效）同路；
// 群外不回口径不变，只认鸿蒙群成员。反馈落 feedback:log（最近 200
// 条），管理员（用户本人）/bugs 拉可读清单，主代理照清单派工改善；
// 每条新反馈同时私发管理员一份（管理员没跟该机器人私聊过则发不到，
// 清单仍在存储里不丢）。
// ---------------------------------------------------------------------------

const FEEDBACK_ADMIN_ID = '8670231448';
const FEEDBACK_DAILY_LIMIT = 5;
const FEEDBACK_LOG_CAP = 200;
const FEEDBACK_PENDING_SECONDS = 10 * 60;

function feedbackVersionOf(text, given) {
  const g = String(given ?? '').trim().slice(0, 32);
  if (g) return g;
  const m = String(text ?? '').match(/(?:v?20\d{2}\.)?12\.\d{2,3}/);
  return m ? m[0] : '';
}

async function feedbackLog(env) {
  const raw = await safeGet(env, 'feedback:log');
  try {
    const items = raw ? JSON.parse(raw).items : [];
    return Array.isArray(items) ? items : [];
  } catch (_) { return []; }
}

/// 收一条反馈：查在群（群外静默不收）+ 每人每天限 5 条防刷。
/// 返回 {ok} / {error:'not_member'|'lookup_failed'|'rate_limited'|'empty'|'quota_exceeded'}
async function submitFeedback(env, fetchImpl, now, user,
  { text = '', photoFileId = '', version = '', source = 'bot' } = {}) {
  const clean = String(text ?? '').trim().slice(0, 2000);
  if (!clean && !photoFileId) return { error: 'empty' };
  const member = await checkMember(env, user.id, fetchImpl,
    { cachePositive: true });
  if (!member.ok) return { error: 'lookup_failed' };
  if (!member.inGroup) return { error: 'not_member' };
  const day = checkinDay(now());
  const rateKey = `feedback:rate:${user.id}:${day}`;
  const used = Number(await safeGet(env, rateKey)) || 0;
  if (used >= FEEDBACK_DAILY_LIMIT) return { error: 'rate_limited' };
  const bound = await boundRecord(env, user.id);
  const item = {
    id: `${now()}-${user.id}`,
    tg_id: String(user.id),
    name: [user.first_name, user.last_name].filter(Boolean).join(' ')
      .slice(0, 64),
    username: String(user.username ?? '').slice(0, 64),
    text: clean,
    photo_file_id: photoFileId || '',
    version: feedbackVersionOf(clean, version),
    device: bound?.device_name || '',
    source,
    at: now(),
  };
  const items = await feedbackLog(env);
  items.push(item);
  const kept = items.slice(-FEEDBACK_LOG_CAP);
  if (!await safePut(env, 'feedback:log', JSON.stringify({ items: kept }))) {
    return { error: 'quota_exceeded' };
  }
  await safePut(env, rateKey, String(used + 1),
    { expirationTtl: 2 * 24 * 3600 });
  // 私发管理员一份（收集出口）：发不到不影响已落存储。
  if (String(user.id) !== FEEDBACK_ADMIN_ID) {
    try {
      await tgApi(env, 'sendMessage', {
        chat_id: FEEDBACK_ADMIN_ID,
        text: '🐞 新反馈\n' + feedbackLine(item),
      }, fetchImpl);
    } catch (_) {}
  }
  return { ok: true, item, left: FEEDBACK_DAILY_LIMIT - used - 1 };
}

/// 清单一行（管理员 /bugs 与私发通知同格式，主代理照此派工）。
function feedbackLine(item) {
  const when = new Date((item.at ?? 0) * 1000).toISOString()
    .slice(0, 16).replace('T', ' ');
  const who = item.username ? `@${item.username}` : (item.name || '-');
  const bits = [`[${when} UTC] ${who} (TG ${item.tg_id})`];
  if (item.version) bits.push(`版本 ${item.version}`);
  if (item.device) bits.push(`设备 ${item.device}`);
  bits.push(`来源 ${item.source || 'bot'}`);
  let line = bits.join(' · ') + '\n' + (item.text || '（只有截图）');
  if (item.photo_file_id) line += `\n截图 file_id: ${item.photo_file_id}`;
  return line;
}

async function feedbackListText(env, limit = 20) {
  const items = await feedbackLog(env);
  if (!items.length) return '反馈清单：暂无反馈。';
  const shown = items.slice(-Math.max(1, Math.min(limit, 50))).reverse();
  return `反馈清单（共 ${items.length} 条，显示最近 ${shown.length} 条）：\n\n` +
    shown.map((it, i) => `${i + 1}. ${feedbackLine(it)}`).join('\n\n');
}

const FEEDBACK_PROMPT =
  '把问题发给我就行：文字说明 + 截图都可以，写上软件版本号更好定位' +
  '（如 12.122）。\n例如：/feedback 直播页黄按钮字体看不见，12.121\n' +
  '也可以直接发下一条消息（10 分钟内），我按反馈收。每天最多 5 条。';

async function feedbackReply(env, fetchImpl, now, user, chatId, payload) {
  const r = await submitFeedback(env, fetchImpl, now, user, payload);
  if (r.error === 'not_member' || r.error === 'lookup_failed') return false;
  const text = r.ok
    ? `✅ 反馈收到了，谢谢！已记入 bug 清单排队改善（今天还能再发 ${r.left} 条）。`
    : r.error === 'rate_limited'
      ? `今天反馈已达 ${FEEDBACK_DAILY_LIMIT} 条上限，明天再发，谢谢。`
      : r.error === 'quota_exceeded'
        ? '服务器今日额度满了，明早 8 点恢复后再发反馈。'
        : FEEDBACK_PROMPT;
  await tgApi(env, 'sendMessage', { chat_id: chatId, text }, fetchImpl);
  return true;
}

function panelKeyboard(env) {
  const panelUrl = panelUrlOf(env);
  const rows = [
    [
      { text: '直接注册', callback_data: 'reg' },
      { text: '📅 签到保活', callback_data: 'checkin' },
    ],
    [
      { text: '查绑定状态', callback_data: 'status' },
      { text: '🐞 反馈问题', callback_data: 'feedback' },
    ],
    [{ text: '打开万源同观面板', web_app: { url: panelUrl } }],
    [{ text: '使用说明', callback_data: 'help' }],
  ];
  rows[3].push({ text: '进鸿蒙群', url: env.CHANNEL_URL || DEFAULT_GROUP_URL });
  return { inline_keyboard: rows };
}

/// 群里菜单键盘：web_app 按钮 Telegram 只让私聊发，群里「打开
/// 面板」走 t.me 深链进私聊再点 web_app 按钮（带身份）。
function groupKeyboard(env) {
  return { inline_keyboard: [
    [
      { text: '打开面板', url: `https://t.me/${botUsernameOf(env)}?start=panel` },
      { text: '直接注册', callback_data: 'reg' },
    ],
    [
      { text: '📅 签到保活', callback_data: 'checkin' },
      { text: '软件下载', callback_data: 'download' },
    ],
    [
      { text: '🐞 反馈问题', callback_data: 'feedback' },
      { text: '使用说明', callback_data: 'help' },
    ],
  ] };
}

const MENU_TEXT =
  '万源同观 · 鸿蒙群菜单\n' +
  '点「打开面板」自动注册/签到/下载最新版；' +
  '点「直接注册」注册 ID 私发本人；每天签到保活鉴权 ID，' +
  '没签到软件提示去群里签到。\n' +
  '老版本鉴权进不去的装最新版，面板自动注册。\n' +
  '有问题发 /feedback 加说明（可带截图），@wodepachon_bot 收进 bug 清单改善。';

const HELP_TEXT =
  '使用说明：\n' +
  '1. 在鸿蒙群内即可，无需关注频道；\n' +
  '2. 点「直接注册」，在鸿蒙群内直接发一串一次性注册 ID（24 小时有效），不在群不发码、先点「进鸿蒙群」；\n' +
  '3. 回软件「TG 鉴权」页把注册 ID 填好点验证；\n' +
  '4. 验证通过正常使用；没验证软件 2 分钟后自动退出。\n' +
  '5. 每天打开面板点「签到保活」签到：没签到软件会提示去群里签到，签完才能进界面，签到完成战绩卡发群里。\n' +
  '6. 有问题发 /feedback 加文字说明（可发截图、写版本号），收进 bug 清单排队改善；面板个人中心也能反馈。\n' +
  '面板里还能看绑定状态、站点大厅和最新版软件下载。';

async function botReply(env, fetchImpl, chatId, text, withPanel = true) {
  const payload = { chat_id: chatId, text };
  if (withPanel) payload.reply_markup = panelKeyboard(env);
  return tgApi(env, 'sendMessage', payload, fetchImpl);
}

/// 2026-12-13 用户令「群里进新人机器人要发注册邀请」：鸿蒙群进
/// 新人（chat_member 进群事件或群消息 new_chat_members，两路都
/// 可能到）机器人自动在群里 @新人 发注册邀请，点「直接注册」
/// 注册 ID 私发本人。同一新人 7 天内只发一次防双事件重复刷屏，
/// 退群清记录重进再发；机器人账号不发。
async function sendWelcomeInvite(env, fetchImpl, now, chatId, users) {
  const fresh = [];
  const seen = new Set();
  for (const u of users ?? []) {
    if (!u?.id || u.is_bot || seen.has(String(u.id))) continue;
    seen.add(String(u.id));
    const last = Number(await safeGet(env, `welcome:${u.id}`)) || 0;
    if (now() - last < 7 * 24 * 3600) continue;
    fresh.push(u);
  }
  if (!fresh.length) return false;
  for (const u of fresh) await safePut(env, `welcome:${u.id}`, String(now()));
  const esc = (s) => String(s ?? '').replace(/&/g, '&amp;')
    .replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const mentions = fresh.map((u) =>
    `<a href="tg://user?id=${u.id}">${esc(u.first_name || '新朋友')}</a>`)
    .join(' ');
  await tgApi(env, 'sendMessage', {
    chat_id: chatId,
    parse_mode: 'HTML',
    text: `欢迎 ${mentions} 加入鸿蒙群！\n` +
      '注册邀请：点下面「直接注册」，注册 ID 会私发给你' +
      '（24 小时内有效、一个 TG 号只领一个），回软件「TG 鉴权」页填好验证即可。\n' +
      '也可以点「打开面板」自动检测注册。退群鉴权立即失效。',
    reply_markup: { inline_keyboard: [[
      { text: '直接注册', callback_data: 'reg' },
      { text: '打开面板', url: `https://t.me/${botUsernameOf(env)}?start=panel` },
    ]] },
  }, fetchImpl);
  return true;
}

/// 备选注册路（2026-12-13 用户新号面板恒没身份）：不依赖 Mini App
/// initData，机器人私聊直接查鸿蒙群成员发注册 ID。/start、/start
/// panel、/start dev_、私聊任意消息、群里点「直接注册」全走这里，
/// 面板只作展示/下载。未过期码复用同一串省 KV 写；额度满明示
/// 明早 8 点恢复，不再静默/假装忙。
async function directRegReply(env, fetchImpl, now, tgId,
  { rebind = false, member = null } = {}) {
  let issued;
  try {
    issued = await issueRegId(env, tgId, fetchImpl, now,
      { rebind, reuse: !rebind, member });
  } catch (_) {
    return {
      kind: 'quota',
      text: '服务器今日注册额度满了，明早 8 点恢复后再发 /start 领取。\n' +
        '已绑定的设备不受影响，照常使用。',
    };
  }
  if (issued.error === 'already_bound') {
    const bound = await boundRecord(env, tgId);
    const dev = bound?.device_name || '已绑定设备';
    return {
      kind: 'already_bound',
      text: `你已经绑定了（${dev}），注册是一次性的，不用重复注册。\n` +
        '换手机/重装要换设备重新绑定：点下面确认后发新注册 ID，' +
        '同时旧设备绑定作废、旧凭证不能再续期。',
      reply_markup: { inline_keyboard: [[
        { text: '换设备重新绑定', callback_data: 'reg_confirm' },
        { text: '不用了', callback_data: 'reg_cancel' },
      ]] },
    };
  }
  if (issued.error === 'not_member') {
    return {
      kind: 'not_member',
      text: '你还不在鸿蒙群里，先点「进鸿蒙群」进群，再发 /start 直接领取注册 ID（无需关注频道）。',
    };
  }
  if (issued.error) {
    return { kind: 'lookup_failed', text: '暂时查不到鸿蒙群状态，稍后再发 /start 试。' };
  }
  const mins = Math.max(1, Math.ceil((issued.expiresIn ?? REG_TTL_SECONDS) / 60));
  return {
    kind: 'issued',
    regId: issued.regId,
    text: `你的注册 ID：${issued.regId}\n` +
      `${Math.round(mins/60)} 小时内有效、只能用一次，一个 TG 号只领一个，换 ID 旧的报废。回软件「TG 鉴权」页填好点验证。` +
      (issued.rebound ? '\n旧设备绑定已作废。' : ''),
  };
}

async function handleBotAction(env, fetchImpl, now, action, tgId, chatId, user = null) {
  // 2026-12-13 用户令「不在鸿蒙群里通过搜索联系方式和机器人发注册
  // 一律不回信息」：机器人只回确认在鸿蒙群内的人。群外私聊/搜索
  // 联系/点旧按钮一律静默（不发邀请链接、不提示进群、不回任何
  // 信息）；查不到在群状态同样不回，稍后再发。返回是否回了话，
  // callback 据此决定要不要 answerCallbackQuery。
  const member = await checkMember(env, tgId, fetchImpl,
    { cachePositive: true });
  if (!member.ok || !member.inGroup) return false;
  // 群里点按钮：注册 ID 等个人信息一律私发本人，绝不发群里防抢用；
  // 群里只回一句去私聊看的提示（不带码）。
  const originChat = chatId;
  const fromGroup = String(chatId) !== String(tgId);
  if (fromGroup) chatId = tgId;
  if (action === 'reg' || action === 'reg_confirm') {
    const reply = await directRegReply(env, fetchImpl, now, tgId,
      { rebind: action === 'reg_confirm', member });
    if (reply.kind === 'already_bound') {
      // 一次性注册：已绑定不常驻发码，换设备须二次确认。
      await tgApi(env, 'sendMessage', {
        chat_id: chatId,
        text: reply.text,
        reply_markup: reply.reply_markup,
      }, fetchImpl);
    } else {
      const sent = await botReply(env, fetchImpl, chatId, reply.text);
      if (fromGroup) {
        await tgApi(env, 'sendMessage', {
          chat_id: originChat,
          text: sent?.ok
            ? `注册 ID 已私发给你，打开与 @${botUsernameOf(env)} 的私聊查看（24 小时内有效）。`
            : `注册 ID 私发不到你：先私聊 @${botUsernameOf(env)} 点「开始」，再回群里点「直接注册」。`,
        }, fetchImpl);
      }
    }
    return true;
  }
  if (action === 'checkin') {
    // 群里点「直接签到」/私聊点「签到保活」：签到保活鉴权 ID，
    // 战绩卡发鸿蒙群显示（doCheckin 内发，重复签到不重发）；
    // 私聊回执本人，群里不再另发提示防刷屏。
    const card = await doCheckin(env, fetchImpl, now,
      user?.id ? user : { id: tgId }, { member });
    if (card.error) {
      await botReply(env, fetchImpl, chatId,
        card.error === 'quota_exceeded'
          ? '服务器今日额度满了，明早 8 点恢复后再签到（已绑定的不受影响）。'
          : '暂时查不到鸿蒙群状态，稍后再签到。');
      return true;
    }
    await botReply(env, fetchImpl, chatId,
      (card.already ? '今天已经签到过了，不用重复签。\n' : '签到成功，战绩卡已发到鸿蒙群。\n') +
      `🏅 等级：${card.level}（累计 ${card.points} 分）\n` +
      `🔥 连续签到：${card.streak} 天 · 今日 +${card.gained} 分\n` +
      `📆 累计签到：${card.total_days} 天` +
      (card.rank ? ` · 积分榜第 ${card.rank} 名` : '') + '\n' +
      '✅ 鉴权 ID 已保活，回软件即可进界面。');
    return true;
  }
  if (action === 'feedback') {
    // 点反馈按钮：记 pending，下一条私聊文字/截图按反馈收；
    // 群里点则私发提示（反馈内容不发群里）。
    await safePut(env, `feedback:pending:${tgId}`,
      JSON.stringify({ exp: now() + FEEDBACK_PENDING_SECONDS }),
      { expirationTtl: FEEDBACK_PENDING_SECONDS });
    await botReply(env, fetchImpl, chatId, FEEDBACK_PROMPT, false);
    if (fromGroup) {
      await tgApi(env, 'sendMessage', {
        chat_id: originChat,
        text: '反馈入口已私发给你，打开与机器人的私聊发问题（文字+截图都行）。',
      }, fetchImpl);
    }
    return true;
  }
  if (action === 'reg_cancel') {
    await botReply(env, fetchImpl, chatId, '好，保持现在的绑定不变。');
    return true;
  }
  if (action === 'status') {
    const boundRaw = await safeGet(env, `tg:${tgId}`);
    const lines = [
      `TG ID：${tgId}`,
      `鸿蒙群状态：${!member.ok ? '查不到' : member.inGroup ? '在鸿蒙群内' : '不在鸿蒙群内'}`,
      `绑定状态：${boundRaw ? '已绑定一台设备' : '还没绑定'}`,
    ];
    await botReply(env, fetchImpl, chatId, lines.join('\n'));
    return true;
  }
  if (action === 'help') {
    await botReply(env, fetchImpl, chatId, HELP_TEXT);
    return true;
  }
  if (action === 'mydev') {
    const boundRaw = await safeGet(env, `tg:${tgId}`);
    if (!boundRaw) {
      await botReply(env, fetchImpl, chatId,
        '我的设备：还没绑定。点「直接注册」拿到注册 ID，回软件填好验证即绑定本机。');
    } else {
      const rec = JSON.parse(boundRaw);
      const tail = String(rec.device_id ?? '').slice(-6);
      const fmt = (t) => t
        ? new Date(t * 1000).toISOString().slice(0, 16).replace('T', ' ')
        : '-';
      await botReply(env, fetchImpl, chatId,
        `我的设备：${rec.device_name || '已绑定设备'}（尾号 …${tail}）\n` +
        `绑定时间：${fmt(rec.bound_at)}（UTC）\n` +
        `最近验证：${fmt(rec.last_seen ?? rec.bound_at)}（UTC）\n` +
        '一号一设备：换手机走「换设备重新绑定」，旧设备凭证作废。');
    }
    return true;
  }
  if (action === 'download') {
    const rel = await latestRelease(env, fetchImpl, now);
    await maybeNotifyRelease(env, fetchImpl, now, rel);
    const lines = ['软件下载（最新版，面板里也能找）：'];
    if (rel.tag) lines.push(`版本：${rel.tag}`);
    if (rel.apk) lines.push(`安装包：${rel.apk.url}`);
    if (rel.sha256) lines.push(`SHA-256：${rel.sha256}`);
    lines.push(`发布页：${rel.page_url}`);
    await botReply(env, fetchImpl, chatId, lines.join('\n'));
    return true;
  }
  if (action === 'menu') {
    await botReply(env, fetchImpl, chatId, MENU_TEXT);
    return true;
  }
  if (action === 'panel') {
    await botReply(env, fetchImpl, chatId,
      '点下面「打开万源同观面板」进面板：订阅中心 / 站点大厅 / 软件下载 / 个人中心。');
    return true;
  }
  if (action === 'channel') {
    await botReply(env, fetchImpl, chatId,
      '鸿蒙群鉴权：在鸿蒙群内即可，无需关注频道；不在群点「进鸿蒙群」，再回来点「直接注册」。');
    return true;
  }
  // /start 与面板入口：欢迎语 + 按钮面板。
  await botReply(env, fetchImpl, chatId,
    '欢迎使用鸿蒙视界鉴权机器人（鸿蒙群鉴权）。\n' +
    '点「直接注册」：在鸿蒙群内直接发注册 ID，回软件填好验证即可；不在群先点「进鸿蒙群」；' +
    '点「打开万源同观面板」看绑定状态、站点大厅和最新版下载。');
  return true;
}

// 额度满/存储异常兜底：KV 写超免费额度时 put 抛错，此前整接口
// 500，壳重试+Telegram webhook 重投把请求/KV 读越打越多。
// 改回 200 明示 quota_exceeded 止重试风暴；webhook 回 ok 止重投。
// 鉴权不放行：失败仍是失败，只是不再用 500 制造风暴。
export async function handleRequest(request, env, deps = {}) {
  try {
    return await handleRequestInner(request, env, deps);
  } catch (_) {
    const url = new URL(request.url);
    if (url.pathname === '/bot' || url.pathname === '/bot2') return json({ ok: true });
    if (url.pathname === '/api/panel' || url.pathname === '/api/reg' ||
        url.pathname === '/api/checkin' || url.pathname === '/api/feedback') {
      return json({ ok: false, reason: 'quota_exceeded' });
    }
    return json({ in_group: false, reason: 'quota_exceeded' });
  }
}

async function handleRequestInner(request, env, deps = {}) {
  const fetchImpl = deps.fetch ?? fetch;
  const now = deps.now ?? (() => Math.floor(Date.now() / 1000));
  const url = new URL(request.url);
  // 后台延时任务通道（签到卡 60 秒自动删）：入口注入 deps.waitUntil
  // 后挂 env 透传到签到主路；没有也不挡功能，靠顺带清队列补删。
  if (deps.waitUntil || deps.delay) {
    env = { ...env, WAIT_UNTIL: deps.waitUntil ?? null,
      BG_DELAY: deps.delay ?? null };
  }

  // 2026-12-13 迁 Vercel：CF 令牌无 DNS 权限改不了 tgauth 解析，
  // CF 版退为反向代理（只转发不写 KV，Workers 请求额度远未满），
  // 面板/注册/存储全在 Vercel；/internal/issue 签名端点不代理。
  if (env.PROXY_TO && url.pathname !== '/internal/issue') {
    const headers = new Headers(request.headers);
    headers.delete('host');
    const body = request.method === 'GET' || request.method === 'HEAD'
      ? undefined
      : await request.text();
    return fetchImpl(`${env.PROXY_TO}${url.pathname}${url.search}`, {
      method: request.method,
      headers,
      body: body || undefined,
    });
  }

  // 签到卡待删队列顺带清（节流 10 秒/isolate）：waitUntil 延时删
  // 被平台回收时，后续任意请求到点补删，卡不长期留在群里。
  await maybeSweepCheckinCardDeletes(env, fetchImpl, now);

  if (request.method === 'GET') {
    if (url.pathname === '/panel') {
      // 不缓存：旧页面残留曾致自动注册/身份逻辑不生效，用户关掉
      // 重开仍旧版。页面小、打开频次低，每次现拉换确定性。
      return new Response(PANEL_HTML, {
        headers: {
          'content-type': 'text/html; charset=utf-8',
          'cache-control': 'no-store',
        },
      });
    }
    if (url.pathname === '/api/ping') return json({ ok: true, ts: now() });
    if (url.pathname === '/api/latest') {
      // 壳鉴权页/签到页查新版（未绑定老版本也要能提示更新）：
      // 回最新版摘要，顺带触发发新版群通知（防重复）。
      const release = await latestRelease(env, fetchImpl, now);
      await maybeNotifyRelease(env, fetchImpl, now, release);
      return json({ ok: true, latest: latestSummary(release) });
    }
    return json({ ok: true, service: 'hongmeng-tg-auth' });
  }
  if (request.method === 'OPTIONS') return json({ ok: true });
  if (request.method !== 'POST') return json({ error: 'method' }, 405);

  let body = {};
  try {
    body = await request.json();
  } catch (_) {
    return json({ error: 'bad_json' }, 400);
  }

  // CF 侧内部签名端点（Vercel 版代理调用）：只签名不写 KV。
  // 群成员/绑定判定已在 Vercel 侧做完，这里只认 INTERNAL_SECRET。
  if (url.pathname === '/internal/issue') {
    if (!env.INTERNAL_SECRET ||
        request.headers.get('x-internal-secret') !== env.INTERNAL_SECRET) {
      return json({ error: 'forbidden' }, 403);
    }
    if (!validDeviceId(body.device_id) || !body.tg_id) {
      return json({ error: 'bad_request' }, 400);
    }
    // 防代理环：CF 侧永不再往外代理。
    const localEnv = { ...env, SIGN_PROXY_URL: undefined };
    return json(await issueUnlock(localEnv, body.device_id, body.tg_id, now, fetchImpl));
  }

  if (url.pathname === '/bind/claim') {
    if (!validDeviceId(body.device_id)) return json({ error: 'device_id' }, 400);
    const regId = normalizeRegId(body.reg_id);
    if (!/^[A-Z2-9]{10}$/.test(regId)) {
      return json({ in_group: false, reason: 'bad_format' });
    }
    const raw = await safeGet(env, `reg:${regId}`);
    if (!raw) {
      // 幂等回放：壳超时重试/响应丢失时码已被本机消费，
      // 同设备重复 claim 直接补发凭证，不再报无效（没反应根因）。
      const doneRaw = await safeGet(env, `regdone:${regId}`);
      if (doneRaw) {
        const done = JSON.parse(doneRaw);
        if (done.device_id === body.device_id) {
          const member = await checkMember(env, done.tg_id, fetchImpl);
          if (!member.ok) return json({ in_group: false, reason: 'lookup_failed' });
          if (!member.inGroup) {
            return json({ in_group: false, reason: 'not_member', tg_id: done.tg_id });
          }
          const wrote = await bindDevice(env, body.device_id, done.tg_id, now, body.device_name);
          if (!wrote) return json({ in_group: false, reason: 'quota_exceeded' });
          return json(await withCheckin(env,
            await issueUnlock(env, body.device_id, done.tg_id, now, fetchImpl),
            done.tg_id, now, fetchImpl));
        }
        return json({ in_group: false, reason: 'used_reg' });
      }
      // 预设 ID 池（频道公开先行通道）：命中即一次性绑设备发凭证。
      const preset = await claimPreset(
        env, body.device_id, regId, body.device_name, now, fetchImpl);
      if (preset?.ok) {
        return json(await withCheckin(env,
          await issueUnlock(env, body.device_id, preset.tgId, now, fetchImpl),
          preset.tgId, now, fetchImpl));
      }
      if (preset?.error) {
        return json({ in_group: false, reason: preset.error, tg_id: preset.tg_id });
      }
      return json({ in_group: false, reason: 'invalid_reg' });
    }
    const rec = JSON.parse(raw);
    if (rec.exp < now()) {
      await env.TG_AUTH.delete(`reg:${regId}`);
      return json({ in_group: false, reason: 'expired_reg' });
    }
    const member = await checkMember(env, rec.tg_id, fetchImpl);
    if (!member.ok) return json({ in_group: false, reason: 'lookup_failed' });
    if (!member.inGroup) {
      // 不消费注册 ID：进群后同一 ID 还能再填（24 小时内）。
      return json({ in_group: false, reason: 'not_member', tg_id: rec.tg_id });
    }
    // 一次性：成功才删，防重放；先落回执再删码，响应丢失可幂等补发。
    await safePut(env, `regdone:${regId}`,
      JSON.stringify({ device_id: body.device_id, tg_id: rec.tg_id }),
      { expirationTtl: REG_KV_TTL_SECONDS });
    const wrote = await bindDevice(env, body.device_id, rec.tg_id, now, body.device_name);
    if (!wrote) {
      // 设备绑定没写进去：码先不删（还能再用）。KV 写满才会走到这，
      // 明示 quota_exceeded（面板提示额度满、明早恢复），不伪装成普通忙。
      return json({ in_group: false, reason: 'quota_exceeded' });
    }
    await safeDelete(env, `reg:${regId}`);
    await safeDelete(env, `regof:${rec.tg_id}`);
    return json(await withCheckin(env,
      await issueUnlock(env, body.device_id, rec.tg_id, now, fetchImpl),
      rec.tg_id, now, fetchImpl));
  }

  if (url.pathname === '/check') {
    if (!validDeviceId(body.device_id)) return json({ error: 'device_id' }, 400);
    const raw = await safeGet(env, `device:${body.device_id}`);
    if (!raw) return json({ in_group: false, reason: 'unbound' });
    const rec = JSON.parse(raw);
    const tg_id = rec.tg_id;
    // 半写/换绑残留对账（12.118）：tg: 一条指向别的设备 = 已换绑，
    // 本机是残留旧记录，删掉回 unbound 不放行；tg: 缺失 = 半写，
    // 按 device: 一条补齐，面板与壳从此对得上不再重复弹窗。
    const tgBound = await boundRecord(env, tg_id);
    if (tgBound && tgBound.device_id !== body.device_id) {
      await safeDelete(env, `device:${body.device_id}`);
      return json({ in_group: false, reason: 'unbound' });
    }
    if (!tgBound) {
      await safePut(env, `tg:${tg_id}`, JSON.stringify({
        device_id: body.device_id,
        bound_at: rec.bound_at ?? now(),
        last_seen: now(),
        device_name: cleanDeviceName(body.device_name) || rec.device_name || '',
      }));
    }
    // 查群正缓存 30 秒挡重试风暴；退群主路 webhook 删绑定后
    // 本接口先回 unbound，缓存不放行已删绑定。
    const member = await checkMember(env, tg_id, fetchImpl,
      { cachePositive: true });
    if (!member.ok) return json({ in_group: false, reason: 'lookup_failed' });
    if (!member.inGroup) {
      await unbindTg(env, tg_id);
      return json({ in_group: false, reason: 'not_member', tg_id });
    }
    // 最近验证刷新节流（省 KV 写）：12 小时内不落盘，只写面板读的
    // tg 一条；设备名变了才顺带刷新。写失败（额度满）不锁人——
    // 已绑定且在群照常下发凭证，last_seen 旧一点不影响鉴权。
    try {
      const tgRec = await boundRecord(env, tg_id);
      const name = cleanDeviceName(body.device_name) ||
        tgRec?.device_name || rec.device_name || '';
      const lastSeen = tgRec?.last_seen ?? tgRec?.bound_at ?? rec.last_seen ?? 0;
      if (tgRec && (now() - lastSeen >= LAST_SEEN_WRITE_SECONDS ||
          name !== (tgRec.device_name || ''))) {
        await env.TG_AUTH.put(`tg:${tg_id}`, JSON.stringify({
          device_id: body.device_id,
          bound_at: tgRec.bound_at ?? rec.bound_at ?? now(),
          last_seen: now(),
          device_name: name,
        }));
      }
    } catch (_) {}
    return json(await withCheckin(env,
      await issueUnlock(env, body.device_id, tg_id, now, fetchImpl),
      tg_id, now, fetchImpl));
  }

  if (url.pathname === '/api/panel' || url.pathname === '/api/reg' ||
      url.pathname === '/api/checkin' || url.pathname === '/api/feedback') {
    // 双机器人验签：面板从哪个机器人打开就按哪个 token 签，
    // 旧/新 token 逐个试，任一验通即认（伪造全路拒）。
    let user = null;
    let idReason = 'empty';
    for (const token of botTokensOf(env)) {
      const r = await verifyInitDataDetailed(body.initData, token, now());
      if (r.user) { user = r.user; idReason = r.reason; break; }
      idReason = r.reason;
    }
    if (!user) {
      return json({ ok: false, error: 'bad_init_data', reason: idReason }, 403);
    }
    if (url.pathname === '/api/checkin') {
      // 面板签到保活：initData 验签（伪造拒）+ 实时查群，
      // 在群才签；签到完成战绩卡发鸿蒙群（doCheckin 内）。
      const card = await doCheckin(env, fetchImpl, now, user);
      if (card.error) return json({ ok: false, reason: card.error });
      const view = await checkinBoardView(env, user.id);
      return json({ ok: true, checkin: card, board: view.top });
    }
    if (url.pathname === '/api/feedback') {
      // 面板个人中心反馈：initData 验签 + 查在群 + 每天限 5 条。
      const r = await submitFeedback(env, fetchImpl, now, user, {
        text: body.text, version: body.version, source: 'panel',
      });
      if (r.error) return json({ ok: false, reason: r.error });
      return json({ ok: true, left: r.left });
    }
    if (url.pathname === '/api/reg') {
      // 2026-12-13「一键自动注册」：面板带着本机 device_id 来，直接
      // 绑好就返回，不用发码再回软件粘。失败再退回发码老路。
      if (validDeviceId(body.device_id)) {
        const auto = await autoBindByDevice(env, user.id, body.device_id, now,
          fetchImpl, { rebind: body.rebind === true, deviceName: body.device_name });
        if (auto.ok) {
          return json({ ok: true, bound: true, auto: true, already: !!auto.already });
        }
        if (auto.error !== 'busy' && auto.error !== 'lookup_failed') {
          return json({ ok: false, reason: auto.error });
        }
      }
      const issued = await issueRegId(env, user.id, fetchImpl, now,
        { rebind: body.rebind === true });
      if (issued.error) return json({ ok: false, reason: issued.error });
      return json({ ok: true, reg_id: issued.regId,
        expires_in: issued.expiresIn, rebound: issued.rebound });
    }
    const [member, resolved, release, checkin, boardView, visits] =
      await Promise.all([
        checkMember(env, user.id, fetchImpl),
        resolveBound(env, user.id, body.device_id),
        latestRelease(env, fetchImpl, now),
        checkinStatus(env, user.id, now),
        checkinBoardView(env, user.id),
        panelVisitStats(env, user.id, now),
      ]);
    // 打开面板顺带查发新版群通知（同一版只发一次）。
    await maybeNotifyRelease(env, fetchImpl, now, release);
    // 点开面板自动注册：自动检测在不在鸿蒙群，在群且未绑定自动
    // 分发注册 ID（不用点注册按钮）；不在群不发码提示进群；
    // 已绑定不发码显设备，换设备仍走按钮二次确认重绑。
    // 2026-12-13：面板若带着本机 device_id 来（软件「一键自动注册」），
    // 直接绑好，连码都不用，壳子轮 /check 就解锁。
    const bound = resolved.bound;
    let autoBind = null;
    // 已绑本机不重复自动绑定；已绑别的设备仍走 autoBind 报
    // already_bound 明示换设备须二次确认，不静默当没事。
    if (validDeviceId(body.device_id) &&
        !(bound?.device_id === body.device_id &&
          resolved.source === 'device')) {
      autoBind = await autoBindByDevice(env, user.id, body.device_id, now,
        fetchImpl, { deviceName: body.device_name, member });
    }
    const nowBound = bound != null || autoBind?.ok === true;
    let autoReg = null;
    if (!nowBound) {
      if (!member.ok) autoReg = { ok: false, reason: 'lookup_failed' };
      else if (!member.inGroup) autoReg = { ok: false, reason: 'not_member' };
      else {
        const issued = await issueRegId(env, user.id, fetchImpl, now,
          { reuse: true, member });
        autoReg = issued.error
          ? { ok: false, reason: issued.error }
          : { ok: true, reg_id: issued.regId, expires_in: issued.expiresIn };
      }
    }
    return json({
      ok: true,
      user: {
        id: user.id,
        first_name: user.first_name ?? '',
        username: user.username ?? '',
        photo_url: user.photo_url ?? '',
      },
      // 个人中心（面板改版）：首次开户/访问计数/今日签到人数，
      // 全是服务端真实计数；拿不到的（TG 注册时间/数据中心/
      // 风控）面板显「—」，不编造。
      profile: {
        first_at: visits.first_at,
        visits_today: visits.today,
        visits_total: visits.total,
        checkins_today: Object.values(await checkinBoard(env))
          .filter((e) => e.day === checkin.day).length,
      },
      channel: {
        known: member.ok,
        in_channel: member.inGroup,
        status: member.status ?? null,
      },
      bound: nowBound,
      bound_source: bound ? resolved.source
        : (autoBind?.ok ? 'auto' : null),
      auto_bound: autoBind?.ok === true,
      auto_reason: autoBind && !autoBind.ok ? autoBind.error : null,
      device: bound ? {
        name: bound.device_name || '',
        tail: String(bound.device_id ?? '').slice(-6),
        bound_at: bound.bound_at ?? null,
        last_seen: bound.last_seen ?? bound.bound_at ?? null,
      } : (autoBind?.ok ? {
        name: '',
        tail: String(body.device_id ?? '').slice(-6),
        bound_at: now(),
        last_seen: now(),
      } : null),
      auto_reg: autoReg,
      checkin: { ...checkin, rank: boardView.rank },
      board: boardView.top,
      sites: siteHall(env),
      release,
    });
  }

  if (url.pathname === '/bot' || url.pathname === '/bot2') {
    const isSecond = url.pathname === '/bot2';
    if (isSecond && !env.BOT_TOKEN_2) {
      return json({ error: 'bot2_not_configured' }, 503);
    }
    // webhook 密钥头：setWebhook 时设 secret_token，防伪造更新。
    // 新机器人可用独立 WEBHOOK_SECRET_2，未配则与旧机器人同 secret。
    const hookSecret = isSecond
      ? (env.WEBHOOK_SECRET_2 || env.WEBHOOK_SECRET)
      : env.WEBHOOK_SECRET;
    if (request.headers.get('x-telegram-bot-api-secret-token') !== hookSecret) {
      return json({ error: 'forbidden' }, 403);
    }
    // 回复走收到消息的机器人；存储/绑定/预设池与旧机器人共用。
    const benv = scopedBotEnv(env, isSecond);
    const callback = body.callback_query;
    if (callback?.from?.id && callback?.message?.chat?.id) {
      // 群外点旧按钮一律不回（连 answerCallbackQuery 都不发）；
      // 在群回了话再 answer 停转圈。
      const replied = await handleBotAction(benv, fetchImpl, now,
        String(callback.data ?? 'start'),
        callback.from.id, callback.message.chat.id, callback.from);
      if (replied) {
        await tgApi(benv, 'answerCallbackQuery',
          { callback_query_id: callback.id }, fetchImpl);
      }
      return json({ ok: true });
    }
    // 退群立即失效：chat_member 更新（须 webhook allowed_updates
    // 含 chat_member、机器人为群管理员）或群消息 left_chat_member，
    // 一旦确认退出鸿蒙群立即删绑定，凭证作废不能续期。
    let knownChatId = await groupChatId(benv);
    const cm = body.chat_member;
    if (cm?.chat?.id && cm?.new_chat_member?.user?.id &&
        String(cm.chat.id) === String(knownChatId) &&
        !isInChat(cm.new_chat_member)) {
      await unbindTg(benv, cm.new_chat_member.user.id);
      return json({ ok: true, left: cm.new_chat_member.user.id });
    }
    const leftUser = body.message?.left_chat_member;
    if (leftUser?.id && String(body.message.chat?.id) === String(knownChatId)) {
      await unbindTg(benv, leftUser.id);
      return json({ ok: true, left: leftUser.id });
    }
    // 群里进新人自动发注册邀请（只认鸿蒙群，别群进人不发）：
    // chat_member 由不在群变在群，或群消息带 new_chat_members。
    if (cm?.chat?.id && cm?.new_chat_member?.user?.id &&
        String(cm.chat.id) === String(knownChatId) &&
        isInChat(cm.new_chat_member) && !isInChat(cm.old_chat_member)) {
      await sendWelcomeInvite(benv, fetchImpl, now, cm.chat.id,
        [cm.new_chat_member.user]);
      return json({ ok: true, welcomed: cm.new_chat_member.user.id });
    }
    const newMembers = body.message?.new_chat_members;
    if (Array.isArray(newMembers) && newMembers.length &&
        String(body.message.chat?.id) === String(knownChatId)) {
      await sendWelcomeInvite(benv, fetchImpl, now,
        body.message.chat.id, newMembers);
      return json({ ok: true, welcomed: newMembers.map((u) => u.id) });
    }
    // 自动识别鸿蒙群号：机器人进群（my_chat_member）或群里有消息，
    // 记录 chat_id 存 KV，之后鉴权查该群成员。
    const discovered =
      body.my_chat_member?.chat?.id ??
      (body.message?.chat?.type !== 'private' ? body.message?.chat?.id : null);
    if (discovered && !knownChatId) {
      // 只在未识别时记录：已识别鸿蒙群后，别群消息/机器人被拉进
      // 别群不许把鉴权群号改掉。群号没变不写 KV：此前群里每条
      // 消息都 put 一次 config，是写额度爆掉的主因之一。
      if (String(discovered) !== String(knownChatId)) {
        try {
          await benv.TG_AUTH.put('config:chat_id', String(discovered));
          groupIdCache.set(benv.TG_AUTH,
            { value: String(discovered), at: Date.now() });
        } catch (_) {}
      }
      knownChatId = String(discovered);
      if (body.my_chat_member) return json({ ok: true, discovered });
    }
    const msg = body.message;
    const tgId = msg?.from?.id;
    const chatId = msg?.chat?.id;
    if (!tgId || !chatId) return json({ ok: true });
    const text = typeof msg.text === 'string' ? msg.text.trim() : '';
    const rawCommand = text.split(/\s+/)[0].toLowerCase();
    const command = rawCommand.replace(/@\w+$/, '');
    const commandTarget = (rawCommand.match(/@(\w+)$/) || [])[1] || '';
    // 群内命令（2026-12-14 用户报「机器人在群里呼唤不出来」定根：
    // 此前群消息在入口被整段丢弃、/menu 也不在命令表，群里发
    // /menu@机器人 永远不回）。口径：只认鸿蒙群、只回命令
    // （普通群聊不插话防刷屏）、带 @别的机器人 的命令不抢；
    // 菜单不带个人信息，能在群里发话即在群，不再查成员
    // （匿名管理员/查群抖动也不哑巴）；注册/签到等动作仍走
    // handleBotAction 查在群、个人信息私发本人。别群一律不回
    // （群外不回口径不变）。隐私模式下带 @机器人 的命令与
    // 管理员身份都能收到，部署后群里发 /menu 真验。
    if (msg.chat.type !== 'private') {
      if (!knownChatId || String(chatId) !== String(knownChatId)) {
        return json({ ok: true });
      }
      if (commandTarget &&
          commandTarget !== botUsernameOf(benv).toLowerCase()) {
        return json({ ok: true });
      }
      if (command === '/menu' || command === '/start' ||
          command === '/panel' || text === '菜单') {
        await tgApi(benv, 'sendMessage', {
          chat_id: chatId,
          text: MENU_TEXT,
          reply_markup: groupKeyboard(benv),
        }, fetchImpl);
      } else if (command === '/checkin') {
        await handleBotAction(benv, fetchImpl, now, 'checkin',
          tgId, chatId, msg.from);
      } else if (command === '/reg') {
        await handleBotAction(benv, fetchImpl, now, 'reg',
          tgId, chatId, msg.from);
      } else if (command === '/status') {
        await handleBotAction(benv, fetchImpl, now, 'status',
          tgId, chatId, msg.from);
      } else if (command === '/download') {
        await handleBotAction(benv, fetchImpl, now, 'download',
          tgId, chatId, msg.from);
      } else if (command === '/feedback' || command === '/bug' ||
          text.startsWith('反馈')) {
        // 群里反馈：/feedback 说明（可回复截图消息带 caption）；
        // 只回执收到，内容进清单不回显刷屏；空内容私发提示。
        const fbText = (text.replace(/^\/(feedback|bug)(@\w+)?\s*/i, '')
          .replace(/^反馈[:：\s]*/, '') || msg.caption || '').trim();
        const photo = Array.isArray(msg.photo) && msg.photo.length
          ? msg.photo[msg.photo.length - 1].file_id : '';
        if (!fbText && !photo) {
          await handleBotAction(benv, fetchImpl, now, 'feedback',
            tgId, chatId, msg.from);
        } else {
          await feedbackReply(benv, fetchImpl, now, msg.from, chatId,
            { text: fbText, photoFileId: photo, source: 'group' });
        }
      } else if (command === '/bugs') {
        // 管理员拉反馈清单（只认用户本人，别人发不回清单）。
        if (String(tgId) === FEEDBACK_ADMIN_ID) {
          const n = Number(text.split(/\s+/)[1]) || 20;
          await tgApi(benv, 'sendMessage', {
            chat_id: tgId,
            text: (await feedbackListText(benv, n)).slice(0, 4000),
          }, fetchImpl);
        }
      } else if (command === '/help') {
        await tgApi(benv, 'sendMessage', {
          chat_id: chatId,
          text: HELP_TEXT,
          reply_markup: groupKeyboard(benv),
        }, fetchImpl);
      }
      return json({ ok: true });
    }
    // 命令菜单（setMyCommands 清单见 README）：
    // /start 主菜单·要注册ID /panel 打开面板 /mydev 我的设备
    // /status 鉴权状态 /download 软件下载 /help 使用帮助
    // /feedback 反馈问题（@wodepachon_bot 收 bug）/bugs 管理员拉反馈清单
    const photoFileId = Array.isArray(msg.photo) && msg.photo.length
      ? msg.photo[msg.photo.length - 1].file_id : '';
    const caption = typeof msg.caption === 'string' ? msg.caption.trim() : '';
    if (command === '/bugs') {
      if (String(tgId) === FEEDBACK_ADMIN_ID) {
        const n = Number(text.split(/\s+/)[1]) || 20;
        await tgApi(benv, 'sendMessage', {
          chat_id: chatId,
          text: (await feedbackListText(benv, n)).slice(0, 4000),
        }, fetchImpl);
      }
      return json({ ok: true });
    }
    if (command === '/feedback' || command === '/bug' ||
        text.startsWith('反馈') || caption.startsWith('反馈')) {
      const fbText = (text.replace(/^\/(feedback|bug)(@\w+)?\s*/i, '')
        .replace(/^反馈[:：\s]*/, '') || caption.replace(/^反馈[:：\s]*/, ''))
        .trim();
      if (!fbText && !photoFileId) {
        await handleBotAction(benv, fetchImpl, now, 'feedback',
          tgId, chatId, msg.from);
      } else {
        await feedbackReply(benv, fetchImpl, now, msg.from, chatId,
          { text: fbText, photoFileId, source: 'bot' });
      }
      return json({ ok: true });
    }
    // pending 反馈：点了反馈按钮后 10 分钟内下一条私聊（文字/截图）
    // 按反馈收，不走注册发码；命令消息不吞（上面已分流）。
    if (!command.startsWith('/')) {
      const pendRaw = await safeGet(benv, `feedback:pending:${tgId}`);
      let pend = null;
      try { pend = pendRaw ? JSON.parse(pendRaw) : null; } catch (_) {}
      if (pend && pend.exp >= now() && (text || photoFileId)) {
        await safeDelete(benv, `feedback:pending:${tgId}`);
        await feedbackReply(benv, fetchImpl, now, msg.from, chatId,
          { text: text || caption, photoFileId, source: 'bot' });
        return json({ ok: true });
      }
    }
    if (command === '/start') {
      // 软件「一键自动注册」用 https://t.me/bot?startapp=dev_<id> 打开，
      // 这里拿到 payload 就直接给一个带 device 的面板按钮：点一下面板
      // 自动绑定，用户不用复制注册 ID。
      const payloadArg = text.split(/\s+/)[1] || '';
      if (payloadArg === 'panel') {
        // 群里 web_app 按钮 Telegram 不让发，群按钮走 t.me/bot?start=panel
        // 深链进私聊，这里回一个 web_app 按钮：点开面板带 initData 身份。
        // startapp 直达未配 Main Mini App 时不带身份，新号打开就是
        // 「没拿到 TG 身份」，一律不走 startapp。
        // 备选路：同一条私聊直接附注册 ID，面板没身份也能注册，
        // 面板只作展示/下载，不再是注册必经之路。
        // 群外一律不回：不在群/查不到直接静默，连面板按钮都不发。
        const reply = await directRegReply(benv, fetchImpl, now, tgId);
        if (reply.kind === 'not_member' || reply.kind === 'lookup_failed') {
          return json({ ok: true });
        }
        await tgApi(benv, 'sendMessage', {
          chat_id: chatId,
          text: reply.text + '\n\n点下面「打开万源同观面板」看绑定状态和下载'
            + '（也可以点聊天底部菜单按钮打开）。',
          reply_markup: {
            inline_keyboard: [[{
              text: '打开万源同观面板',
              web_app: { url: panelUrlOf(benv) },
            }]],
          },
        }, fetchImpl);
        return json({ ok: true });
      }
      const autoDevice = /^dev_([A-Za-z0-9_-]{16,128})$/.exec(payloadArg);
      if (autoDevice) {
        const reply = await directRegReply(benv, fetchImpl, now, tgId);
        if (reply.kind === 'not_member' || reply.kind === 'lookup_failed') {
          return json({ ok: true });
        }
        await tgApi(benv, 'sendMessage', {
          chat_id: chatId,
          text: '点下面「打开面板并自动绑定」，新设备就绑好了（在鸿蒙群内即可），'
            + '回软件几秒后自动解锁，不用复制注册 ID。\n'
            + '面板若显没拿到 TG 身份，直接用下面这个注册 ID 回软件填：\n'
            + reply.text,
          reply_markup: {
            inline_keyboard: [[{
              text: '打开面板并自动绑定',
              web_app: { url: `${panelUrlOf(benv)}?startapp=dev_${autoDevice[1]}` },
            }]],
          },
        }, fetchImpl);
        return json({ ok: true });
      }
      // /start 私聊直接发注册 ID（查鸿蒙群成员），不依赖面板身份；
      // 已绑定显设备+换设备确认，不在群提示进群，额度满明示。
      await handleBotAction(benv, fetchImpl, now, 'reg', tgId, chatId, msg.from);
    } else if (command === '/menu' || text === '菜单') {
      await handleBotAction(benv, fetchImpl, now, 'menu', tgId, chatId, msg.from);
    } else if (command === '/panel' || text === '面板') {
      await handleBotAction(benv, fetchImpl, now, 'panel', tgId, chatId, msg.from);
    } else if (command === '/mydev' || text.includes('设备')) {
      await handleBotAction(benv, fetchImpl, now, 'mydev', tgId, chatId, msg.from);
    } else if (command === '/download' || text.includes('下载')) {
      await handleBotAction(benv, fetchImpl, now, 'download', tgId, chatId, msg.from);
    } else if (command === '/checkin' || text.includes('签到')) {
      await handleBotAction(benv, fetchImpl, now, 'checkin', tgId, chatId, msg.from);
    } else if (command === '/reg' || text.includes('注册')) {
      await handleBotAction(benv, fetchImpl, now, 'reg', tgId, chatId, msg.from);
    } else if (command === '/status' || text.includes('状态')) {
      await handleBotAction(benv, fetchImpl, now, 'status', tgId, chatId, msg.from);
    } else if (command === '/help' || text.includes('说明') || text.includes('帮助')) {
      await handleBotAction(benv, fetchImpl, now, 'help', tgId, chatId, msg.from);
    } else {
      // 私聊任意消息：查鸿蒙群成员 → 发注册 ID（用户令流程）。
      await handleBotAction(benv, fetchImpl, now, 'reg', tgId, chatId, msg.from);
    }
    return json({ ok: true });
  }

  return json({ error: 'not_found' }, 404);
}

export default {
  fetch(request, env, ctx) {
    return handleRequest(request, env, {
      waitUntil: ctx?.waitUntil ? ctx.waitUntil.bind(ctx) : null,
    });
  },
};

// ---------------------------------------------------------------------------
// Mini App 面板页（鸿蒙视界面板）：订阅中心 / 站点大厅 / 软件下载 / 个人中心。
// 版式参考同类机器人面板，名称内容用咱们自己的；签到保活卡
// （等级/连签/签到分/成就/积分榜）照群签到形态自定文案。
// ---------------------------------------------------------------------------

export const PANEL_HTML = `<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>万源同观 · 鉴权助手</title>
<!-- 身份不依赖此 CDN：initData 先从 location.hash 自解析（见下方脚本），
     telegram.org 被墙/慢时异步加载不堵页面，tg 对象只作 ready/expand/
     openTelegramLink 等 UI 增强，加载成败记进诊断行显因。 -->
<script async src="https://telegram.org/js/telegram-web-app.js"
  onload="window.__tgScript='loaded'" onerror="window.__tgScript='failed'"></script>
<style>
  :root { color-scheme: light dark; }
  * { box-sizing: border-box; }
  body { margin:0; font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;
    background:var(--tg-theme-bg-color,#fdf7f8); color:var(--tg-theme-text-color,#111); }
  header { padding:18px 16px 4px; }
  header .title { font-size:22px; font-weight:800; }
  header .hello { color:var(--tg-theme-hint-color,#888); font-size:14px; margin-top:4px; }
  .notice { margin:12px 16px 4px; padding:12px 14px; border-radius:999px;
    background:rgba(216,84,120,.14); font-size:14px; font-weight:600;
    white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
  main { padding:12px 16px 110px; }
  .card { background:var(--tg-theme-secondary-bg-color,#fff); border-radius:20px;
    padding:16px; margin-bottom:12px; box-shadow:0 2px 14px rgba(160,60,90,.08); }
  .row { display:flex; justify-content:space-between; padding:6px 0; font-size:15px; }
  .row b { font-weight:600; }
  .muted { color:var(--tg-theme-hint-color,#888); font-size:13px; line-height:1.6; }
  .big { font-size:26px; font-weight:800; letter-spacing:3px; text-align:center;
    padding:10px 0; user-select:all; }
  .btn { display:block; width:100%; padding:13px 0; border:0; border-radius:14px;
    font-size:16px; font-weight:700; text-align:center; text-decoration:none;
    background:var(--tg-theme-button-color,#d85478);
    color:var(--tg-theme-button-text-color,#fff); margin-top:10px; }
  .btn.ghost { background:transparent; color:var(--tg-theme-link-color,#d85478);
    border:1px solid var(--tg-theme-link-color,#d85478); }
  .btn[disabled] { opacity:.55; }
  .site { padding:10px 0; border-bottom:1px solid rgba(128,128,128,.18); }
  .site:last-child { border-bottom:0; }
  .sha { word-break:break-all; font-size:12px; }
  .hide { display:none !important; }
  .profile-head { display:flex; align-items:center; gap:14px; }
  .avatar { width:64px; height:64px; border-radius:50%; flex:0 0 64px;
    background:linear-gradient(135deg,#e56b8c,#b83a5e); color:#fff;
    display:flex; align-items:center; justify-content:center;
    font-size:28px; font-weight:800; overflow:hidden; }
  .avatar img { width:100%; height:100%; object-fit:cover; }
  .profile-name { font-size:19px; font-weight:800; }
  .profile-id { color:var(--tg-theme-hint-color,#888); font-size:14px; margin-top:3px; }
  .badge { margin-left:auto; padding:6px 12px; border-radius:999px; font-size:13px;
    font-weight:700; background:rgba(46,160,90,.14); color:#2ea05a; white-space:nowrap; }
  .badge.bad { background:rgba(216,60,60,.14); color:#d83c3c; }
  .grid { display:grid; grid-template-columns:1fr 1fr; gap:10px; margin-top:14px; }
  .cell { background:rgba(128,128,128,.07); border-radius:14px; padding:12px; }
  .cell .k { color:var(--tg-theme-hint-color,#888); font-size:13px; }
  .cell .v { font-size:17px; font-weight:800; margin-top:5px; word-break:break-all; }
  .cell .v.ok { color:#2ea05a; }
  .visits { text-align:center; font-size:15px; padding:14px 16px; }
  .visits b { color:#d85478; font-size:19px; }
  .level-head { display:flex; align-items:center; gap:12px; }
  .level-icon { width:52px; height:52px; border-radius:50%; flex:0 0 52px;
    background:rgba(216,84,120,.14); display:flex; align-items:center;
    justify-content:center; font-size:26px; }
  .level-name { font-size:20px; font-weight:800; }
  nav.tabs { position:fixed; left:12px; right:12px; bottom:calc(10px + env(safe-area-inset-bottom));
    display:flex; gap:4px; padding:8px; border-radius:999px;
    background:var(--tg-theme-secondary-bg-color,#fff);
    box-shadow:0 6px 24px rgba(160,60,90,.22); }
  nav.tabs button { flex:1; padding:9px 0 7px; border:0; border-radius:999px;
    background:transparent; color:inherit; font-size:13px; line-height:1.35; }
  nav.tabs button .ic { display:block; font-size:21px; }
  nav.tabs button.on { background:rgba(216,84,120,.16); font-weight:800; color:#c2436b; }
</style>
</head>
<body>
<header>
  <div class="title">万源同观 · 鉴权助手</div>
  <div class="hello" id="hello">你好，欢迎使用万源同观鉴权中心</div>
</header>
<div class="notice">📣 在鸿蒙群内即可注册 · 每天签到保活 · 老版本装最新版面板自动注册</div>
<main>
  <section id="page-bind">
    <div class="card">
      <div class="row"><span>鸿蒙群状态</span><b id="u-channel">-</b></div>
      <div class="row"><span>鉴权状态</span><b id="u-bound">-</b></div>
      <div class="row hide" id="dev-row"><span>绑定设备</span><b id="u-device">-</b></div>
      <div class="row hide" id="bound-row"><span>绑定时间</span><b id="u-bound-at">-</b></div>
      <div class="row hide" id="seen-row"><span>最近验证</span><b id="u-last-seen">-</b></div>
    </div>
    <div class="card" id="reg-card">
      <div class="muted" id="reg-hint">打开面板自动检测在不在鸿蒙群，
        在群自动发注册 ID（一次性，24 小时有效），不用点注册。</div>
      <div class="big" id="reg-id">自动检测中…</div>
      <button class="btn hide" id="claim-btn" onclick="claimReg(false)">重新领取</button>
      <button class="btn ghost hide" id="rebind-btn" onclick="confirmRebind()">换设备重新绑定</button>
      <button class="btn ghost" onclick="copyReg()">复制注册 ID</button>
      <a class="btn hide" id="bot-btn" href="https://t.me/minsaav_bot?start=panel"
        onclick="return openTgLink(this.href)">私聊机器人直接拿注册 ID</a>
      <a class="btn ghost" href="https://t.me/+KcwQEM-7SqA0M2Rl"
        onclick="return openTgLink(this.href)">进鸿蒙群</a>
      <div class="muted" id="id-diag" style="margin-top:10px"></div>
    </div>
    <div class="card muted">
      绑定说明：1 在鸿蒙群内即可，无需关注频道；2 打开本面板自动检测发注册 ID，
      面板没身份就私聊机器人发 /start 直接拿注册 ID；3 回软件填注册 ID 验证。之后启动自动查在鸿蒙群，退鸿蒙群锁死。
      每天记得在「个人中心」签到保活，没签到软件会提示去群里签到。
    </div>
  </section>
  <section id="page-sites" class="hide">
    <div class="card">
      <div class="row"><span>鉴权接口状态</span><b id="api-state">检测中…</b></div>
      <div class="row"><span>线路测速</span><b id="api-ping">-</b></div>
      <button class="btn ghost" onclick="ping()">重新测速</button>
    </div>
    <div class="card" id="site-list"><div class="muted">读取中…</div></div>
  </section>
  <section id="page-dl" class="hide">
    <div class="card">
      <div class="row"><span>最新版本</span><b id="dl-tag">读取中…</b></div>
      <div class="row"><span>发布时间</span><b id="dl-date">-</b></div>
      <div class="row"><span>安装包</span><b id="dl-apk">-</b></div>
      <div class="muted" id="dl-notes" style="white-space:pre-line"></div>
      <div class="muted sha" id="dl-sha"></div>
      <a class="btn" id="dl-btn" href="#" target="_blank" rel="noopener">下载最新版</a>
      <a class="btn ghost" id="dl-page" href="#" target="_blank" rel="noopener">打开发布页</a>
      <div class="muted" style="margin-top:10px">
        每版发布这里自动变最新版，群里也会发新版通知；
        老版本鉴权进不去的装最新版，打开面板自动注册。
      </div>
    </div>
  </section>
  <section id="page-me" class="hide">
    <div class="card">
      <div class="profile-head">
        <div class="avatar" id="p-avatar">万</div>
        <div>
          <div class="profile-name" id="u-name">读取中…</div>
          <div class="profile-id">TG ID <span id="u-id">-</span></div>
        </div>
        <div class="badge" id="p-badge">检测中</div>
      </div>
      <div class="grid">
        <div class="cell"><div class="k">💬 交流群</div><div class="v" id="g-group">-</div></div>
        <div class="cell"><div class="k">🛡 鉴权状态</div><div class="v" id="g-auth">-</div></div>
        <div class="cell"><div class="k">⚙ 系统状态</div><div class="v" id="g-sys">-</div></div>
        <div class="cell"><div class="k">📅 今日签到</div><div class="v" id="g-checkin">-</div></div>
        <div class="cell"><div class="k">👥 今日签到人数</div><div class="v" id="g-today-checkins">—</div></div>
        <div class="cell"><div class="k">🌐 活跃节点并发</div><div class="v">—</div></div>
        <div class="cell"><div class="k">🔑 本系统首次开户</div><div class="v" id="g-first">—</div></div>
        <div class="cell"><div class="k">🗓 TG 账号注册</div><div class="v">—</div></div>
        <div class="cell"><div class="k">🗄 数据中心</div><div class="v">—</div></div>
        <div class="cell"><div class="k">⚠ 风控风险</div><div class="v">—</div></div>
      </div>
    </div>
    <div class="card visits" id="visits-bar">今日已有 <b>—</b> 人访问面板 · 累计 <b>—</b> 人</div>
    <div class="card">
      <div class="level-head">
        <div class="level-icon" id="lv-icon">🌱</div>
        <div>
          <div class="level-name" id="lv-name">等级 · 积分读取中…</div>
          <div class="muted" id="lv-sub">签到攒积分升级上榜</div>
        </div>
      </div>
    </div>
    <div class="card" id="checkin-card">
      <div class="row"><span>📅 每日签到保活</span><b id="ck-state">读取中…</b></div>
      <div class="row"><span>🏅 等级</span><b id="ck-level">-</b></div>
      <div class="row"><span>🔥 连续签到</span><b id="ck-streak">-</b></div>
      <div class="row"><span>⭐ 签到积分</span><b id="ck-points">-</b></div>
      <div class="row"><span>📆 累计签到</span><b id="ck-total">-</b></div>
      <div class="row"><span>🏆 积分榜</span><b id="ck-rank">-</b></div>
      <button class="btn" id="checkin-btn" onclick="doCheckin()">今日签到</button>
      <div class="muted" id="ck-hint" style="margin-top:8px">
        每天签到保活鉴权 ID：没签到软件会提示去鸿蒙群签到，
        签完才能进界面；签到完成战绩卡发到鸿蒙群显示。
      </div>
      <div id="ck-board" style="margin-top:10px"></div>
    </div>
    <div class="card" id="feedback-card">
      <div class="row"><span>🐞 反馈问题</span><b id="fb-state">@wodepachon_bot 收 bug</b></div>
      <div class="muted" style="margin:6px 0">
        软件有问题写在这里（带版本号更好定位），或私聊机器人发
        /feedback 加截图。反馈进 bug 清单排队改善，每天最多 5 条。
      </div>
      <textarea id="fb-text" rows="3" maxlength="2000"
        placeholder="例如：直播页黄按钮字体看不见，12.122"
        style="width:100%;box-sizing:border-box;border-radius:10px;padding:10px;border:1px solid #ddd;font:inherit"></textarea>
      <input id="fb-version" maxlength="32" placeholder="软件版本号（选填，如 12.122）"
        style="width:100%;box-sizing:border-box;border-radius:10px;padding:10px;border:1px solid #ddd;font:inherit;margin-top:8px">
      <button class="btn" id="feedback-btn" onclick="doFeedback()">提交反馈</button>
    </div>
  </section>
</main>
<nav class="tabs">
  <button id="tab-bind" class="on" onclick="show('bind')"><span class="ic">📺</span>订阅中心</button>
  <button id="tab-sites" onclick="show('sites')"><span class="ic">🏛</span>站点大厅</button>
  <button id="tab-dl" onclick="show('dl')"><span class="ic">📦</span>软件下载</button>
  <button id="tab-me" onclick="show('me')"><span class="ic">👤</span>个人中心</button>
</nav>
<script>
  // 页签切换独立小脚本先行：主脚本万一报错/被慢网络拖住，底部
  // 四页签照样能切（2026-12-14 主脚本一处转义语法错误整段没跑，
  // 页签点不动+自动检测卡死，教训）。
  function show(name) {
    ['bind','sites','dl','me'].forEach(function (n) {
      var p = document.getElementById('page-' + n);
      var t = document.getElementById('tab-' + n);
      if (p) p.classList.toggle('hide', n !== name);
      if (t) t.classList.toggle('on', n === name);
    });
  }
</script>
<script>
  // 身份诊断（只记参数名/长度，绝不记 initData 值）：截图即可定因——
  // 脚本没加载/hash 没参数=打开方式没带身份；initData 有长度但服务端
  // 回 bad_signature=验签问题；expired=打开太久。
  var diag = { script: window.__tgScript || 'pending', hashKeys: [],
    searchKeys: [], source: 'none', initLen: 0, serverReason: '' };
  function paramKeys(qs) {
    try { return Array.from(new URLSearchParams(qs).keys()); }
    catch (e) { return []; }
  }
  function getTg() { return window.Telegram && window.Telegram.WebApp; }
  var tg = getTg();
  // hash 优先自解析：不依赖 telegram-web-app.js 加载成败/时机。
  // Telegram 把身份放 #tgWebAppData=<urlencoded initData>&tgWebAppVersion=…
  var initData = '';
  try {
    var hp = new URLSearchParams((window.location.hash || '').replace(/^#/, ''));
    diag.hashKeys = Array.from(hp.keys());
    initData = hp.get('tgWebAppData') || '';
    if (initData) diag.source = 'hash';
  } catch (e) { initData = ''; }
  if (!initData) {
    // 个别客户端/直达链接把 tgWebAppData 放 query 里。
    try {
      var sp = new URLSearchParams(window.location.search || '');
      diag.searchKeys = Array.from(sp.keys());
      initData = sp.get('tgWebAppData') || '';
      if (initData) diag.source = 'search';
    } catch (e) { initData = ''; }
  }
  if (tg && tg.initData) {
    // 官方对象给的 initData 是规范形态，优先于 hash 自解析
    // （hash 多一层编码正是 bad_signature 来源之一）。
    initData = tg.initData;
    diag.source = 'webapp';
  }
  diag.initLen = initData.length;
  function renderDiag() {
    diag.script = window.__tgScript || (getTg() ? 'loaded' : 'pending');
    var el = document.getElementById('id-diag');
    if (el) el.textContent = '身份诊断：脚本' + diag.script
      + ' · 来源' + diag.source + ' · initData长度' + diag.initLen
      + ' · hash参数[' + diag.hashKeys.join(',') + ']'
      + (diag.serverReason ? ' · 服务端' + diag.serverReason : '');
  }
  // CDN 异步加载：tg 对象晚到也补 ready/expand，并刷新诊断行。
  (function waitTg(n) {
    tg = getTg();
    if (tg) { try { tg.ready(); tg.expand(); } catch (e) {} renderDiag(); return; }
    if (n < 20) setTimeout(function () { waitTg(n + 1); }, 250);
    else renderDiag();
  })(0);
  function openTgLink(url) {
    // Mini App WebView 里 target=_blank 的 t.me 链接常打不开/不触发
    // 深链；优先 openTelegramLink，兜底同页跳转。
    var t = getTg();
    if (t && t.openTelegramLink) { t.openTelegramLink(url); return false; }
    window.location.href = url;
    return false;
  }
  var regId = '';
  // 软件「一键自动注册」用 ?startapp=dev_<deviceId> 打开本面板，这里
  // 解析出来随请求一起发：Worker 直接绑 device <-> tg，用户不用复制
  // 注册 ID、不用回软件粘贴，壳子轮 /check 就自动解锁。
  var startParam =
    tg && tg.initDataUnsafe ? String(tg.initDataUnsafe.start_param || '') : '';
  if (!startParam) {
    // 兜底：inline web_app 按钮/直接带 query 打开时 start_param 可能没注进
    // initData，从地址栏再捞一遍。
    try {
      var qs = new URLSearchParams(window.location.search);
      startParam = qs.get('tgWebAppStartParam') || qs.get('startapp') || '';
    } catch (e) { startParam = ''; }
  }
  var deviceId = '';
  (function () {
    var m = /^dev_([A-Za-z0-9_-]{16,128})$/.exec(startParam);
    if (m) deviceId = m[1];
  })();
  function show(name) {
    ['bind','sites','dl','me'].forEach(function (n) {
      document.getElementById('page-' + n).classList.toggle('hide', n !== name);
      document.getElementById('tab-' + n).classList.toggle('on', n === name);
    });
  }
  function post(path, body) {
    // 面板智能切换鉴权线路（2026-12-13 用户令）：本路 → Vercel 主
    // → CF 备，任一通即用；断网/超时/非 JSON/额度满/查群失败自动
    // 切下一路。预设池只在 Vercel（TG 版池），机器人只抽池发码，
    // CF 只作代理兜底不发旧池。接口约 9 秒才回：单路 25 秒超时。
    var bases = ['', 'https://hongmeng-tg-auth.vercel.app',
      'https://tgauth.ystv.top'];
    var seen = {};
    bases = bases.filter(function (b) {
      var k = b || window.location.origin;
      if (seen[k]) return false;
      seen[k] = 1;
      return true;
    });
    function attempt(i, lastErr) {
      if (i >= bases.length) throw lastErr || new Error('unreachable');
      var ctl = window.AbortController ? new AbortController() : null;
      var timer = ctl ? setTimeout(function () { ctl.abort(); }, 25000) : null;
      return fetch(bases[i] + path, { method:'POST',
        headers:{'content-type':'application/json'},
        signal: ctl ? ctl.signal : undefined,
        body: JSON.stringify(body) }).then(function (r) {
          if (timer) clearTimeout(timer);
          return r.json();
        }).then(function (d) {
          var reason = d && (d.reason || d.error);
          if ((reason === 'quota_exceeded' || reason === 'lookup_failed') &&
              i + 1 < bases.length) return attempt(i + 1, new Error(reason));
          return d;
        }, function (e) {
          if (timer) clearTimeout(timer);
          return attempt(i + 1, e);
        });
    }
    return attempt(0, null);
  }
  function fmtSize(n) {
    if (!n) return '-';
    return (n / 1048576).toFixed(1) + ' MB';
  }
  renderDiag();
  // 自动检测看门狗：三路各 25 秒串行最坏 75 秒，40 秒还没回就先
  // 明示超时+重试入口，不许一直「自动检测中…」转圈；迟到的回包
  // 照常回填覆盖超时提示。
  var panelDone = false;
  setTimeout(function () {
    if (panelDone) return;
    document.getElementById('reg-id').textContent = '自动检测超时';
    document.getElementById('reg-hint').textContent =
      '检测等太久了（网络慢/线路限流）：点「重新检测」再来一次，'
      + '或私聊机器人发 /start 直接拿注册 ID。其他页签照常能点。';
    document.getElementById('bot-btn').classList.remove('hide');
    var cb = document.getElementById('claim-btn');
    cb.textContent = '重新检测';
    cb.onclick = function () { window.location.reload(); };
    cb.classList.remove('hide');
  }, 40000);
  post('/api/panel', { initData: initData, device_id: deviceId }).then(function (d) {
    panelDone = true;
    if (!d.ok) {
      diag.serverReason = d.reason || d.error || '';
      renderDiag();
      document.getElementById('u-name').textContent = '没拿到 TG 身份';
      document.getElementById('reg-id').textContent = '自动检测失败';
      document.getElementById('reg-hint').textContent =
        '面板没拿到 TG 身份不用等：点下面「私聊机器人直接拿注册 ID」，'
        + '进私聊发 /start，机器人查在鸿蒙群就直接发注册 ID，不依赖面板身份；'
        + '也可以回群里点「直接注册」。下方身份诊断截图发群里可定因。';
      document.getElementById('bot-btn').classList.remove('hide');
      var cb = document.getElementById('claim-btn');
      cb.textContent = '重新检测';
      cb.onclick = function () { window.location.reload(); };
      cb.classList.remove('hide');
      return;
    }
    diag.serverReason = 'ok'; renderDiag();
    document.getElementById('u-name').textContent =
      (d.user.first_name || '') + (d.user.username ? ' @' + d.user.username : '');
    document.getElementById('u-id').textContent = d.user.id;
    document.getElementById('u-channel').textContent =
      !d.channel.known ? '查不到' : d.channel.in_channel ? '在鸿蒙群内' : '不在鸿蒙群内';
    document.getElementById('u-bound').textContent =
      d.bound ? '已绑定设备 · 已验证通过'
      : (d.auto_reg && d.auto_reg.ok)
        ? '已发注册 ID，填回软件即绑定'
        : '还没绑定';
    if (d.auto_bound) {
      // 一键自动注册：面板已经把本机绑好，回软件即可（软件 3 秒内自动解锁）。
      document.getElementById('reg-id').textContent = '已自动绑定本机';
      document.getElementById('reg-hint').textContent =
        '不用复制注册 ID：本机已绑定成功，正在回软件自动解锁…';
      document.getElementById('claim-btn').classList.add('hide');
      document.getElementById('rebind-btn').classList.remove('hide');
      setTimeout(function () { if (tg && tg.close) tg.close(); }, 1800);
    }
    if (d.bound && d.device) {
      var fmtT = function (t) {
        return t ? new Date(t * 1000).toLocaleString('zh-CN', { hour12: false }) : '-';
      };
      document.getElementById('u-device').textContent =
        (d.device.name || '已绑定设备') +
        (d.device.tail ? '（尾号 …' + d.device.tail + '）' : '');
      document.getElementById('u-bound-at').textContent = fmtT(d.device.bound_at);
      document.getElementById('u-last-seen').textContent = fmtT(d.device.last_seen);
      ['dev-row','bound-row','seen-row'].forEach(function (id) {
        document.getElementById(id).classList.remove('hide');
      });
      // 一次性注册：已绑定不再常驻「要注册 ID」，只留换设备重绑。
      document.getElementById('claim-btn').classList.add('hide');
      document.getElementById('rebind-btn').classList.remove('hide');
      document.getElementById('reg-hint').textContent =
        '注册是一次性的，已绑定不用重复注册。换手机/重装点「换设备重新绑定」，旧设备凭证作废。';
      document.getElementById('reg-id').textContent = '已绑定';
    } else if (d.auto_reg && d.auto_reg.ok) {
      // 软件已能进但面板显未绑定：多半是注册 ID 本机验证（哈希路）
      // 或凭证缓存放行，服务端没有绑定记录。明示口径不让人懵，
      // 想让面板也显已绑定走一键自动注册绑本机。
      // 在群未绑定：已自动分发注册 ID，显示+自动复制（不弹窗）。
      regId = d.auto_reg.reg_id;
      document.getElementById('reg-id').textContent = regId;
      document.getElementById('reg-hint').textContent =
        '已自动注册：注册 ID 一次性、24 小时有效，已自动复制，回软件「TG 鉴权」页粘贴点验证。';
      copyReg(true);
    } else if (d.auto_reg && d.auto_reg.reason === 'quota_exceeded') {
      document.getElementById('reg-id').textContent = '服务器额度满了';
      document.getElementById('reg-hint').textContent =
        '今日注册额度已满，明早 8 点恢复；已绑定的不受影响。';
    } else if (d.auto_reg && d.auto_reg.reason === 'not_member') {
      document.getElementById('reg-id').textContent = '不在鸿蒙群内';
      document.getElementById('reg-hint').textContent =
        '先点下面「进鸿蒙群」进群，再重新打开本面板，自动发注册 ID。';
    } else {
      document.getElementById('reg-id').textContent = '自动检测失败';
      document.getElementById('reg-hint').textContent =
        '查不到群成员状态（网络问题），点「重新领取」重试。';
      document.getElementById('claim-btn').classList.remove('hide');
    }
    renderCheckin(d.checkin, d.board);
    renderProfile(d);
    document.getElementById('api-state').textContent = '正常';
    document.getElementById('site-list').innerHTML = d.sites.map(function (s) {
      return '<div class="site"><b>' + s.name + '</b>' +
        '<div class="muted">' + (s.desc || '') + '</div></div>';
    }).join('');
    var r = d.release;
    document.getElementById('dl-tag').textContent = r.tag || '动态读取失败，看发布页';
    document.getElementById('dl-date').textContent =
      r.published_at ? r.published_at.slice(0, 10) : '-';
    document.getElementById('dl-apk').textContent =
      r.apk ? r.apk.name + '（' + fmtSize(r.apk.size) + '）' : '-';
    document.getElementById('dl-notes').textContent =
      r.notes ? '更新要点：\\n' + r.notes : '';
    document.getElementById('dl-sha').textContent =
      r.sha256 ? 'SHA-256：' + r.sha256 : '';
    document.getElementById('dl-btn').href = r.apk ? r.apk.url : r.page_url;
    document.getElementById('dl-page').href = r.page_url;
    ping();
  }).catch(function () {
    panelDone = true;
    diag.serverReason = 'network'; renderDiag();
    document.getElementById('api-state').textContent = '连不上';
    document.getElementById('u-name').textContent = '检测超时';
    document.getElementById('reg-id').textContent = '自动检测超时';
    document.getElementById('reg-hint').textContent =
      '连不上鉴权服务器（梯子/网络问题），确认网络后点「重新检测」。';
    var cb = document.getElementById('claim-btn');
    cb.textContent = '重新检测';
    cb.onclick = function () { window.location.reload(); };
    cb.classList.remove('hide');
  });
  function renderProfile(d) {
    var name = d.user.first_name || d.user.username || '群友';
    document.getElementById('hello').textContent =
      '你好，' + name + ' · 欢迎使用万源同观鉴权中心';
    var av = document.getElementById('p-avatar');
    if (d.user.photo_url) {
      av.innerHTML = '';
      var img = document.createElement('img');
      img.src = d.user.photo_url;
      img.alt = '';
      av.appendChild(img);
    } else {
      av.textContent = name.slice(0, 1);
    }
    var inGroup = d.channel.known && d.channel.in_channel;
    var badge = document.getElementById('p-badge');
    badge.textContent = !d.channel.known ? '状态查不到'
      : inGroup ? (d.bound ? '● 已绑定' : '● 在群待绑定') : '● 不在鸿蒙群';
    badge.classList.toggle('bad', d.channel.known && !inGroup);
    var setCell = function (id, text, ok) {
      var el = document.getElementById(id);
      el.textContent = text;
      el.classList.toggle('ok', !!ok);
    };
    setCell('g-group', !d.channel.known ? '查不到'
      : inGroup ? '● 已在群' : '不在群', inGroup);
    setCell('g-auth', d.bound ? '已绑定'
      : (d.auto_reg && d.auto_reg.ok) ? '已发注册 ID' : '还没绑定', d.bound);
    setCell('g-sys', '正常', true);
    var ck = d.checkin || {};
    setCell('g-checkin', ck.signed_today ? '● 已签到' : '还没签到',
      ck.signed_today);
    var prof = d.profile || {};
    if (prof.checkins_today != null) {
      setCell('g-today-checkins', prof.checkins_today + ' 人', false);
    }
    if (prof.first_at) {
      setCell('g-first', new Date(prof.first_at * 1000)
        .toLocaleString('zh-CN', { hour12: false }), false);
    }
    if (prof.visits_today != null) {
      document.getElementById('visits-bar').innerHTML =
        '今日已有 <b>' + prof.visits_today + '</b> 人访问面板 · 累计 <b>' +
        prof.visits_total + '</b> 人';
    }
    var level = ck.level || '🌱 新客';
    document.getElementById('lv-icon').textContent =
      level.split(' ')[0] || '🌱';
    document.getElementById('lv-name').textContent =
      level.replace(/^\S+\s*/, '') + ' · ' + (ck.points || 0) + ' 分';
    document.getElementById('lv-sub').textContent =
      '连续签到 ' + (ck.streak || 0) + ' 天 · 累计签到 ' +
      (ck.total_days || 0) + ' 天' +
      (ck.rank ? ' · 积分榜第 ' + ck.rank + ' 名' : '');
  }
  function renderCheckin(ck, board) {
    if (!ck) return;
    document.getElementById('ck-state').textContent =
      ck.signed_today ? '今天已签到 ✅' : '今天还没签到';
    document.getElementById('ck-level').textContent = ck.level || '-';
    document.getElementById('ck-streak').textContent =
      (ck.streak || 0) + ' 天';
    document.getElementById('ck-points').textContent =
      (ck.points || 0) + ' 分';
    document.getElementById('ck-total').textContent =
      (ck.total_days || 0) + ' 天';
    document.getElementById('ck-rank').textContent =
      ck.rank ? '第 ' + ck.rank + ' 名' : '还没上榜';
    var btn = document.getElementById('checkin-btn');
    btn.disabled = !!ck.signed_today;
    btn.textContent = ck.signed_today ? '今天已签到，明天再来' : '今日签到';
    if (board && board.length) {
      document.getElementById('ck-board').innerHTML =
        '<div class="muted">🏆 签到积分榜</div>' + board.map(function (e) {
          var esc = function (x) { return String(x == null ? '' : x)
            .replace(/&/g, '&amp;').replace(/</g, '&lt;'); };
          return '<div class="row"><span>' + e.rank + '. ' + esc(e.name) +
            '</span><b>' + e.points + ' 分 · 连签 ' + e.streak + ' 天</b></div>';
        }).join('');
    }
  }
  var checkingIn = false;
  function doFeedback() {
    var ta = document.getElementById('fb-text');
    var ver = document.getElementById('fb-version');
    var st = document.getElementById('fb-state');
    var text = ta ? ta.value.trim() : '';
    if (!text) { if (st) st.textContent = '先写问题说明'; return; }
    if (st) st.textContent = '提交中…';
    post('/api/feedback', { initData: initData, text: text,
      version: ver ? ver.value.trim() : '' }).then(function (d) {
        if (d && d.ok) {
          if (st) st.textContent = '已收到，谢谢（今天还能发 ' + d.left + ' 条）';
          if (ta) ta.value = '';
        } else if (st) {
          st.textContent = d && d.reason === 'rate_limited'
            ? '今天已达 5 条上限，明天再发'
            : d && d.reason === 'not_member' ? '先在鸿蒙群内才能反馈'
            : '提交失败，稍后再试或私聊机器人 /feedback';
        }
      }).catch(function () {
        if (st) st.textContent = '提交失败，稍后再试或私聊机器人 /feedback';
      });
  }
  function doCheckin() {
    if (checkingIn) return;
    checkingIn = true;
    var btn = document.getElementById('checkin-btn');
    btn.disabled = true;
    btn.textContent = '签到中…请稍等';
    post('/api/checkin', { initData: initData }).then(function (d) {
      checkingIn = false;
      if (d.ok && d.checkin) {
        var c = d.checkin;
        document.getElementById('g-checkin').textContent = '● 已签到';
        document.getElementById('g-checkin').classList.add('ok');
        renderCheckin({ signed_today: true, streak: c.streak,
          points: c.points, total_days: c.total_days, level: c.level,
          rank: c.rank }, d.board);
        document.getElementById('ck-hint').textContent = c.already
          ? '今天已经签到过了，不用重复签，回软件即可进界面。'
          : '签到成功 +' + c.gained + ' 分，战绩卡已发到鸿蒙群，'
            + '鉴权 ID 已保活，回软件即可进界面。';
      } else {
        btn.disabled = false;
        btn.textContent = '今日签到';
        document.getElementById('ck-hint').textContent =
          d.reason === 'not_member' ? '不在鸿蒙群内，进群后再签到。'
          : d.reason === 'quota_exceeded' ? '服务器今日额度满了，明早 8 点恢复后再签到。'
          : '签到没成功，稍后再点一次。';
      }
    }).catch(function () {
      checkingIn = false;
      btn.disabled = false;
      btn.textContent = '今日签到';
      document.getElementById('ck-hint').textContent =
        '连不上鉴权服务器，确认网络后点「今日签到」重试。';
    });
  }
  function confirmRebind() {
    var msg = '换设备重新绑定？发新注册 ID 的同时，旧设备绑定作废、旧凭证不能再续期。';
    if (tg && tg.showConfirm) {
      tg.showConfirm(msg, function (ok) { if (ok) claimReg(true); });
    } else if (window.confirm(msg)) {
      claimReg(true);
    }
  }
  var claiming = false;
  function claimReg(rebind, retried) {
    if (claiming) return;
    claiming = true;
    var btn = document.getElementById(rebind ? 'rebind-btn' : 'claim-btn');
    var oldText = btn.textContent;
    btn.disabled = true;
    btn.textContent = '注册中…请稍等';
    document.getElementById('reg-id').textContent = '领取中…';
    document.getElementById('reg-hint').textContent =
      '正在注册，接口较慢请等几秒，不要重复点。';
    var done = function () {
      claiming = false;
      btn.disabled = false;
      btn.textContent = oldText;
    };
    var body = { initData: initData, rebind: !!rebind };
    if (deviceId) body.device_id = deviceId;
    post('/api/reg', body).then(function (d) {
      done();
      if (d.ok && d.bound) {
        // 本机直接绑好（一键自动注册）：不用码，回软件自动解锁。
        document.getElementById('reg-id').textContent = '已自动绑定本机';
        document.getElementById('reg-hint').textContent =
          '不用复制注册 ID：本机已绑定成功，正在回软件自动解锁…';
        setTimeout(function () { if (tg && tg.close) tg.close(); }, 1800);
        return;
      }
      if (d.ok) {
        regId = d.reg_id;
        document.getElementById('reg-id').textContent = regId;
        document.getElementById('reg-hint').textContent =
          '注册 ID 一次性、24 小时有效，已自动复制，回软件「TG 鉴权」页粘贴点验证。' +
          (d.rebound ? '旧设备绑定已作废。' : '');
        copyReg(true);
      } else {
        var reason = d.reason;
        if (!retried && (reason === 'busy' || reason === 'lookup_failed')) {
          // 服务端忙/KV 额度瞬时满/TG 抖动：等一会儿自己再来一次，
          // 不让用户看到「领取失败」就懵在那儿。
          document.getElementById('reg-id').textContent = '正在自动重试…';
          document.getElementById('reg-hint').textContent =
            '服务器忙了一下，正在自动重试，请稍等。';
          setTimeout(function () { claimReg(rebind, true); }, 1800);
          return;
        }
        document.getElementById('reg-id').textContent =
          d.reason === 'not_member' ? '不在鸿蒙群内，进群再领'
          : d.reason === 'already_bound' ? '已绑定，不用重复注册'
          : d.reason === 'quota_exceeded' ? '服务器额度满了，明早 8 点恢复'
          : d.reason === 'busy' || d.reason === 'lookup_failed'
            ? '服务器忙，点按钮再来一次'
          : '领取失败，点按钮重试';
      }
    }).catch(function () {
      done();
      document.getElementById('reg-id').textContent = '网络超时，点按钮重试';
      document.getElementById('reg-hint').textContent =
        '连不上鉴权服务器（梯子/网络问题），确认网络后点「直接注册」重试。';
    });
  }
  function copyReg(silent) {
    if (!regId) {
      if (tg && tg.showAlert) tg.showAlert('先领取注册 ID 再复制');
      return;
    }
    var done = function () {
      if (!silent && tg && tg.showAlert) tg.showAlert('注册 ID 已复制：' + regId);
    };
    var fallback = function () {
      // Mini App WebView 常无 clipboard API/被拒：临时 textarea 兜底，
      // 再不行选中 ID 让用户长按复制。
      var ta = document.createElement('textarea');
      ta.value = regId;
      ta.style.position = 'fixed'; ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.focus(); ta.select();
      var ok = false;
      try { ok = document.execCommand('copy'); } catch (e) {}
      document.body.removeChild(ta);
      if (ok) { done(); return; }
      var el = document.getElementById('reg-id');
      var range = document.createRange();
      range.selectNodeContents(el);
      var sel = window.getSelection();
      sel.removeAllRanges(); sel.addRange(range);
      if (!silent && tg && tg.showAlert) tg.showAlert('自动复制失败，已选中注册 ID，长按复制：' + regId);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(regId).then(done, fallback);
    } else {
      fallback();
    }
  }
  function ping() {
    var t0 = Date.now();
    fetch('/api/ping').then(function () {
      document.getElementById('api-ping').textContent = (Date.now() - t0) + ' ms';
    }).catch(function () {
      document.getElementById('api-ping').textContent = '超时';
    });
  }
</script>
</body>
</html>`;
