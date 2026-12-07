/**
 * 云端管理面板：把原来跑在本机 Node 上的 sync-admin 搬到 Worker。
 *
 * 为什么搬：本机那套靠 `cloudflared` 回源到 127.0.0.1:8790，电脑一睡手机就进不去。
 * 这里的页面和接口都在 Cloudflare 上，手机直连，电脑可以关机。
 *
 * 鉴权两层：
 *   1. 口令 = secret `ADMIN_TOKEN`（和 powershell 脚本用的同一个），POST 一次换 cookie；
 *   2. cookie 值是 HMAC(ADMIN_TOKEN)，不含明文，改口令即全体失效。
 * 浏览器 JS 拿不到口令，也不该拿到。
 */

const PANEL_COOKIE = 'zm_panel';
const COOKIE_MAX_AGE = 365 * 24 * 3600;
const DAY_MS = 86400000;
const PERMANENT_UNTIL = Date.UTC(2100, 0, 1);
const GRACE_DAYS = 7;

/**
 * 面板用得到的绑定。故意不从 index.ts import —— 那边会再 import 本模块，
 * 走成循环依赖。结构类型兼容就够了。
 */
export interface PanelEnv {
  DB: D1Database;
  ADMIN_TOKEN?: string;
  /** 同步服务地址，只用来在页面上显示，不参与请求。 */
  SYNC_ORIGIN?: string;
  PANEL_DB_NAME?: string;
  PANEL_BUCKET?: string;
}

const enc = new TextEncoder();

function json(data: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
      ...extra,
    },
  });
}

async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', enc.encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** 定长比较：两边先哈希，避免长度差把口令长度泄出去。 */
async function secretMatches(got: string, expected: string): Promise<boolean> {
  const [a, b] = await Promise.all([sha256Hex(got), sha256Hex(expected)]);
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/** cookie 里存的是 HMAC，不是口令本身。 */
export async function panelCookieValue(secret: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    'raw',
    enc.encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sig = await crypto.subtle.sign('HMAC', key, enc.encode('zhaomu-panel-cookie-v1'));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

function readCookie(req: Request, name: string): string {
  const raw = req.headers.get('cookie') ?? '';
  for (const part of raw.split(';')) {
    const eq = part.indexOf('=');
    if (eq < 0) continue;
    if (part.slice(0, eq).trim() === name) return decodeURIComponent(part.slice(eq + 1).trim());
  }
  return '';
}

/** 有没有带合法的面板 cookie。口令没配一律 false。 */
export async function panelAuthed(req: Request, env: PanelEnv): Promise<boolean> {
  const secret = (env.ADMIN_TOKEN ?? '').trim();
  if (!secret) return false;
  const got = readCookie(req, PANEL_COOKIE);
  if (!got) return false;
  return secretMatches(got, await panelCookieValue(secret));
}

function cookieHeader(value: string, maxAge: number): string {
  const parts = [
    `${PANEL_COOKIE}=${encodeURIComponent(value)}`,
    'Path=/',
    'HttpOnly',
    'Secure',
    'SameSite=Lax',
    `Max-Age=${maxAge}`,
  ];
  return parts.join('; ');
}

function redirect(to: string, extra: Record<string, string> = {}): Response {
  return new Response(null, { status: 302, headers: { location: to, 'cache-control': 'no-store', ...extra } });
}

function escHtml(value: string): string {
  return String(value).replace(/[&<>"']/g, (ch) => (
    { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch] ?? ch
  ));
}

// ---------------------------------------------------------------- 登录页

function loginPage(error = ''): string {
  return `<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#101317">
<meta name="robots" content="noindex, nofollow">
<title>朝暮Todo · 管理口令</title>
<style>
:root{--bg:#f6f7f8;--card:#fff;--fg:#16181d;--muted:#6b7280;--line:#e5e7eb;--accent:#2f7d63;--bad:#b4423a}
@media (prefers-color-scheme:dark){:root{--bg:#101317;--card:#171b21;--fg:#e8eaee;--muted:#98a1ad;--line:#262c35;--accent:#5fd4b0;--bad:#ff8a7a}}
*{box-sizing:border-box}
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;padding:24px;
background:var(--bg);color:var(--fg);font:14px/1.6 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif}
.card{width:100%;max-width:340px;background:var(--card);border:1px solid var(--line);border-radius:14px;padding:26px 22px}
h1{margin:0 0 4px;font-size:16px;font-weight:500}
p.sub{margin:0 0 20px;color:var(--muted);font-size:13px}
input{width:100%;padding:13px 14px;font-size:16px;color:var(--fg);background:var(--bg);
border:1px solid var(--line);border-radius:10px;outline:none;letter-spacing:.08em}
input:focus{border-color:var(--accent)}
button{width:100%;margin-top:12px;padding:13px;font-size:15px;font-weight:500;color:var(--card);
background:var(--fg);border:0;border-radius:10px;cursor:pointer}
button:active{opacity:.85}
.err{margin:14px 0 0;color:var(--bad);font-size:13px}
.hint{margin:18px 0 0;color:var(--muted);font-size:12px}
</style>
</head>
<body>
<div class="card">
  <h1>朝暮 Todo</h1>
  <p class="sub">云同步管理 · 输入口令</p>
  <form method="post" action="/__admin/login">
    <input name="k" type="password" inputmode="text" autocomplete="current-password"
           placeholder="管理口令" autofocus required>
    <button type="submit">进入</button>
  </form>
  ${error ? `<p class="err">${escHtml(error)}</p>` : ''}
  <p class="hint">口令在 ADMIN_TOKEN，输一次记一年；这个页面不依赖任何电脑。</p>
</div>
</body>
</html>`;
}

/** GET /__admin/login —— 没登录时看到的页面。 */
export function handleLoginPage(url: URL): Response {
  const error = url.searchParams.get('e') === '1' ? '口令不对，再试一次。' : '';
  return new Response(loginPage(error), {
    status: error ? 401 : 200,
    headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' },
  });
}

/** POST /__admin/login —— 校验口令，种一年期 cookie。 */
export async function handleLogin(req: Request, env: PanelEnv): Promise<Response> {
  const secret = (env.ADMIN_TOKEN ?? '').trim();
  if (!secret) {
    return new Response(loginPage('服务端还没配置 ADMIN_TOKEN，先在终端跑一次 wrangler secret put ADMIN_TOKEN。'), {
      status: 503,
      headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' },
    });
  }

  let key = '';
  const type = req.headers.get('content-type') ?? '';
  if (type.includes('application/json')) {
    const body = await req.json().catch(() => ({})) as { k?: string; key?: string };
    key = String(body.k ?? body.key ?? '');
  } else {
    const form = await req.formData().catch(() => null);
    key = form ? String(form.get('k') ?? form.get('key') ?? '') : '';
  }

  if (!key || !(await secretMatches(key.trim(), secret))) {
    return redirect('/__admin/login?e=1');
  }

  return redirect('/', {
    'set-cookie': cookieHeader(await panelCookieValue(secret), COOKIE_MAX_AGE),
  });
}

/** GET /__admin/logout —— 清 cookie 回登录页。 */
export function handleLogout(): Response {
  return redirect('/__admin/login', { 'set-cookie': cookieHeader('', 0) });
}

/** 没登录时的统一去处。 */
export function loginRedirect(): Response {
  return redirect('/__admin/login');
}

/**
 * 带口令的入口：`https://panel.ykp957.xyz/?k=口令` 直接换 cookie 跳回干净地址。
 * 和原来手机上的用法一致（输一次，之后一年免输）。没带 k 就返回 null。
 */
export async function handleKeyLogin(url: URL, env: PanelEnv): Promise<Response | null> {
  if (url.pathname !== '/') return null;
  const key = (url.searchParams.get('k') ?? '').trim();
  if (!key) return null;

  const secret = (env.ADMIN_TOKEN ?? '').trim();
  if (!secret || !(await secretMatches(key, secret))) {
    return redirect('/__admin/login?e=1');
  }
  return redirect('/', {
    'set-cookie': cookieHeader(await panelCookieValue(secret), COOKIE_MAX_AGE),
  });
}

/** 面板本体：静态 HTML，内容里没有任何密钥。 */
export function handlePanelPage(html: string): Response {
  return new Response(html, {
    headers: {
      'content-type': 'text/html; charset=utf-8',
      'cache-control': 'no-store',
      'x-frame-options': 'DENY',
      'referrer-policy': 'same-origin',
    },
  });
}

// ---------------------------------------------------------------- 看板数据
//
// 只读，全部是 SELECT。口径照抄 sync-admin/server.mjs 的 collect()，
// 少了三样必须借 Cloudflare REST API 的东西：D1 文件大小、R2 用量、近 7 天
// Analytics。这里给 0 / null，页面会显示「—」，不会算错。

const n = (value: unknown): number => Number(value) || 0;

function isTestAccount(username: string, email: string): boolean {
  const name = String(username || '').trim();
  const mail = String(email || '').trim();
  if (/@(example\.(com|org|net)|example\.invalid)$/i.test(mail)) return true;
  if (!name) return false;
  if (/^e2e([._-]|$)/i.test(name)) return true;
  return /(^|[._-])e2e([._-]|$)/i.test(name);
}

/**
 * 读账号行。迁移 0012（accounts.note）还没跑时退化成空备注，
 * 不让整个看板因为一列还没加就 500。
 */
async function loadOverviewAccounts(
  db: D1Database,
): Promise<{ results: Record<string, any>[] }> {
  try {
    return await db.prepare(
      `SELECT username, email, email_verified, created_at, space_id, note
         FROM accounts ORDER BY created_at ASC`,
    ).all<Record<string, any>>();
  } catch {
    return await db.prepare(
      `SELECT username, email, email_verified, created_at, space_id, NULL AS note
         FROM accounts ORDER BY created_at ASC`,
    ).all<Record<string, any>>();
  }
}

export async function handleOverview(env: PanelEnv): Promise<Response> {
  const db = env.DB;
  type Row = Record<string, any>;

  const [accountRes, spaceRes, recordRes, changeRes, deviceRes, tokenRes, gcRes, deviceDetailRes] =
    await Promise.all([
      loadOverviewAccounts(db),
      db.prepare('SELECT id, name, created_at FROM spaces ORDER BY created_at ASC').all<Row>(),
      db.prepare(
        `SELECT space_id, kind,
                COUNT(*) AS row_count,
                SUM(CASE WHEN json_extract(payload, '$.done') = 1 THEN 1 ELSE 0 END) AS done_count,
                SUM(CASE WHEN json_extract(payload, '$.deleted') = 1 THEN 1 ELSE 0 END) AS deleted_count,
                SUM(LENGTH(CAST(payload AS BLOB))) AS byte_size,
                SUM(CASE WHEN payload LIKE '%attachments/%' THEN 1 ELSE 0 END) AS attachments,
                MAX(json_extract(payload, '$.updatedAt')) AS last_updated
           FROM records GROUP BY space_id, kind`,
      ).all<Row>(),
      db.prepare(
        `SELECT space_id, COUNT(*) AS row_count,
                SUM(LENGTH(CAST(payload AS BLOB))) AS byte_size,
                MAX(seq) AS last_seq
           FROM changes GROUP BY space_id`,
      ).all<Row>(),
      db.prepare(
        `SELECT space_id, COUNT(*) AS device_count, MAX(last_seen) AS last_seen
           FROM devices GROUP BY space_id`,
      ).all<Row>(),
      db.prepare(
        `SELECT space_id, COUNT(*) AS token_count,
                SUM(CASE WHEN revoked = 0 THEN 1 ELSE 0 END) AS active_count,
                MAX(last_used_at) AS last_used
           FROM tokens GROUP BY space_id`,
      ).all<Row>(),
      db.prepare('SELECT space_id, COUNT(*) AS pending_count FROM blob_gc GROUP BY space_id').all<Row>(),
      db.prepare(
        `SELECT d.space_id, d.id, d.name, d.last_seq, d.last_seen,
                MAX(CASE WHEN t.revoked = 1 THEN 1 ELSE 0 END) AS has_revoked
           FROM devices d
           LEFT JOIN tokens t ON t.space_id = d.space_id AND t.device_id = d.id
          GROUP BY d.space_id, d.id
          ORDER BY d.last_seen DESC`,
      ).all<Row>(),
    ]);

  const accountRows = accountRes.results ?? [];
  const spaceRows = spaceRes.results ?? [];
  const recordRows = recordRes.results ?? [];
  const changeRows = changeRes.results ?? [];
  const deviceRows = deviceRes.results ?? [];
  const tokenRows = tokenRes.results ?? [];
  const gcRows = gcRes.results ?? [];
  const deviceDetailRows = deviceDetailRes.results ?? [];

  const spaceById = new Map(spaceRows.map((row) => [String(row.id), row]));

  const recordsBySpace = new Map<string, any>();
  for (const row of recordRows) {
    const key = String(row.space_id);
    if (!recordsBySpace.has(key)) {
      recordsBySpace.set(key, {
        records: 0, done: 0, deleted: 0, bytes: 0, attachments: 0, tasks: 0, focus: 0, lastUpdated: null,
      });
    }
    const bucket = recordsBySpace.get(key);
    bucket.records += n(row.row_count);
    bucket.done += n(row.done_count);
    bucket.deleted += n(row.deleted_count);
    bucket.bytes += n(row.byte_size);
    bucket.attachments += n(row.attachments);
    if (row.kind === 'task') bucket.tasks += n(row.row_count);
    if (row.kind === 'focus') bucket.focus += n(row.row_count);
    if (row.last_updated && (!bucket.lastUpdated || row.last_updated > bucket.lastUpdated)) {
      bucket.lastUpdated = row.last_updated;
    }
  }

  const changesBySpace = new Map(changeRows.map((row) => [
    String(row.space_id),
    { changes: n(row.row_count), bytes: n(row.byte_size), lastSeq: n(row.last_seq) },
  ]));
  const devicesBySpace = new Map(deviceRows.map((row) => [
    String(row.space_id),
    { devices: n(row.device_count), lastSeen: n(row.last_seen) },
  ]));
  const tokensBySpace = new Map(tokenRows.map((row) => [
    String(row.space_id),
    { tokens: n(row.token_count), active: n(row.active_count), lastUsed: n(row.last_used) },
  ]));
  const gcBySpace = new Map(gcRows.map((row) => [String(row.space_id), n(row.pending_count)]));

  const deviceListBySpace = new Map<string, any[]>();
  for (const row of deviceDetailRows) {
    const key = String(row.space_id);
    if (!deviceListBySpace.has(key)) deviceListBySpace.set(key, []);
    deviceListBySpace.get(key)!.push({
      id: row.id,
      name: row.name || '未命名设备',
      lastSeq: n(row.last_seq),
      lastSeen: n(row.last_seen),
      revoked: n(row.has_revoked) === 1,
      current: false,
    });
  }

  const accounts = accountRows.map((row) => {
    const spaceId = String(row.space_id);
    const space = spaceById.get(spaceId);
    const rec = recordsBySpace.get(spaceId)
      ?? { records: 0, done: 0, deleted: 0, bytes: 0, attachments: 0, tasks: 0, focus: 0, lastUpdated: null };
    const chg = changesBySpace.get(spaceId) ?? { changes: 0, bytes: 0, lastSeq: 0 };
    const dev = devicesBySpace.get(spaceId) ?? { devices: 0, lastSeen: 0 };
    const tok = tokensBySpace.get(spaceId) ?? { tokens: 0, active: 0, lastUsed: 0 };
    return {
      username: row.username,
      email: row.email || '',
      note: String(row.note ?? ''),
      test: isTestAccount(row.username, row.email),
      emailVerified: n(row.email_verified) === 1,
      createdAt: n(row.created_at),
      spaceId,
      spaceName: space?.name || '（空间已删除）',
      spaceCreatedAt: n(space?.created_at),
      spaceExists: Boolean(space),
      records: rec.records,
      tasks: rec.tasks,
      focus: rec.focus,
      done: rec.done,
      deleted: rec.deleted,
      bytes: rec.bytes,
      attachments: rec.attachments,
      lastUpdated: rec.lastUpdated || null,
      changes: chg.changes,
      changesBytes: chg.bytes,
      lastSeq: chg.lastSeq,
      devices: dev.devices,
      tokens: tok.tokens,
      activeTokens: tok.active,
      revokedTokens: Math.max(0, tok.tokens - tok.active),
      lastActive: Math.max(dev.lastSeen, tok.lastUsed),
      pendingBlobDeletes: gcBySpace.get(spaceId) ?? 0,
      deviceList: deviceListBySpace.get(spaceId) ?? [],
    };
  });

  const boundSpaceIds = new Set(accountRows.map((row) => String(row.space_id)));
  const orphanSpaces = spaceRows
    .filter((row) => !boundSpaceIds.has(String(row.id)))
    .map((row) => {
      const key = String(row.id);
      const rec = recordsBySpace.get(key) ?? { records: 0, bytes: 0 };
      const dev = devicesBySpace.get(key) ?? { devices: 0, lastSeen: 0 };
      return {
        spaceId: key,
        name: row.name || '未命名空间',
        createdAt: n(row.created_at),
        records: rec.records,
        bytes: rec.bytes,
        devices: dev.devices,
        lastActive: Math.max(dev.lastSeen, tokensBySpace.get(key)?.lastUsed ?? 0),
      };
    });

  const sum = (key: string, source: any[]) => source.reduce((acc, row) => acc + n(row[key]), 0);
  const recordsBytes = sum('bytes', accounts) + orphanSpaces.reduce((a, s) => a + n(s.bytes), 0);
  const changesBytes = changeRows.reduce((acc, row) => acc + n(row.byte_size), 0);

  return json({
    ok: true,
    version: 1,
    generatedAt: Date.now(),
    server: {
      url: (env.SYNC_ORIGIN ?? 'https://sync.ykp957.xyz').trim(),
      online: true,
      latencyMs: 0,
    },
    config: {
      databaseName: env.PANEL_DB_NAME ?? 'qingdan-sync',
      databaseId: '',
      bucketName: env.PANEL_BUCKET ?? 'qingdan-attachments',
      region: '',
    },
    summary: {
      accounts: accounts.length,
      testAccounts: accounts.filter((a) => a.test).length,
      spaces: spaceRows.length,
      devices: sum('device_count', deviceRows),
      records: sum('records', accounts) + orphanSpaces.reduce((a, s) => a + n(s.records), 0),
      changes: sum('row_count', changeRows),
      tokensTotal: sum('token_count', tokenRows),
      tokensActive: sum('active_count', tokenRows),
      recordsBytes,
      changesBytes,
      payloadBytes: recordsBytes + changesBytes,
      attachments: sum('attachments', accounts),
      pendingBlobDeletes: sum('pending_count', gcRows),
      dbBytes: 0,
      dbTables: spaceRows.length ? 0 : 0,
      dbRegion: '',
    },
    accounts,
    orphanSpaces,
    analytics7d: null,
    quota: null,
  });
}

// ---------------------------------------------------------------- 取消订单

/**
 * POST /billing/cancel —— 作废一笔还没核销的订单。
 *
 * 状态写 `expired` 而不是 `canceled`：App 的 `BillingOrder.isClosed` 只认
 * `expired`，写别的值用户购买页会以为这单还能付。和本机面板同一口径。
 */
export async function handleCancel(req: Request, env: PanelEnv): Promise<Response> {
  const body = await req.json().catch(() => ({})) as { orderId?: string };
  const id = String(body.orderId ?? '').trim();
  if (!id) return json({ error: '缺少订单号' }, 400);

  const claim = await env.DB.prepare(
    "UPDATE orders SET status = 'expired' WHERE id = ? AND status IN ('pending','submitted')",
  )
    .bind(id)
    .run();

  if (!(claim.meta?.changes ?? 0)) {
    const row = await env.DB.prepare('SELECT status FROM orders WHERE id = ?').bind(id).first<{ status: string }>();
    if (!row) return json({ error: '没有这个订单' }, 404);
    return json({ error: `这单已经是「${row.status}」，不能再取消` }, 409);
  }

  return json({ ok: true, version: 1, id, status: 'expired' });
}

/** 供 index.ts 判断「这是不是面板域名」。 */
export function isPanelRequest(url: URL, panelHosts: string[]): boolean {
  return panelHosts.includes(url.hostname.toLowerCase());
}

export { PERMANENT_UNTIL, GRACE_DAYS, DAY_MS };
