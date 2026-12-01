/**
 * 朝暮Todo 云同步服务端。
 *
 * 只做三件事：接收本地变更、按版本戳裁决冲突、按序号吐增量。
 * 不解析任务语义 —— 客户端传上来的 `payload` 是什么就存什么，
 * 这样以后加字段、改排序规则都不用动服务端。
 *
 * 数据隔离靠 `space_id`：一个同步码对应一个 space，所有查询都带它。
 */

export interface Env {
  DB: D1Database;
}

/** 客户端推上来的一条变更。 */
interface IncomingChange {
  kind: string;
  id: string;
  rev: string;
  deleted?: boolean;
  payload?: unknown;
}

interface PushBody {
  deviceId?: string;
  lastSeq?: number;
  changes?: IncomingChange[];
}

/** 服务端已有的一行（冲突时回给客户端）。 */
interface StoredRecord {
  id: string;
  rev: string;
  payload: string;
  deleted: number;
}

const MAX_CHANGES_PER_PUSH = 100;
const MAX_PULL_LIMIT = 500;
const MAX_PULL_DEFAULT = 200;

/** 变更流至少保留这么多条，保证新设备全量拉完之后还能接上增量。 */
const KEEP_MIN_CHANGES = 500;

const json = (data: unknown, status = 200): Response =>
  new Response(JSON.stringify(data), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
    },
  });

/** 同步码 → space_id。空串表示认证失败。 */
async function authenticate(req: Request, env: Env): Promise<string> {
  const header = req.headers.get('authorization') ?? '';
  if (!header.toLowerCase().startsWith('bearer ')) return '';
  const token = header.slice(7).trim();
  if (!token) return '';

  // 同步码本身是高熵随机串，SHA-256 足够，不需要 bcrypt/argon2
  // （那种算法是为低熵口令设计的，在这里只会拖慢每次请求）。
  const hash = await sha256Hex(token);
  const row = await env.DB.prepare('SELECT id FROM spaces WHERE token_hash = ?')
    .bind(hash)
    .first<{ id: string }>();
  return row?.id ?? '';
}

async function sha256Hex(text: string): Promise<string> {
  const data = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest('SHA-256', data);
  return [...new Uint8Array(digest)]
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

/** HLC 是定长格式，字典序就是时间序，直接比字符串。 */
function isNewer(a: string, b: string): boolean {
  return a > b;
}

async function maxSeq(env: Env, spaceId: string): Promise<number> {
  const row = await env.DB.prepare(
    'SELECT COALESCE(MAX(seq), 0) AS s FROM changes WHERE space_id = ?',
  )
    .bind(spaceId)
    .first<{ s: number }>();
  return row?.s ?? 0;
}

async function touchDevice(
  env: Env,
  spaceId: string,
  deviceId: string,
  lastSeq: number,
): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO devices (space_id, id, last_seq, last_seen) VALUES (?, ?, ?, ?)
     ON CONFLICT(space_id, id) DO UPDATE SET
       last_seq = MAX(devices.last_seq, excluded.last_seq),
       last_seen = excluded.last_seen`,
  )
    .bind(spaceId, deviceId, lastSeq, Date.now())
    .run();
}

/** GET /sync/pull?since=<seq>&limit=<n> */
async function handlePull(url: URL, env: Env, spaceId: string): Promise<Response> {
  const since = Number(url.searchParams.get('since') ?? '0') || 0;
  const limit = Math.min(
    Number(url.searchParams.get('limit') ?? `${MAX_PULL_DEFAULT}`) ||
      MAX_PULL_DEFAULT,
    MAX_PULL_LIMIT,
  );

  const { results } = await env.DB.prepare(
    `SELECT seq, kind, id, rev, payload, deleted
       FROM changes
      WHERE space_id = ? AND seq > ?
      ORDER BY seq ASC
      LIMIT ?`,
  )
    .bind(spaceId, since, limit)
    .all<{
      seq: number;
      kind: string;
      id: string;
      rev: string;
      payload: string;
      deleted: number;
    }>();

  const items = results.map((row) => ({
    seq: row.seq,
    kind: row.kind,
    id: row.id,
    rev: row.rev,
    deleted: row.deleted === 1,
    payload: parsePayload(row.payload),
  }));

  const nextSeq = items.length > 0 ? items[items.length - 1].seq : since;
  return json({
    version: 1,
    changes: items,
    nextSeq,
    hasMore: items.length === limit,
  });
}

/** POST /sync/push */
async function handlePush(req: Request, env: Env, spaceId: string): Promise<Response> {
  let body: PushBody;
  try {
    body = (await req.json()) as PushBody;
  } catch {
    return json({ error: 'invalid json' }, 400);
  }

  const deviceId = String(body.deviceId ?? '').trim();
  if (!deviceId) return json({ error: 'deviceId required' }, 400);

  // 先滤掉缺字段的行再分组：脏数据不该让后面按 kind 分组时拿到 undefined。
  const incoming = (body.changes ?? [])
    .filter((change) => change && change.kind && change.id)
    .slice(0, MAX_CHANGES_PER_PUSH);
  if (incoming.length === 0) {
    await touchDevice(env, spaceId, deviceId, Number(body.lastSeq ?? 0) || 0);
    return json({
      version: 1,
      accepted: [],
      conflicts: [],
      lastSeq: await maxSeq(env, spaceId),
    });
  }

  // 一次把这些行在服务端的现有版本取出来，避免逐条查询。
  const stored = new Map<string, StoredRecord>();
  for (const kind of new Set(incoming.map((c) => c.kind))) {
    const ids = [...new Set(incoming.filter((c) => c.kind === kind).map((c) => c.id))];
    if (ids.length === 0) continue;
    const placeholders = ids.map(() => '?').join(',');
    const { results } = await env.DB.prepare(
      `SELECT id, rev, payload, deleted
         FROM records
        WHERE space_id = ? AND kind = ? AND id IN (${placeholders})`,
    )
      .bind(spaceId, kind, ...ids)
      .all<StoredRecord>();
    for (const row of results) stored.set(`${kind}:${row.id}`, row);
  }

  const accepted: string[] = [];
  const conflicts: unknown[] = [];
  const statements: D1PreparedStatement[] = [];

  for (const change of incoming) {
    const kind = String(change.kind ?? '');
    const id = String(change.id ?? '');
    const rev = String(change.rev ?? '');
    if (!kind || !id || !rev) continue;

    const existing = stored.get(`${kind}:${id}`);
    // 服务端已有同版本或更新的数据：不覆盖，把服务端那份回给客户端去合并。
    if (existing && !isNewer(rev, existing.rev)) {
      conflicts.push({
        kind,
        id,
        rev: existing.rev,
        deleted: existing.deleted === 1,
        payload: parsePayload(existing.payload),
      });
      continue;
    }

    const payload = JSON.stringify(change.payload ?? {});
    const deleted = change.deleted ? 1 : 0;

    statements.push(
      env.DB.prepare(
        `INSERT INTO records (space_id, kind, id, rev, payload, deleted)
         VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT(space_id, kind, id) DO UPDATE SET
           rev = excluded.rev,
           payload = excluded.payload,
           deleted = excluded.deleted`,
      ).bind(spaceId, kind, id, rev, payload, deleted),
    );
    statements.push(
      env.DB.prepare(
        `INSERT INTO changes (space_id, kind, id, rev, payload, deleted)
         VALUES (?, ?, ?, ?, ?, ?)`,
      ).bind(spaceId, kind, id, rev, payload, deleted),
    );
    accepted.push(id);
  }

  // D1 的 batch 是一个事务：要么全进去，要么全不进。
  if (statements.length > 0) await env.DB.batch(statements);

  await touchDevice(env, spaceId, deviceId, Number(body.lastSeq ?? 0) || 0);

  return json({
    version: 1,
    accepted,
    conflicts,
    lastSeq: await maxSeq(env, spaceId),
  });
}

/** GET /sync/status */
async function handleStatus(env: Env, spaceId: string): Promise<Response> {
  const [records, changes, devices] = await Promise.all([
    env.DB.prepare('SELECT COUNT(*) AS n FROM records WHERE space_id = ?')
      .bind(spaceId)
      .first<{ n: number }>(),
    env.DB.prepare('SELECT COUNT(*) AS n FROM changes WHERE space_id = ?')
      .bind(spaceId)
      .first<{ n: number }>(),
    env.DB.prepare('SELECT COUNT(*) AS n FROM devices WHERE space_id = ?')
      .bind(spaceId)
      .first<{ n: number }>(),
  ]);
  return json({
    version: 1,
    records: records?.n ?? 0,
    changes: changes?.n ?? 0,
    devices: devices?.n ?? 0,
    lastSeq: await maxSeq(env, spaceId),
  });
}

/** payload 存的是 JSON 字符串；解析失败就原样返回，别让一行坏数据拖垮整次拉取。 */
function parsePayload(raw: string): unknown {
  try {
    return JSON.parse(raw);
  } catch {
    return raw;
  }
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url);

    // 浏览器里手测时用得上；App 是原生请求，不依赖 CORS。
    if (req.method === 'OPTIONS') {
      return new Response(null, {
        status: 204,
        headers: {
          'access-control-allow-origin': '*',
          'access-control-allow-headers': 'authorization, content-type',
          'access-control-allow-methods': 'GET, POST, OPTIONS',
          'access-control-max-age': '86400',
        },
      });
    }

    const spaceId = await authenticate(req, env);
    if (!spaceId) return json({ error: 'unauthorized' }, 401);

    if (req.method === 'GET' && url.pathname === '/sync/pull') {
      return handlePull(url, env, spaceId);
    }
    if (req.method === 'POST' && url.pathname === '/sync/push') {
      return handlePush(req, env, spaceId);
    }
    if (req.method === 'GET' && url.pathname === '/sync/status') {
      return handleStatus(env, spaceId);
    }
    if (url.pathname === '/') {
      return json({ service: 'qingdan-sync', version: 1 });
    }
    return json({ error: 'not found' }, 404);
  },

  /**
   * 每天压缩变更流。
   *
   * `changes` 会随每次写入增长，但客户端只需要「自己 lastSeq 之后」的部分。
   * 取所有设备里最小的 lastSeq 作为安全水位，只删这之前的 ——
   * 还在同步的设备不会因为压缩而漏数据。
   */
  async scheduled(_event: ScheduledEvent, env: Env): Promise<void> {
    const { results: spaces } = await env.DB.prepare('SELECT id FROM spaces').all<{
      id: string;
    }>();

    for (const space of spaces) {
      const minRow = await env.DB.prepare(
        'SELECT COALESCE(MIN(last_seq), 0) AS s FROM devices WHERE space_id = ?',
      )
        .bind(space.id)
        .first<{ s: number }>();
      const maxRow = await env.DB.prepare(
        'SELECT COALESCE(MAX(seq), 0) AS s FROM changes WHERE space_id = ?',
      )
        .bind(space.id)
        .first<{ s: number }>();

      const safe = Math.min(minRow?.s ?? 0, (maxRow?.s ?? 0) - KEEP_MIN_CHANGES);
      if (safe > 0) {
        await env.DB.prepare('DELETE FROM changes WHERE space_id = ? AND seq <= ?')
          .bind(space.id, safe)
          .run();
      }
    }
  },
};
