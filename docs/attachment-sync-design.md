# 笔记图片云同步 · 设计方案与改动清单

> 状态：**已上线**（0.17.0，客户端与服务端均已落地；R2 桶与 Worker 于 2026-12-02 部署）
>
> 目标版本：0.17.0（新增能力，不只是修 bug，按 minor 走）
>
> 涉及端：Flutter 客户端 + Cloudflare Worker 服务端

---

## 1. 一句话方案

**图片字节存 R2，走独立的 blob 通道；笔记正文继续走现有的 LWW 同步，正文就是图片清单。**

不需要给 `records` 加 kind、不需要改 `sync_codec.dart`、不需要加触发器、不需要给附件表加 `rev`。
服务端多一个「按 id 存/取一个二进制对象」的路由，客户端多一个上传队列和一个按需下载器。

---

## 2. 为什么可以这么简单（三个已存在的有利条件）

| 条件 | 位置 | 带来的结论 |
|---|---|---|
| 文件名 = 客户端生成的 uuid，写入后永不改名 | [note_attachments.dart:47](../lib/data/note_attachments.dart#L47) | 图片天然内容不可变 → **不需要 HLC / LWW / 冲突裁决**，重传重下都幂等 |
| 正文里写 `![](attachments/<id>.jpg)` 相对路径 | [note_attachments.dart:79](../lib/data/note_attachments.dart#L79) | **正文就是清单**，「这台设备需要哪些图」可从正文推出来，不需要同步元数据 |
| 渲染只认文件，附件表只做统计/清理 | [note_view.dart:416](../lib/features/tasks/widgets/note_view.dart#L416)、[task_repository.dart:451](../lib/data/task_repository.dart#L451) | 附件表不是权威数据源 → 可以完全不让它参与同步 |

---

## 3. 明确不做的事（以及为什么）

| 不做 | 原因 |
|---|---|
| 图片字节进 D1 | D1 单行上限 2MB、单条 SQL 100KB、查询结果 50MB、免费库 500MB。一张 300KB 的图 base64 后 400KB，`pull` 一次 200 条就会撑爆响应；移动网络也不可接受 |
| 给附件加 `kind='attachment'` 走 changes 流 | 正文已经携带了全部必要信息，加了只会让变更流变胖、让 `pull` 变慢 |
| 给 `Attachments` 表加 `rev` / 墓碑列 | 图片不参与版本裁决，这些列没有读者 |
| 云端「立刻」删除图片 | 删除动作本身要传播，立即删会让还没同步到的设备看到空图。改成登记后延迟 7 天执行（见 §9.3） |
| 在 Worker 里做图片转码/缩放 | 免费计划 CPU 只有 10ms，`image` 那套解码缩放搬上去必然 1102；压缩继续留在客户端 isolate |
| 端到端加密 | 现在 D1 里的 payload 就是明文，图片单独加密只会造成「一半加密一半不加密」的错觉，没有实际收益 |

---

## 4. 数据流

### 4.1 插入一张图（上传）

```
用户选图
  → NoteAttachments.save()            压缩落盘 attachments/<id>.jpg（已有）
  → task_repository.addAttachment()   写 attachments 行（已有）
  → 正文插入 ![](attachments/<id>.jpg)（已有）
  → 【新增】attachmentUploads 入队
  → 【新增】后台 drain：PUT /blob/<id>
```

- 上传与「保存笔记」**解耦**：图落盘就入队，不等用户保存正文。这样即使用户改完又取消，图已经在云上了（多一个无害的孤儿对象，比丢图好）。
- 正文照常由 `sync_queue` 触发推送，和现在完全一样。

### 4.2 打开一篇带图的笔记（下载）

```
task_note_page 打开
  → 解析正文引用 referencedFiles(markdown)
  → 逐个检查本地文件是否存在
  → 【新增】缺失的进下载队列，限并发 2
  → GET /blob/<id> → 写 attachments/<id>.jpg → evict + setState
```

- 先渲染后下载：正文文字立刻显示，图片位显示「加载中…」（占位已存在，见 [note_view.dart:475](../lib/features/tasks/widgets/note_view.dart#L475)）。
- 逐张落地、逐张刷新，不做「全部下完再显示」。
- 下载失败的那张，占位从「加载中…」变成可点按的「图片缺失 · 点按重试」，不要静默失败。用户不点就等下次打开笔记时自动再试一次。

### 4.3 换设备 / 重装（全量恢复）

不需要额外逻辑：拉完任务 → 打开笔记 → 按需下载。
**不做「登录后全量预下载」**：几百张图会把首次启动拖成几分钟，而且大部分图用户根本不会再打开。

### 4.4 删除一张图

```
用户从正文删掉 ![](attachments/x.jpg)
  → 保存笔记 → saveNoteMarkdown（已有）
  → 正文 rev 更新、推到云端（已有）
  → 另一台设备拉到新正文，不再引用 x.jpg（已有）
  → 本机 _collectOrphans（已有，但要改，见 §9）
```

云端 R2 里的 `x.jpg` 不会立刻删，而且「从正文删引用」这条路径上有**两层延迟**：

1. **本机**：过 7 天宽限期才删文件、并上报云端。防的是「手滑删掉那行引用，过两天又想加回来」。
2. **云端**：收到上报后再等 7 天执行。防的是「另一台设备还没同步到新正文，正在用这张图」。

**彻底删除任务不走这条慢路**：用户在弹窗里已经确认过「无法再恢复」，本机立即删、立即上报，云端 7 天后执行。
两种入口的差别就是「有没有明确表达过不要了」。

---

## 5. 服务端改动

### 5.1 wrangler.toml

```toml
[[r2_buckets]]
binding = "BLOBS"
bucket_name = "qingdan-attachments"
```

创建桶（一次性）：

```powershell
cd todo\worker
npx wrangler r2 bucket create qingdan-attachments
```

> 桶必须**私有**，不开 public access、不绑自定义域名。所有读写都经过 Worker 鉴权。

### 5.2 Env 类型

```ts
export interface Env {
  DB: D1Database;
  BLOBS: R2Bucket;   // 新增
  // ...其余不变
}
```

### 5.3 新增 4 个路由（含 1 个能力探测）

| 方法 | 路径 | 作用 | 成功响应 |
|---|---|---|---|
| GET | `/blob` | **能力探测**：老服务端没有这条路由 | `200 {"blobs":true,"version":1}` |
| PUT | `/blob/:id` | 上传，覆盖写 | `201 {"id":"...","size":123456}` |
| GET | `/blob/:id` | 下载 | `200` 字节流，`Content-Type: image/jpeg` |
| HEAD | `/blob/:id` | 存在性检查 | `200` + `Content-Length` / `404` |
| POST | `/blob/gc` | 登记延迟删除（见 §9.3） | `200 {"scheduled":3}` |

能力探测接口不是可选项：客户端要能区分「这个服务端不支持图片」和「这张图不存在」（见 §7.2）。
靠 404 响应体里的 `not_found` / `not found` 去猜太脆弱，一个显式端点最稳。

**key 由服务端拼，客户端只给 id**：

```ts
const blobKey = (spaceId: string, id: string) => `s/${spaceId}/${id}.jpg`;
```

这样做的好处：客户端不持有 `spaceId`（现在 `SyncConfig` 里确实没有，见 [sync_store.dart:27](../lib/data/sync_store.dart#L27)），也无法伪造别的空间前缀 —— **越权在结构上就不可能**，不依赖字符串校验。

**id 必须校验**，防路径穿越：

```ts
const BLOB_ID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
```

### 5.4 路由注册位置

在 [index.ts:2021](../worker/src/index.ts#L2021) 拿到 `auth` 之后插入（必须走鉴权）：

```ts
// 能力探测：客户端据此决定要不要开图片同步。
if (req.method === 'GET' && url.pathname === '/blob') {
  return json({ blobs: true, version: 1 });
}

// 延迟删除登记。注意必须排在下面那条正则之前 —— 否则 "gc" 会被当成
// 一个非法的 attachment id，落到 400 bad_id。
if (req.method === 'POST' && url.pathname === '/blob/gc') {
  return handleBlobGc(req, env, auth.spaceId);
}

const blobMatch = /^\/blob\/([^/]+)$/.exec(url.pathname);
if (blobMatch) {
  if (req.method === 'PUT') return handleBlobPut(req, env, auth.spaceId, blobMatch[1]);
  if (req.method === 'GET') return handleBlobGet(env, auth.spaceId, blobMatch[1]);
  if (req.method === 'HEAD') return handleBlobHead(req, env, auth.spaceId, blobMatch[1]);
  return json({ error: 'method_not_allowed' }, 405);
}
```

CORS 的 `access-control-allow-methods` 要补上 `PUT`（[index.ts:1987](../worker/src/index.ts#L1987)）。

### 5.5 handler 实现要点

**PUT**

```ts
async function handleBlobPut(req, env, spaceId, id) {
  if (!BLOB_ID_RE.test(id)) return json({ error: 'bad_id' }, 400);
  const length = Number(req.headers.get('content-length') ?? '0');
  const MAX_IMAGE_BYTES = 8 * 1024 * 1024;
  if (length <= 0) return json({ error: 'length_required' }, 411);
  if (length > MAX_IMAGE_BYTES) return json({ error: 'too_large' }, 413);

  const obj = await env.BLOBS.put(blobKey(spaceId, id), req.body, {
    httpMetadata: { contentType: 'image/jpeg' },
  });
  return json({ id, size: obj?.size ?? length }, 201);
}
```

注意：
- `put()` 的 body 若是 `ReadableStream`，**长度必须已知**。客户端 PUT 字节时会带 `Content-Length`，所以 `req.body` 可用；若被 chunked 化则会抛 `TypeError`，因此要显式校验 `content-length`（上面已做，缺了返回 411 而不是 500）。
- 不做 `md5`/`sha256` 校验：客户端压缩后字节已经确定，且 uuid 不变，重传覆盖是安全的。
- 单次 PUT 上限 8MB 是自定的保险值（实际图 200~400KB）。

**GET**

```ts
// 不带 req：一期不做 Range，用不上请求头。将来加 Range 时再把 req 引进来。
async function handleBlobGet(env, spaceId, id) {
  if (!BLOB_ID_RE.test(id)) return json({ error: 'bad_id' }, 400);
  const obj = await env.BLOBS.get(blobKey(spaceId, id));
  if (!obj) return json({ error: 'not_found' }, 404);
  const headers = new Headers();
  obj.writeHttpMetadata(headers);
  headers.set('etag', obj.httpEtag);
  headers.set('cache-control', 'private, max-age=604800, immutable');
  return new Response(obj.body, { headers });
}
```

- **流式返回** `obj.body`，不要 `await obj.arrayBuffer()`：一是省内存，二是免费计划 128MB/isolate。
- 一期不做 `Range`。图片全量 300KB，一字节范围请求没有收益，反而多一条错误路径（R2 的不可满足 range 会抛 10039）。

**HEAD**：`env.BLOBS.head(key)`，有则返回 200 + `Content-Length: obj.size`，无则 404。

### 5.6 注销账号：R2 里的图必须一起清

这是全部改动里**隐私要求最高**的一处。用户点「注销账号」，期望的是「我在这个服务上什么都没留下」。
如果只删 D1 里那 10 张表、R2 里的截图还在，那就是一次隐私事故 —— 而且用户永远看不到、也无从发现。

#### 顺序陷阱：不要「先删 R2、再删账号」

直觉上会想「先把图删干净，再删账号」。这个顺序会产生一个更糟的中间态：

> R2 删到一半、Worker 挂了 → 图没了，但账号还在。
> 用户如果这时候放弃注销，就白丢了图；如果重试，又要等一整轮删图。

正确做法是：**把「登记清理」放进注销的那个事务里**，让「注销成功」和「清理一定会发生」原子地绑在一起。

#### 做法：注销只登记，清理交给 cron

在 [index.ts:1891](../worker/src/index.ts#L1891) 的 `env.DB.batch([...])` **头部**加两条：

```ts
await env.DB.batch([
  // ① 登记：这个空间的图片要清掉。cron 会按 space_id 前缀去删。
  env.DB.prepare(
    'INSERT OR REPLACE INTO blob_purge (space_id, created_at) VALUES (?, ?)',
  ).bind(auth.spaceId, Date.now()),
  // ② 顺带清掉这个空间在「延迟删除队列」里的残留行
  env.DB.prepare('DELETE FROM blob_gc WHERE space_id = ?').bind(auth.spaceId),

  // ↓ 以下是现有的 10 条，一条都不动
  env.DB.prepare('DELETE FROM tokens WHERE space_id = ?').bind(auth.spaceId),
  env.DB.prepare('DELETE FROM records WHERE space_id = ?').bind(auth.spaceId),
  // ...
]);
```

D1 的 `batch()` 是事务：要么 12 条全成功，要么全失败。
所以「注销返回成功」一定伴随「清理任务已登记」，**不存在漏登记的可能** —— 这正是把登记塞进同一个 batch 的唯一理由。

#### 兜底表

```sql
CREATE TABLE IF NOT EXISTS blob_purge (
  space_id   TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL
);
```

这张表不需要 `cursor` 字段：删到一半失败就整轮重来（`list` 下次只返回剩下的，天然幂等）。

#### cron 执行（优先级高于 `blob_gc`）

挂在已有的每日 cron 上，**先处理注销、再处理单张延迟删除**——注销的隐私诉求更强：

```ts
// 注销清理：一次只处理 1 个空间，把 subrequest 预算全给它
const due = await env.DB.prepare(
  'SELECT space_id FROM blob_purge ORDER BY created_at ASC LIMIT 1',
).all();

for (const row of due.results) {
  const prefix = `s/${row.space_id}/`;
  let cursor: string | undefined;
  let cleaned = false;
  try {
    do {
      const listed = await env.BLOBS.list({ prefix, cursor, limit: 1000 });
      if (listed.objects.length) {
        await env.BLOBS.delete(listed.objects.map((o) => o.key)); // 单次 ≤1000
      }
      cursor = listed.truncated ? listed.cursor : undefined;
    } while (cursor);
    cleaned = true;
  } catch {
    // 网络抖动之类：留着这行，明天再来。删到一半也无所谓，list 会接着返回剩下的。
  }
  if (cleaned) {
    await env.DB.prepare('DELETE FROM blob_purge WHERE space_id = ?')
      .bind(row.space_id).run();
  }
}
```

几个要点：

- `list` 的终止条件用 `truncated`，**不要**用 `objects.length < limit`（官方文档明确警告过）。
- 免费 cron 每次 50 个 subrequest：一个空间约 2 次/千张，理论上能删 2.5 万张图。绝大多数用户是几百到几千张，一轮够。
- **一轮删不完就保留 `blob_purge` 那行**，第二天接着删。绝不「删了一部分就把记录清掉」——那会让剩下的图永远变成孤儿。
- 清完之后这一行才删。所以 `blob_purge` 表本身就是「还有没清完的注销」的台账。

#### 可选增强：让大多数用户当场就干净

上面这套是「注销立即成功、图最迟 24 小时清完」。如果希望点完注销图就没了，可以再加一步，
而且**不影响原子性**——因为这一步放在 batch **之后**：

```ts
// batch 已经执行完：账号和数据都没了。此后图删不删，都不会影响用户。
ctx.waitUntil(purgeSpaceBlobs(env, auth.spaceId, { maxPages: 3 }));
```

`purgeSpaceBlobs` 就是上面 cron 那段循环，加一个页数上限（3 页 = 3000 张）；
删干净后顺手 `DELETE FROM blob_purge`，没删完就留着给 cron。

为什么这个顺序是安全的：此刻账号已经不存在了，所以「删除失败」只剩下一个后果
——图多留一天。绝不会出现「图没了、账号还在」那种需要用户重试才能收拾的状态。
这正是我把同步删图从 batch 之前挪到之后的原因。

成本：`fetch(req, env)` 签名改成 `fetch(req, env, ctx)`；多一个约 20 行的函数。
按 300KB/张算，3000 张以内（≈900MB）的用户当场清完，覆盖绝大多数情况。

#### 界面上要写清楚，不能骗人

注销确认框（[account_security_page.dart](../lib/features/settings/account_security_page.dart)）要加一句。文案按有没有做上面那个增强分两种：

- **做了增强**：「账号和任务会立即删除，云端图片通常几秒内清完，极端情况不超过 24 小时。」
- **没做增强**：「账号和任务会立即删除，云端图片会在 24 小时内清理完成。」

不写这句，用户点完注销会以为图当场就没了。写了，才是诚实的承诺。

> 极端情况：单个账号的图超过约 2.5 万张时，一轮 cron 删不完，会顺延到第二天。
> 按 300KB/张算，2.5 万张已经是 7.5GB，接近免费额度上限，现实中碰不到。

### 5.7 服务端不需要做的事

- 不需要动 `records` / `changes` / `sync/*`。
- 不需要给图片加 kind、不需要让图片进变更流。
- 新表总共两张：`blob_gc`（单张延迟删除，见 §9.3）和 `blob_purge`（注销整空间清理，见 §5.6）。都挂在**现有** cron 上，不需要新增定时任务。

---

## 6. 客户端改动

### 6.1 新增文件

| 文件 | 职责 | 预估行数 |
|---|---|---|
| `lib/data/attachment_blob_client.dart` | blob 的 PUT/GET/HEAD，**不复用 `SyncClient._send`**（见 §7.1） | ~140 |
| `lib/data/attachment_upload_queue.dart` | 队列表读写 + 退避计算 | ~120 |
| `lib/data/attachment_sync.dart` | 对外门面：入队、drain、ensureLocal、统计；底部连同 riverpod provider（本项目惯例） | ~260 |
| `lib/features/tasks/attachment_download_controller.dart` | 页面级下载调度（限并发、进度、失败重试） | ~120 |

### 6.2 修改文件

| 文件 | 改什么 |
|---|---|
| [database.dart](../lib/data/database.dart) | 新增 `AttachmentUploads` 表；`schemaVersion` 8 → 9；`onUpgrade` 加 `from < 9` 分支建表 |
| [database.g.dart](../lib/data/database.g.dart) | `build_runner` 重新生成（不手改） |
| [task_note_page.dart:230](../lib/features/tasks/task_note_page.dart#L230) | 插入图片成功后调 `attachmentSync.enqueue(...)` |
| [task_note_page.dart:128](../lib/features/tasks/task_note_page.dart#L128) | `_collectOrphans` 加宽限期判断（见 §9） |
| [note_view.dart](../lib/features/tasks/widgets/note_view.dart) | 新增 `int revision` 参数；`_image` 里给 `Image` 加 `key: ValueKey('$fileName@$revision')` |
| [task_note_page.dart](../lib/features/tasks/task_note_page.dart) | 打开时触发 `ensureLocalAll`，完成后 `setState(revision++)` |
| [trash_page.dart:38](../lib/features/settings/trash_page.dart#L38) | `_purge` / `_empty` 拿到附件列表后，除了本机删除，再调 `POST /blob/gc` 上报云端延迟删除（见 §9.3） |
| [sync_page.dart](../lib/features/settings/sync_page.dart) | 新增「笔记图片」区块：开关、待上传数量/体积、立即上传、清除本地缓存 |
| [sync_controller.dart](../lib/data/sync_controller.dart) | **不改**。图片状态单独开 provider（见 §6.1），不要塞进 `SyncState` —— 那个 `pending` 只数 task/focus，「N 条待同步」的文案会变得说不清 |
| [pubspec.yaml](../pubspec.yaml) | 新增 `connectivity_plus`（判 Wi-Fi）；`uuid` 已有 |
| [changelog.dart](../lib/core/changelog.dart) | 按项目约定补一条 0.17.0 记录 |
| [account_security_page.dart](../lib/features/settings/account_security_page.dart) | 注销确认文案补一句「云端图片会在 24 小时内清理完成」（见 §5.6），不然承诺不诚实 |

### 6.3 新增表结构

```dart
/// 待上传的图片。
///
/// 不复用 [SyncQueue]：那个表的语义是「行级变更」，`_collectLocalChanges`
/// 会把不认识的 kind 直接跳过（sync_service.dart:286），混进去只会污染
/// 「N 条待同步」的计数，还容易在排查时看错。
class AttachmentUploads extends Table {
  /// 附件 id，同时也是云端对象名。
  TextColumn get id => text()();

  /// attachments/ 下的文件名（含扩展名），上传时拼路径用。
  TextColumn get fileName => text()();

  IntColumn get byteSize => integer()();

  /// 失败次数，用于指数退避。
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  /// 早于这一刻不重试。
  DateTimeColumn get nextTryAt => dateTime()();

  DateTimeColumn get queuedAt => dateTime()();

  /// 最近一次失败原因，设置页展示一行。
  TextColumn get lastError => text().withDefault(const Constant(''))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
```

> 图片成功上传后**从表里删掉**，不留「已传」记录。判断云端有没有用 HEAD，不需要本地台账 —— 台账会和云端漂移，而 HEAD 是权威。

### 6.4 API 形状

```dart
class AttachmentSync {
  /// 插入/覆盖一张待传图。已存在则把 nextTryAt 提前（用户手动重试）。
  Future<void> enqueue(Attachment a);

  /// 消费队列。force=true 时忽略 Wi-Fi 限制和退避（用户点「立即上传」时用）。
  Future<UploadStats> drain({bool force = false});

  /// 队列概况，设置页用。
  Future<UploadStats> stats();

  /// 确保这张图在本地。返回 true 表示可直接渲染。
  /// 已存在 → 立即 true；云端 404 → false 且标记「缺失」；网络错 → false 且进重试。
  Future<bool> ensureLocal(String fileName);

  /// 页面级批量：按正文引用把所有缺失的图拉下来，限并发 2。
  Future<void> ensureLocalAll(String markdown, {void Function()? onEach});
}
```

---

## 7. 关键实现细节（这些点错了功能就是「坏的」）

### 7.1 不能复用 `SyncClient._send`

[sync_client.dart:660](../lib/data/sync_client.dart#L660) 的 `_send` 有三处硬编码假设：强制 `jsonDecode` 响应、固定 `Content-Type: application/json`、把 404 翻译成「服务地址不对：找不到同步接口」。

上传/下载要的是字节流和「404 就是没有这张图」，语义完全不同。**必须在 `attachment_blob_client.dart` 里另写一套**，但可以复用同一个 `http.Client`（keep-alive 对 Cloudflare 那几百毫秒握手很关键，见 [sync_client.dart:285](../lib/data/sync_client.dart#L285)）。

### 7.2 「服务端不支持」要静默降级

用户可能连的是别人部署的老 Worker，没有 `/blob` 路由 —— 请求会落到 [index.ts:2063](../worker/src/index.ts#L2063) 的 `return json({ error: 'not found' }, 404)`。

客户端必须能区分两种 404：

| 情况 | 判定 | 客户端行为 |
|---|---|---|
| 服务端不支持图片 | `GET /blob` 返回 404（或非 `{blobs:true}`） | **关掉图片同步**，界面显示「当前服务地址不支持图片同步」，不上传、不报错、不进重试 |
| 这张图不存在 | `HEAD /blob/<id>` 返回 404 | 只是这一张没有，可重试，不影响其他图 |

探测结果要缓存（内存 + 设置页状态即可），不要每张图都探一次。

这个降级不做，老部署的用户会看到满屏「同步失败」。

### 7.3 渲染刷新：`FileImage` 的缓存坑

`Image` widget 在 `didUpdateWidget` 时用 `==` 比较新旧 `ImageProvider`，而 `FileImage` 的 `==` 只比 path 和 scale。所以「同一个文件先不存在、后存在」时，`setState` 重建 widget **不会**重新读盘，会一直显示「图片缺失」。

三个可选解法，按推荐度排序：

1. **给 `Image` 加会变的 key**（推荐）：`key: ValueKey('$fileName@$revision')`，页面在下载完成后 `revision++`。最确定，不依赖 ImageCache 内部行为。
2. `await imageCache.evict(FileImage(file))` 之后再换 key —— evict 单独用不够，仍需 key 变化。
3. 下载完直接持 `Uint8List` 用 `MemoryImage` —— 内存开销大（一篇 20 张图 = 6MB），不推荐。

### 7.4 上传队列的退避与网络策略

```
attempts:  0   1    2    3    4    5+
等待:     即时 30s  2m   10m  1h   6h（封顶）
```

- 只有移动端限制网络类型：`connectivity_plus` 判 `wifi`/`ethernet` 才自动传，移动网络下列为「等待 Wi-Fi」。**桌面端（Windows/macOS/Linux）不限**，那些环境不会有流量焦虑，加了限制只会让用户以为坏了。
- `force: true`（用户点「立即上传」）时无视网络和退避，但一次只传一张，避免在流量下被一次点掉几十 MB。
- 上传失败不影响正文同步，也不弹错；只在设置页显示「N 张待上传 · M 张失败」。

### 7.5 下载限并发

`ensureLocalAll` 最多 2 个并发（`Future` 池）。原因：
- 免费版 Worker 每请求 50 subrequest，但这是**服务端侧**的限制，客户端并发不受它管；
- 真正的约束是移动网络和内存：20 张图同时 `arrayBuffer` 会瞬时占 6MB+，低端机会抖。

失败的单张进重试（不整体失败），因为一张 404 不该拖垮整页。

### 7.6 单张图的大小与类型

- 客户端只认 `.jpg`（与 `NoteAttachmentBackup._extension` 一致）。
- 上传前校验 `byteSize <= 8MB` 且 `> 0`，超限直接标失败并记原因，别让它无限重试。
- 服务端也校验同一个上限（§5.5），两边都挡，避免只有一边更新时出错。

---

## 8. 兼容与灰度

### 8.1 部署顺序：先服务端、后客户端

- 老客户端不会请求 `/blob`，服务端加了也不受影响 → 服务端可以先上线。
- 新客户端连老服务端 → 走 §7.2 的降级，功能关闭但不报错。

### 8.2 老客户端拉到新数据

现有同步只传 task/focus 两种 kind，图片不新增 kind，所以**老客户端不会 pull 到任何不认识的记录**。唯一变化是笔记正文里会多出 `attachments/<uuid>.jpg` 引用，老客户端会显示「图片缺失」——和它现在的行为一致（老版本本来就不认云端图）。

### 8.3 同一个空间里新旧版本混用

- 新设备上传的图，老设备看不到（不显示，但正文引用仍在，不会丢）。
- 老设备插入的图，新设备能看到（因为图在源设备上，会随该设备升级后补传）。
- **升级后要补传历史图**：`schemaVersion 9` 迁移时把 `attachments` 表里所有行一次性塞进 `attachmentUploads`，否则老用户升级后云端永远缺历史图。
  ```sql
  -- 伪代码：drift 里两个 <now> 用变量绑定（DateTime.now()），不要真的写进 SQL。
  INSERT OR IGNORE INTO attachment_uploads (id, file_name, byte_size, attempts, next_try_at, queued_at, last_error)
  SELECT id, file_name, byte_size, 0, <now>, <now>, '' FROM attachments;
  ```
  这条和 v7 迁移里「老数据一次性入队」是同一个思路（[database.dart:243](../lib/data/database.dart#L243)）。
  注意 `INSERT OR IGNORE` 在这里是安全的（只在迁移时执行一次，不涉及 UPSERT 触发器），不会重现 v7 那个 1555 问题。

---

## 9. 删除语义（本方案最需要想清楚的部分）

### 9.1 现状会在多设备下丢图

[task_note_page.dart:128](../lib/features/tasks/task_note_page.dart#L128) 的 `_collectOrphans` 是「本地登记过的附件」减「正文还引用着的」，差集一律 `File.delete()` + 删库行。

单机正确。多机的坏路径：

> A 和 B 同时编辑同一任务的笔记 → 正文被 LWW 裁决，输的一方（假设 B）的正文被覆盖 → B 刚插入的图 `y.jpg` 在 B 的正文里已经不存在了，但 B 的 `attachments` 表和文件都还在 → B 下次保存笔记 → `y.jpg` 被判成孤儿 → **物理删除**。

图一旦物理删就没了。

而且这不是罕见路径：[task_note_page.dart:147](../lib/features/tasks/task_note_page.dart#L147) 里「从编辑切回预览」就会自动调 `_save`，用户根本没意识到自己在「保存」。所以窗口比想象的宽。所以：

### 9.2 四条规则（第一条几乎不用写代码）

**规则 0：下载端只写文件，不写 `attachments` 表。**
这条不是妥协，而是让删除语义自动变对的关键：

`_collectOrphans` 的差集是「**本机 `attachments` 表里的行**」减「正文引用」。如果不写表，那么在某台设备上：

| 场景 | 该设备的附件表 | 差集 | 结果 |
|---|---|---|---|
| 从没编辑过、只打开看的笔记 | 空 | 空 | 不删任何东西 ✅ |
| B 只插过自己的一张图，正文里还有 A 的图 | 只有 B 那张 | 空（B 那张仍在正文里） | 不删 ✅ |
| B 删掉自己插的图的引用 | 有 B 那张 | 含 B 那张 | 删 B 那张（正确）✅ |
| B 删掉 A 插的图的引用 | 没有 A 那张 | 空 | 不删，文件残留（可接受） |

也就是说：**每台设备只清理自己写的附件**，天然避免误删别人的图。代价是「A 的图被 B 删引用后，B 本地留个孤儿文件」，交给规则 2 的定期清理。

如果哪天为了让下载端也能显示「这张图占多少空间」而给 `attachments` 表补行，这条性质就没了 —— 那时必须严格按「谁写入谁负责删」加一个 `originDeviceId` 列。**一期、二期都不要补行。**

**规则 1：云端「默认不删，彻底删任务时延迟删」。**

分三档，别混在一起：

| 本机动作 | 云端图片 |
|---|---|
| 任务软删（进回收站） | **不删**。回收站是永久的（[trash_page.dart:10](../lib/features/settings/trash_page.dart#L10) 明确不做自动清理），随时可能恢复，恢复回来必须还能看到图 |
| 彻底删除 / 清空回收站 | **立即上报，7 天后执行**（见 §9.3） |
| 从正文删掉某张图的那行引用 | **本机宽限 7 天后上报，云端再等 7 天**（双层延迟，见 §4.4） |

为什么不是立即删：**删除这个动作本身也要传播**。A 彻底删了任务，B 可能还停在「任务存在」的旧状态上（墓碑还没传到），这时 B 打开笔记会看到满屏「图片缺失」；更糟的是 B 若恰好有未推送的编辑让任务复活，图就再也回不来了。7 天窗口把这类情况挡住。

为什么不是永不删：用户点了「无法再恢复」的确认，就该真的释放。也不该让已删除的截图长期留在服务器上。

**规则 2：本地删除加宽限期。**
`_collectOrphans` 只删「`createdAt` 早于 N 天前」的孤儿，N 建议 7。这样冲突窗口内的新图不会被误杀。可以再加一条：本次会话内刚插入的图（内存 Set 记录）永不删除。

**规则 3：本机可以立刻删，延迟只针对云端。**

[trash_page.dart:91](../lib/features/settings/trash_page.dart#L91) 现在是彻底删除任务时连带删文件——**这个不用改**。用户已经确认「无法恢复」，本机立刻释放空间是对的。

真正需要谨慎的只有云端那一份：它要再活 7 天，给还没同步到删除的设备留下载窗口（§9.3）。两件事分开看，就都成立了。

> 规则 2 和规则 3 之间仍有个接缝：`_collectOrphans` 只看本机附件表，而下载来的图（规则 0）不在表里。
> 所以还需要一个独立的 `AttachmentGc`，按「磁盘上的文件」减「全库所有任务正文里引用着的文件名」来扫，
> 否则那些图永远清不掉。它和 `_collectOrphans` 职责不同，别合并。

### 9.3 云端延迟删除：怎么实现

不做「每天扫全库正文找孤儿」——免费版定时任务每次只有 10ms CPU，几千条任务扫不完。
改成「客户端上报 + 云端排队到期删」，分四步，外加一个可配置项：

**① 新建一张小表**（不是新 kind，不进 `changes` 流，不影响任何现有同步逻辑）

```sql
CREATE TABLE IF NOT EXISTS blob_gc (
  space_id     TEXT NOT NULL,
  id           TEXT NOT NULL,
  scheduled_at INTEGER NOT NULL,   -- 到期时间戳，毫秒
  PRIMARY KEY (space_id, id)
);
```

**② 客户端上报**

两种入口的报告时机不同（见 §4.4）：

- **彻底删除任务 / 清空回收站** → 立即上报（用户已经在确认框里表达了「不要了」）；
- **正文里删掉某张图的引用** → 过了本地宽限期再上报（先给「手滑了想加回来」留时间）。

上报内容就是 id 列表：

```
POST /blob/gc   { "ids": ["aaa-...", "bbb-..."] }
```

服务端就是一条 `INSERT OR REPLACE`，`scheduled_at = Date.now() + 7*24*3600*1000`。几乎不耗 CPU。
接口要鉴权（复用 `authenticate` 拿到的 `spaceId`），并校验 id 格式、限制单次条数（比如 200）。

**③ 重新上传即撤销**

`PUT /blob/:id` 成功时顺手 `DELETE FROM blob_gc WHERE space_id = ? AND id = ?`。

这一条是整机制的自愈点：**只要还有设备在用这张图（任务复活、或另一台设备重新补传），它就死不了。** 真正会被删掉的，是「7 天内没有任何设备再碰过」的图。

**④ 挂在已有的每日 cron 上**

[wrangler.toml:20](../worker/wrangler.toml#L20) 已经有 `crons = ["0 3 * * *"]`，在 `scheduled()` 里加一段：

```ts
const due = await env.DB.prepare(
  'SELECT space_id, id FROM blob_gc WHERE scheduled_at <= ? LIMIT 1000'
).bind(Date.now()).all();

if (due.results.length) {
  await env.BLOBS.delete(due.results.map((r) => `s/${r.space_id}/${r.id}.jpg`));
  await env.DB.batch(due.results.map((r) =>
    env.DB.prepare('DELETE FROM blob_gc WHERE space_id = ? AND id = ?')
      .bind(r.space_id, r.id),
  ));
}
```

每批最多 1000 条（R2 单次 delete 上限），一次 list 都不做，10ms 够用。R2 的 `DeleteObject` 本身不计费。

> 这段和 §5.6 的注销清理共用一个 cron。**顺序上注销优先**：注销是用户的明确意愿，
> 而单张延迟删除只是日常打扫，晚一天没人受影响。

> 边界情况：到期那一刻如果正好有设备在下载，会拿到 404 → 走 §7.2 的单张失败重试，不会崩；
> 如果那台设备手上有这张图、而任务还活着，它下次上传就会撤销删除。

**⑤ 延迟天数可配置**

默认 7 天。给一个设置项（同步页二级入口）能改成 1 天或「立即」——在意隐私的用户可以缩短，
不在意同步窗口的用户可以保留默认。**服务端只读客户端给的 `scheduled_at`，规则留在客户端改**，
这样以后调整不用重新部署 Worker。

### 9.4 提供手动清理入口

设置 → 云同步 → 图片 → 「清理云端未引用图片」：
1. `list` 云端对象（Class A，分页）；
2. 和「所有任务正文里仍引用着的文件名」求差集；
3. 列出条目数和体积，让用户确认后再删；
4. 删除前二次确认，并在界面上明说「删了无法恢复」。

默认不自动执行，只作为「历史遗留孤儿」的兜底入口。功能放三期。

---

## 10. 成本与限额核算

| 项目 | 免费额度 | 本方案用量 | 结论 |
|---|---|---|---|
| R2 存储 | 10 GB | 一张 200~400KB，5000 张 ≈ 1.5GB | 够用很久 |
| R2 Class A（写/列表） | 100 万/月 | 每个新图 1 次 PUT | 够 |
| R2 Class B（读/HEAD） | 1000 万/月 | 每张图 1 次 HEAD + 1 次 GET | 够 |
| R2 出站流量 | 免费 | — | 无成本 |
| R2 删除 | 免费（`DeleteObject` 不计费） | 每张图最终删 1 次 | 无成本 |
| Workers 请求 | 10 万/天 | 图片请求与文字同步共用 | 首次换机下 500 张图 = 500 次，仍远低于限额 |
| Workers CPU | 10ms/请求 | 流式转发，几乎不耗 CPU | 可行；**不能在 Worker 里转码** |
| Workers subrequest | 50/请求 | 单请求只做 1 次 R2 操作 | 可行；**批量 HEAD 要分批 ≤20** |
| D1 | 不增加 | 图片不进 D1 | 无影响 |
| D1 写入（鉴权开销） | 10 万行/天 | `authenticate()` 只做 SELECT token，**不写 `last_used_at`**（[index.ts:109](../worker/src/index.ts#L109)） | 图片请求产生 0 次 D1 写入 |

> 最后一行值得单独确认：如果哪天给 `authenticate()` 加上「记录最近使用时间」的写入，
> 图片下载会从「0 次 D1 写」变成「每张图 1 次 D1 写」，一天几百张图就吃掉可观配额。
> 要加的话必须做节流（1 小时内只写一次）。

> D1 免费库容量现在官方值是 **500 MB**（[D1 limits](https://developers.cloudflare.com/d1/platform/limits/)），
> [worker/README.md](../worker/README.md) 里写的 5 GB 是旧值。两者都不影响本文结论：
> 图片不管按哪个额度都不该进 D1，而正文 JSON 只占几 MB。

真实体验风险不是额度，是**速度**：免费版没中国大陆节点，单项 0.2–1 秒（[worker/README.md](../worker/README.md)）。所以「边下边显示」是必须项，不是优化项。

---

## 11. 测试清单

### 单元测试（`todo/test/`）

| 文件 | 覆盖点 |
|---|---|
| `attachment_upload_queue_test.dart`（新增） | 入队幂等、退避计算、migration 后历史图全部入队 |
| `attachment_sync_test.dart`（新增） | drain 成功清空队列、失败累加 attempts、`force` 忽略 Wi-Fi、超限直接失败不重试 |
| `attachment_blob_client_test.dart`（新增） | MockClient：201/404/411/413 的错误分类；老服务端（路由不存在）的降级判定 |
| `note_view_test.dart`（新增或扩展） | `revision` 变化后 `Image` 被重建（key 断言） |
| `migration_test.dart`（扩展） | v8 → v9 建表 + 历史附件入队 |
| `attachment_gc_test.dart`（新增） | 上报去重、到期集合筛选、重新上传后撤销、忽略非法 id |
| `sync_service_test.dart`（回归） | 加了队列后 task/focus 同步计数不变（**这是最容易回归的地方**） |

### 手动验证

1. 单机：插图 → 设置页显示「1 张待上传」→ 上传后归零 → 云端 `list` 能看到对象。
2. 双机：A 插图 → B 打开同一笔记 → 文字先出、图逐张出。
3. 断网插图 → 队列保留 → 恢复网络自动传。
4. 移动网络默认不上传 → 点「立即上传」逐个传。
5. 老服务端（本地起一个没有 blob 路由的旧 Worker）→ 功能关闭且无报错。
6. 卸载重装 → 登录 → 打开笔记 → 图能回来。
7. 两台设备同时编辑同一笔记（制造 LWW 冲突）→ 输方的图不因差集被物理删。
8. 删除链路：彻底删除一个带图的任务 → 云端 `blob_gc` 里出现对应 id；
   把延迟临时调成 1 分钟 → cron 或手动触发 → 云端对象消失。
9. 撤销链路：登记删除后，先从另一台设备重新上传同一张图 → `blob_gc` 记录被清掉 → 到期后图仍在。
10. 注销链路：拿一个带图的测试账号走注销 → 账号立即登录不上 → `blob_purge` 里有一条 → 触发 cron（或本地模拟）→ `s/<spaceId>/` 前缀为空 → `blob_purge` 行消失。
11. 注销失败注入：让 R2 删除抛错 → 确认 `blob_purge` 那行**没有被删掉**，第二天还能继续清。

---

## 12. 分阶段实施

### 一期：能上传（风险最低，建议先合）

- 服务端：R2 绑定 + `GET /blob` 能力探测 + PUT/HEAD + 注销清理（`blob_purge` 登记 + cron 删除，见 §5.6）
- 客户端：表 + 队列 + drain + 设置页进度
- 验证：云端有对象、队列能清空、老服务端能降级
- **不碰渲染，读路径零改动**

### 二期：能下载

- 服务端：GET
- 客户端：`ensureLocal` / `ensureLocalAll` + `note_view` 的 `revision` + 打开页面触发
- 验证：双机、断网、404 重试

### 三期：删除与清理

- **云端延迟删除**：`blob_gc` 表 + `POST /blob/gc` 上报 + cron 执行 + 「重新上传即撤销」
- 本地宽限期清理（替换现有 `_collectOrphans` 的即时删除，删的时候顺带上报云端）
- 云端孤儿手动清理（历史遗留的兜底）
- 流量统计、单张失败重试入口

---

## 12.1 落地情况（0.17.0 实际实现）

代码已经写完并通过验证，下面是「实际做了什么」和「有意没做什么」。

### 已完成

| 层 | 落点 |
|---|---|
| 客户端 | `lib/data/attachment_blob_client.dart`、`attachment_sync.dart`；`database.dart` 加 `AttachmentUploads` + v9 迁移；`note_view.dart` 加 `revision`；`task_note_page.dart` 接入上传/下载；`trash_page.dart` 上报延迟删除；`sync_page.dart` 加「笔记图片」区块 |
| 服务端 | `wrangler.toml` 的 R2 绑定；`GET /blob`、`PUT/GET/HEAD /blob/:id`、`POST /blob/gc`；`blob_gc` / `blob_purge` 两张表；注销事务内登记；cron 两段清理 |
| 验证 | `flutter analyze` 干净；**360 个测试全过**，其中 6 个专测图片通道；Worker `tsc` 与 `wrangler deploy --dry-run` 通过；线上 D1 已建两张新表 |

### 本地端到端验证（wrangler dev + 内置 R2 模拟）

不依赖真实 R2，用 `wrangler dev` 跑通了 10 条路径：

| # | 路径 | 结果 |
|---|---|---|
| 1 | `GET /blob` 能力探测 | `{blobs:true}` |
| 2 | `PUT /blob/:id` | 201，返回 size |
| 3 | `GET /blob/:id` | 200，字节一致 |
| 4 | `HEAD /blob/:id` | 200，content-length 正确 |
| 5 | 取一个不存在的 id | 404 |
| 6 | `PUT /blob/../../evil`（路径穿越） | 404，路由不匹配 |
| 7 | `POST /blob/gc` 登记 | scheduled=1 |
| 8 | 到期 + 触发 cron | 对象被删，GET 变 404 |
| 9 | 登记删除后**重新上传** | 撤销登记，cron 后图仍在（自愈） |
| 10 | 整空间清理（`blob_purge`） | 前缀下 2 张全删，台账行清空 |

### 有意没做（和设计的差异）

| 没做 | 原因 / 替代 |
|---|---|
| **网络类型判断（仅 Wi-Fi 上传）** | 没引入 `connectivity_plus`。那是个原生插件，会同时影响 Android/iOS/Windows 的构建；而正文同步本来就不限网络，图片跟着一致更可预期。上传失败有退避，不会在流量下反复重试。介意的话后续加依赖即可，改动很小 |
| **本地宽限期清理（`AttachmentGc`）** | 现在 `_collectOrphans` 还是「保存时立即删差集」，没改。风险由「云端永不因为删引用而删图」兜住：用户删掉引用后图还在云上，**把引用加回去、重新打开笔记，会自动从云端拉回来** |
| **云端孤儿手动清理入口** | 三期功能，不急。目前靠延迟删除 + 注销清理覆盖主要场景 |
| **`_collectOrphans` 上报云端删除** | **刻意不做**。参上一条：删一行引用是很轻的动作，用户经常反悔；不上报就不会误删，代价只是云端多留一张 |
| **`Range` 请求 / 条件请求** | 一张图 200~400KB，全量取没有收益，反而多一条 400 系错误路径 |

### 上线状态（2026-12-02）

- R2 已开通，桶 `qingdan-attachments` 已创建（2026-12-02 17:11）。
- Worker 已部署带 `[[r2_buckets]] binding = "BLOBS"` 的版本，`/blob` 路由可用。
- 线上 D1 的 `blob_gc` / `blob_purge` 已补建：核对线上库时发现只有 13 张旧表，
  说明之前的 schema 只在本地（`--local`）执行过。已用
  `wrangler d1 execute qingdan-sync --remote` 补上两张表与索引。
  这一步不做的话，注销时 `blob_purge` 登记会被 `hasTable` 判断跳过，
  云端图片就不会被清理 —— 功能能跑，但注销不干净。

```powershell
# 新环境部署的等价命令
cd todo\worker
npx wrangler r2 bucket create qingdan-attachments
npx wrangler d1 execute qingdan-sync --remote --file=schema.sql   # 建 blob_gc / blob_purge
npx wrangler deploy
```

## 13. 风险登记

| 风险 | 影响 | 缓解 |
|---|---|---|
| 「图没了」的投诉 | 高 | §9 四条规则；云端延迟 7 天才删，且重新上传即撤销 |
| 延迟删除误伤（另一台设备正好要用） | 低 | 7 天窗口 + 上传即撤销；过期后仍可让源设备重传 |
| `FileImage` 缓存导致图不刷新 | 中（功能看起来是坏的） | §7.3 的 key 方案 |
| 老服务端用户看到报错 | 中 | §7.2 静默降级 |
| 国内下载慢、看起来卡住 | 中 | 逐张落地 + 加载占位 |
| 迁移漏掉历史图 | 中 | §8.3 的迁移语句 + 测试 |
| 队列与正文不同步（图传了、正文没推） | 低 | 两者互不依赖，最终一致 |
| Worker CPU 超限 | 低 | 只做流式转发，不转码 |
| 注销账号后 R2 残留（隐私事故） | 中 | §5.6：登记与注销放进同一事务、cron 失败自动重试、界面写清 24 小时承诺 |

---

## 14. 待确认

1. **宽限期取几天？** 建议 7 天。太短挡不住冲突窗口，太长占本地空间（但本地空间不是敏感资源）。
2. **移动端是否允许把「仅 Wi-Fi 上传」改成「总是上传」？** 建议允许，但放在二级设置里；桌面端不需要这个开关。
3. **要不要在一期就暴露「待上传」入口？** 建议要，否则用户不知道图还没传上去。
4. **版本号**：本方案按 0.17.0 走（新能力）。如果想把一期单独发版，一期 0.16.24、二期 0.17.0。
5. **云端延迟删除放哪期？** 建议三期（和本地清理一起做）。代价是一期上线后，彻底删除的任务会暂时留着图；
   如果你更在意空间或隐私，可以提到二期，那二期就要同时做 `blob_gc` 表和上报。
6. **注销后要不要「当场清干净」？** 建议要（§5.6 的可选增强，`ctx.waitUntil` 同步删 3 页），
   因为它不引入任何风险，却让 99% 的用户点完注销图就没了。只有超过 3000 张图的账号才落到 24 小时那条路。
