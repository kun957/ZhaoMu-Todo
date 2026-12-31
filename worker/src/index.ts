/**
 * 朝暮Todo 云同步服务端。
 *
 * 只做三件事：接收本地变更、按版本戳裁决冲突、按序号吐增量。
 * 不解析任务语义 —— 客户端传上来的 `payload` 是什么就存什么，
 * 这样以后加字段、改排序规则都不用动服务端。
 *
 * 数据隔离靠 `space_id`：一个同步码对应一个 space，所有查询都带它。
 */

import panelHtml from './admin/panel.html';
import {
  handleCancel,
  handleKeyLogin,
  handleLogin as panelLogin,
  handleLoginPage,
  handleLogout as panelLogout,
  handleOverview,
  handlePanelPage,
  isPanelRequest,
  loginRedirect,
  panelAuthed,
  panelCookieValue,
} from './admin/panel';

export interface Env {
  DB: D1Database;
  /**
   * 笔记图片的对象存储。桶必须私有，所有读写都经过本 Worker 鉴权。
   *
   * key 形如 `s/<space_id>/<attachment_id>.jpg`，**由服务端拼**，
   * 客户端只提交 id —— 这样越权在结构上就不可能，不依赖字符串校验。
   */
  BLOBS: R2Bucket;
  /**
   * 老接口 `/space/create` 的开关。设成 "0" / "false" 时这个接口直接
   * 403（它不需要账号，谁都能建空间，留着容易刷额度）。
   *
   * **不再影响 `/account/register`**：邀请码已经整体下线，注册只靠
   * 邮箱验证码 + 每日上限。迁移到账号体系之后的客户端都走注册接口。
   */
  REGISTRATION_OPEN?: string;
  /**
   * PBKDF2 迭代次数，默认 100000。
   *
   * 注意 Workers 免费计划每次请求只有 10ms CPU 预算，十万次迭代可能吃掉
   * 好几毫秒到十几毫秒。上线前在真实计划上量一下；吃紧就调低（不建议
   * 低于 50000），或者升级到付费计划。
   */
  PASSWORD_ITERATIONS?: string;
  /** 每天最多新注册多少个账号，默认 20。公开注册时用来兜住 D1 写额度。 */
  MAX_DAILY_SIGNUPS?: string;
  /**
   * Resend 的 API Key。不配时邮箱相关接口返回「邮件服务还没配置」，
   * 账号密码和同步那套照常可用。
   */
  RESEND_API_KEY?: string;
  /** 发件人，例如 `朝暮Todo <noreply@sync.example.com>`，必须是 Resend 验证过的域名。 */
  MAIL_FROM?: string;
  /**
   * 开发用：设为 "1" 时不真发信，把验证码打到 wrangler 日志里。
   * **生产环境不要开**，否则验证码会进日志。
   */
  MAIL_DEV_LOG?: string;
  /**
   * 订阅拦截总开关。设为 "0" / "false" 时**不拦截**任何 push ——
   * 订阅照样记录、照样返回给客户端，只是不因为过期而拒绝写入。
   *
   * 上线顺序必须是「先部署（关）、观察、再打开」，否则存量用户会
   * 在部署那一刻集体同步失败。见 worker/README.md 的「专业版订阅」一节。
   */
  SUBSCRIPTION_ENFORCE?: string;
  /**
   * 管理端密钥：核销订单、查待确认订单用。**不配时这两个接口直接 503**，
   * 免得没设密钥就等于人人可核销。
   *
   * 配法：`npx wrangler secret put ADMIN_TOKEN`（别写进 wrangler.toml）。
   */
  ADMIN_TOKEN?: string;
  /**
   * 收款码图片地址（https）。App 购买页直接展示它。
   *
   * 放环境变量而不是打进包里：换收款码不用发新版 App。
   * 不配时购买页只显示订单号和金额，让用户手动转账。
   */
  PAY_QR_URL?: string;
  /** 月付金额（分）。默认 500 = ¥5。 */
  PRICE_MONTH_CENTS?: string;
  /** 年付金额（分）。默认 5000 = ¥50。 */
  PRICE_YEAR_CENTS?: string;
  /**
   * 管理面板的域名，逗号分隔。命中这些 host 的请求走面板页面，
   * 其它域名照常走同步接口 —— 同一个 Worker，两副面孔。
   *
   * 不配时默认 `admin.ykp957.xyz`。
   */
  PANEL_HOSTS?: string;
  /** 面板「服务器信息」里显示的同步地址，只是展示用。 */
  SYNC_ORIGIN?: string;
  /**
   * App 更新检查读哪个仓库的最新 Release，形如 `owner/repo`。
   *
   * 不配时默认 `kun957/ZhaoMu-Todo`。自建部署的可以指到自己的仓库，
   * 或者干脆不配、让 `/app/latest` 一直返回 503（App 端会静默忽略）。
   */
  RELEASE_REPO?: string;
  /**
   * 可选：GitHub 只读 token。
   *
   * 不配也能用（未认证 60 次/小时，叠加 10 分钟边缘缓存通常够），
   * 但 Cloudflare 的出口 IP 是共享的，赶上别人把额度吃光就会 403。
   * 配一个只读 token 后额度是 5000 次/小时，基本不会失手。
   * 配法：`npx wrangler secret put GITHUB_TOKEN`（别写进 wrangler.toml）。
   */
  GITHUB_TOKEN?: string;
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

/**
 * IN 查询每批最多几个 id。D1 每条查询的绑定参数上限是 100，
 * 这条语句还要绑 space_id 和 kind 两个，所以只放 98 个 id。
 * 一批 push 最多 100 条、且可能全是同一个 kind，不分块就会撞上限 500。
 * 分块只是拆查询，结果全部合并，吞吐和语义都不变。
 */
const MAX_LOOKUP_IDS = 98;

/** 变更流至少保留这么多条，保证新设备全量拉完之后还能接上增量。 */
const KEEP_MIN_CHANGES = 500;

/** 单张图片字节上限。客户端也做同样校验，两边都挡。 */
const MAX_IMAGE_BYTES = 8 * 1024 * 1024;

/**
 * 「永久」订阅的到期时间：2100-01-01 00:00:00 UTC。
 *
 * 刻意不用 0（`expires_at = 0` 在 readSubscription 里表示「从未开通」），
 * 也不用 9999 年 —— 2100 足够用，还能让客户端所有 `DateTime` 运算留在
 * 安全区间里。客户端把 `daysLeft > 36500` 显示成「永久」。
 */
const PERMANENT_UNTIL = Date.UTC(2100, 0, 1);

/**
 * 到期后的宽限天数：这段时间只能拉、不能推。
 *
 * 留着是因为「突然断供」会让人当场丢改动 —— 宽限期让用户先把数据
 * 导出去，再决定续不续费。拉取接口永远不拦。
 */
const GRACE_DAYS = 7;

/**
 * 到期多久之后数据才算可清理。阶段 2 的 cron 用，阶段 1 只是把口径
 * 定下来，避免以后两处各写一个数字。
 */
const DATA_KEEP_DAYS = 180;

/** 未支付订单的有效期。过了就关单，免得订单表无限堆积。 */
const ORDER_TTL_MS = 30 * 60 * 1000;

/**
 * 允许的购买档位：天数 → 价格环境变量名。
 *
 * 只认这两档，客户端传别的天数一律拒掉 —— 价格必须由服务端决定，
 * 让客户端传天数等于把定价权交出去。
 */
const ORDER_PLANS: Record<number, string> = {
  30: 'PRICE_MONTH_CENTS',
  365: 'PRICE_YEAR_CENTS',
};

const DAY_MS = 86400000;

/** 附件 id 只接受 uuid，防止 `../` 之类的路径穿越。 */
const BLOB_ID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** 对象 key：按空间前缀隔离。客户端永远拿不到、也改不了这个前缀。 */
function blobKey(spaceId: string, id: string): string {
  return `s/${spaceId}/${id}.jpg`;
}

/**
 * JSON 响应。
 *
 * 统一带 `access-control-allow-origin: *`：App 是原生请求本来不看 CORS，
 * 但 `admin.html` 管理页是在浏览器里跨域调 `/billing/*` 的，浏览器会拦
 * 没有这个头的响应。鉴权靠 header 里的 token / x-admin-token，不用 cookie，
 * 所以放宽 `*` 不会让别的网站借到用户身份。
 */
const json = (data: unknown, status = 200): Response =>
  new Response(JSON.stringify(data), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
      'access-control-allow-origin': '*',
    },
  });

/**
 * 带边缘缓存的 fetch。
 *
 * `cf.cacheTtl` 让 GitHub 的响应在 Cloudflare 边缘存十分钟：发版后最多十分钟
 * 能被查到，同时把真正打到 GitHub 的请求从「每个客户端一次」压到「每十分钟一次」。
 * 这在实测会被限流的匿名 API 上是必需的。
 *
 * 为什么外面还套一层 try：本地 miniflare 不支持 `cf` 选项，带它会直接
 * "Network connection lost"。退回普通请求后功能完全一样，只是本地不缓存 ——
 * 正确性优先，缓存是优化。
 */
async function fetchRelease(
  input: string,
  init: RequestInit = {},
): Promise<Response> {
  try {
    return await fetch(input, {
      ...init,
      cf: { cacheTtl: 600, cacheEverything: true },
    } as RequestInit);
  } catch {
    return fetch(input, init);
  }
}

/** GitHub Release 里本项目会用到的字段。 */
interface GitHubRelease {
  tag_name?: string;
  html_url?: string;
  body?: string;
  published_at?: string;
  assets?: { name?: string; size?: number; browser_download_url?: string }[];
}

/**
 * 更新说明里的一个段落。App 的更新橱窗直接按这个顺序往下画，
 * **不需要再打开浏览器** —— 用户往下滑就能读完。
 *
 *   section  `## 新功能` 这种分组标题
 *   heading  Release 正文里整行加粗的小标题（「桌面今日待办小组件」）
 *   item     列表项，也就是具体哪一条变了
 *   text     普通段落
 */
type NoteKind = 'section' | 'heading' | 'item' | 'text';

interface NoteBlock {
  kind: NoteKind;
  text: string;
}

/** `/app/latest` 返回给 App 的内容，字段都是可选的容错读法。 */
interface LatestApp {
  platform: 'android' | 'windows';
  version: string;
  url: string;
  size: number | null;
  /** 首页横幅那一条用的一句。 */
  notes: string[];
  /** 完整说明，按段落切好。 */
  detail: NoteBlock[];
  page: string;
  force: boolean;
  publishedAt: string | null;
}

/**
 * 从 Release 正文里挑一条给首页横幅用。
 *
 * 横幅只有一行地方，塞不进整篇说明；完整内容走 [parseReleaseBlocks] 的
 * `detail`。这里只取列表项的第一条（去掉加粗、代码符号和截断），
 * 拿不到就返回空数组，App 会退而显示「有新版本」，不影响使用。
 */
function summarizeReleaseNotes(body: string, limit = 5): string[] {
  const out: string[] = [];
  for (const raw of body.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line.startsWith('#') || line.startsWith('|')) continue;
    if (line.startsWith('!')) continue;
    if (!/^[-*]\s+/.test(line)) continue;
    const text = inlineText(line.replace(/^[-*]\s+/, ''));
    if (!text || out.includes(text)) continue;
    out.push(text.length > 60 ? `${text.slice(0, 58)}…` : text);
    if (out.length >= limit) break;
  }
  return out;
}

/** 说明里最多带多少段、多少字。一版改动再多也够用，同时兜住响应体积。 */
const NOTE_MAX_BLOCKS = 220;
const NOTE_MAX_CHARS = 12000;

/**
 * App 里画不出来的分组直接丢掉。
 *
 * 「下载与安装」那段是表格 + 大小，橱窗顶部已经写了安装包大小和
 * 「覆盖安装保留数据」，再塞一遍只会让用户多滑一屏。
 */
function skipSection(title: string): boolean {
  return title === '下载与安装' || title.startsWith('下载与安装');
}

/** 去掉行内 markdown / 零碎标签，只留给人看的文字。 */
function inlineText(raw: string): string {
  return raw
    .replace(/!\[[^\]]*\]\([^)]*\)/g, '')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/<[^>]+>/g, '')
    .replace(/\*\*/g, '')
    .replace(/`/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * 把 Release 的 markdown 正文切成能直接渲染的段落。
 *
 * 只认三种画得出来的东西：`##` 分组标题、整行加粗的小标题、列表项。
 * 表格、图片、「[force]」这类标记一律跳过 —— App 里没有表格，
 * 硬塞一行 `| 平台 | 文件 |` 只会变成乱码。
 */
function parseReleaseBlocks(body: string): NoteBlock[] {
  const blocks: NoteBlock[] = [];
  let skipping = false;
  let chars = 0;

  for (const raw of body.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line) continue;

    if (line.startsWith('#')) {
      const title = inlineText(line.replace(/^#+\s*/, ''));
      skipping = !title || skipSection(title);
      if (!skipping) blocks.push({ kind: 'section', text: title });
      continue;
    }
    if (skipping) continue;
    if (line.startsWith('|') || line.startsWith('!')) continue;

    let block: NoteBlock | null = null;
    if (/^[-*]\s+/.test(line)) {
      const text = inlineText(line.replace(/^[-*]\s+/, ''));
      if (text) block = { kind: 'item', text };
    } else if (/^\*\*[^*]+\*\*$/.test(line)) {
      // 整行加粗：正文里用小标题分组，单独一行不带列表符号
      const text = inlineText(line);
      if (text) block = { kind: 'heading', text };
    } else {
      const text = inlineText(line);
      if (text && !/^\[force\]$/i.test(text)) block = { kind: 'text', text };
    }

    if (!block) continue;
    chars += block.text.length;
    if (chars > NOTE_MAX_CHARS) break;
    blocks.push(block);
    if (blocks.length >= NOTE_MAX_BLOCKS) break;
  }
  return blocks;
}

/**
 * 兜底路径：GitHub 的 atom feed 只能给渲染好的 HTML。
 *
 * 用 `<h*>` / `<li>` / `<p>` 三种标签还原出同样的分段：`<p>` 里整段被
 * `<strong>` 包住的是小标题，其余的当普通段落。列表里的 `<code>`、`<a>`
 * 由 [inlineText] 一并剥掉。
 */
function parseAtomBlocks(html: string): NoteBlock[] {
  const blocks: NoteBlock[] = [];
  let skipping = false;
  let chars = 0;

  for (const match of html.matchAll(
    /<(h[1-6]|li|p)\b[^>]*>([\s\S]*?)<\/\1>/gi,
  )) {
    const tag = match[1].toLowerCase();
    const inner = match[2];

    if (tag.startsWith('h')) {
      const title = stripTags(inner);
      skipping = !title || skipSection(title);
      if (!skipping) blocks.push({ kind: 'section', text: title });
      continue;
    }
    if (skipping) continue;

    if (tag === 'li') {
      const text = inlineText(inner);
      if (text) blocks.push({ kind: 'item', text });
    } else {
      const text = inlineText(inner);
      if (!text) continue;
      const bold = /^<(strong|b)\b[^>]*>([\s\S]*?)<\/\1>$/.test(inner.trim());
      blocks.push({ kind: bold ? 'heading' : 'text', text });
    }

    chars += blocks[blocks.length - 1]?.text.length ?? 0;
    if (chars > NOTE_MAX_CHARS || blocks.length >= NOTE_MAX_BLOCKS) break;
  }
  return blocks;
}

/**
 * 兜底 A：GitHub 的 releases atom feed。
 *
 * 一个请求同时给出最新版本号和正文，而且**不吃 API 配额**。这是 API 被
 * 限流时最有用的那条路 —— 实测不带 token 的 API 会直接 403。
 * 拿不到附件大小（atom 里没有），App 会退而只显示版本号和说明。
 */
async function latestFromAtom(repo: string): Promise<{
  version: string;
  notes: string[];
  detail: NoteBlock[];
  page: string;
  publishedAt: string | null;
} | null> {
  try {
    const res = await fetchRelease(`https://github.com/${repo}/releases.atom`, {
      headers: {
        accept: 'application/atom+xml',
        'user-agent': 'zhaomu-todo-worker',
      },
    });
    if (!res.ok) return null;

    const xml = await res.text();
    const entry = /<entry>([\s\S]*?)<\/entry>/.exec(xml)?.[1];
    if (!entry) return null;

    // 标题形如 `v0.19.7 — 网盘同步、桌面小组件与悬浮小窗`，只取版本号部分
    const title = decodeXml(/<title>([\s\S]*?)<\/title>/.exec(entry)?.[1] ?? '');
    const version = /(\d+(?:\.\d+)+)/.exec(title)?.[1] ?? '';
    if (!version) return null;

    // 正文是 HTML 转义的：先解码，再按 <li> 取条目，最后剥标签
    const html = decodeXml(
      /<content[^>]*>([\s\S]*?)<\/content>/.exec(entry)?.[1] ?? '',
    );
    const notes: string[] = [];
    for (const item of html.matchAll(/<li>([\s\S]*?)<\/li>/g)) {
      const text = stripTags(item[1]);
      if (!text || notes.includes(text)) continue;
      notes.push(text.length > 60 ? `${text.slice(0, 58)}…` : text);
      if (notes.length >= 5) break;
    }

    return {
      version,
      notes,
      // 完整说明也从同一份 HTML 里还原，App 不用再跳浏览器
      detail: parseAtomBlocks(html),
      page:
        /<link[^>]*rel="alternate"[^>]*href="([^"]+)"/.exec(entry)?.[1] ?? '',
      publishedAt: /<updated>([\s\S]*?)<\/updated>/.exec(entry)?.[1] ?? null,
    };
  } catch (err) {
    // 兜底失败本身不该让接口报错，但要留一条日志，否则线上出问题查不到原因
    console.warn('releases.atom 解析失败', err);
    return null;
  }
}

/** 解码 XML/HTML 实体。`&amp;` 必须最后替换，否则 `&amp;lt;` 会被解两次。 */
function decodeXml(value: string): string {
  return value
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&nbsp;/g, ' ')
    .replace(/&amp;/g, '&');
}

/** 去掉标签、压平空白。 */
function stripTags(html: string): string {
  return html
    .replace(/<[^>]+>/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * 兜底 B：从 GitHub 网页的重定向里读出最新 tag。
 *
 * `github.com/<repo>/releases/latest` 会 302 到 `/releases/tag/v0.19.7`，
 * 这条路径同样**不吃 API 配额**，是最轻的一层：只拿版本号，不带说明。
 */
async function latestTagViaRedirect(repo: string): Promise<string | null> {
  try {
    const res = await fetchRelease(`https://github.com/${repo}/releases/latest`, {
      // 不跟随：要的正是 302 响应里那个 location
      redirect: 'manual',
      headers: { 'user-agent': 'zhaomu-todo-worker' },
    });
    const location = res.headers.get('location') ?? '';
    const match = /\/releases\/tag\/([^/?#]+)/.exec(location);
    if (!match) return null;
    return decodeURIComponent(match[1]).replace(/^v/i, '').trim() || null;
  } catch (err) {
    console.warn('releases/latest 重定向失败', err);
    return null;
  }
}

/**
 * 按发版约定拼下载地址。
 *
 * dist/ 里的命名从 0.16 起就没变过（`zhaomu-todo-<版本>.apk`、
 * `zhaomu-todo-<版本>-windows-setup.exe`），所以兜底分支可以安全地拼。
 * 命名规则要是改了，这里和 AGENTS.md 要一起改。
 */
function assetName(version: string, platform: 'android' | 'windows'): string {
  return platform === 'windows'
    ? `zhaomu-todo-${version}-windows-setup.exe`
    : `zhaomu-todo-${version}.apk`;
}

function guessAssetUrl(
  repo: string,
  version: string,
  platform: 'android' | 'windows',
): string {
  return `https://github.com/${repo}/releases/download/v${version}/${assetName(version, platform)}`;
}

/**
 * App 安装包的中转下载地址。
 *
 * 不让客户端直连 GitHub：`releases/download` 在国内经常几十 KB/s 甚至断流，
 * 45 MB 的包在 App 内下一半失败，比跳浏览器更糟。经本 Worker 流式转发后走的是
 * Cloudflare 边缘（用户同步本来就通），也支持 Range 续传。
 */
function appDownloadUrl(
  origin: string,
  platform: 'android' | 'windows',
  version: string,
): string {
  return `${origin}/app/download?platform=${platform}&version=${encodeURIComponent(version)}`;
}

/**
 * 安装包下载：把 GitHub Release 的资产流式转发给客户端。
 *
 * 三条设计：
 *
 * 1. **流式转发，不缓冲**。45 MB 全读进内存会把 Worker 直接撑爆，这里把
 *    `upstream.body` 原样接出去，只手改响应头。
 * 2. **透传 Range**。客户端断点续传靠它；自己重拼 Range 会让续传退化成
 *    从头下，等于没做。
 * 3. **失败 302 回 GitHub**。中转出问题（资产被删、边缘到 GitHub 抽风）时
 *    不能给用户一个死链，退回原地址至少还能下。
 */
async function handleAppDownload(
  req: Request,
  url: URL,
  env: Env,
): Promise<Response> {
  const platform: 'android' | 'windows' =
    (url.searchParams.get('platform') ?? '').trim().toLowerCase() === 'windows'
      ? 'windows'
      : 'android';
  const repo = (env.RELEASE_REPO ?? 'kun957/ZhaoMu-Todo').trim();
  const version = (url.searchParams.get('version') ?? '')
    .trim()
    .replace(/^v/i, '');

  // 版本号会被拼进上游 URL，只放行点分数字：放任 `..` 或 `/` 进来，
  // 这个路由就成了任意地址的代理。
  if (!/^\d+(\.\d+){0,3}$/.test(version)) {
    return json({ error: 'bad_version' }, 400);
  }

  const upstreamUrl = guessAssetUrl(repo, version, platform);
  const upstreamHeaders: Record<string, string> = {
    'user-agent': 'zhaomu-todo-worker',
  };
  const range = req.headers.get('range');
  if (range) upstreamHeaders.range = range;

  let upstream: Response | null = null;
  try {
    upstream = await fetch(upstreamUrl, {
      headers: upstreamHeaders,
      redirect: 'follow',
    });
  } catch (err) {
    console.warn('安装包中转失败', err);
  }

  // 206 是 Range 命中的正常结果，不能并进 `!ok` 判成失败
  if (!upstream || (!upstream.ok && upstream.status !== 206)) {
    if (upstream) console.warn('安装包上游返回', upstream.status, upstreamUrl);
    return Response.redirect(upstreamUrl, 302);
  }

  const out = new Headers();
  out.set(
    'content-type',
    platform === 'windows'
      ? 'application/octet-stream'
      : 'application/vnd.android.package-archive',
  );
  out.set(
    'content-disposition',
    `attachment; filename="${assetName(version, platform)}"`,
  );
  // 同一版本的文件不会再变，让浏览器和中间层敢多缓存一会儿
  out.set('cache-control', 'public, max-age=86400');
  out.set('access-control-allow-origin', '*');
  out.set(
    'access-control-expose-headers',
    'content-length, content-range, accept-ranges',
  );
  for (const key of [
    'content-length',
    'content-range',
    'accept-ranges',
    'etag',
    'last-modified',
  ]) {
    const value = upstream.headers.get(key);
    if (value) out.set(key, value);
  }

  return new Response(upstream.body, {
    status: upstream.status === 206 ? 206 : 200,
    headers: out,
  });
}

/**
 * App 更新检查：告诉客户端「现在最新是哪个版本、装哪个文件」。
 *
 * 侧载安装的 APK 没有应用商店帮忙推送，App 只能主动问一个固定地址。
 * 这里**不自己维护版本表**：直接读 GitHub 的最新 Release，所以发版流程
 * 一点不用改 —— Release 一发布，下次检查就是新版本。
 *
 * 为什么不让 App 直连 GitHub：国内访问 api.github.com 时通时不通，未认证
 * 还有 60 次/小时 的限流。经本 Worker 中转后，10 分钟边缘缓存把真正打到
 * GitHub 的请求压到每小时个位数，而域名是用户同步本来就走得通的那个。
 */
async function handleAppLatest(url: URL, env: Env): Promise<Response> {
  const platform: 'android' | 'windows' =
    (url.searchParams.get('platform') ?? '').trim().toLowerCase() === 'windows'
      ? 'windows'
      : 'android';
  const repo = (env.RELEASE_REPO ?? 'kun957/ZhaoMu-Todo').trim();

  const headers: Record<string, string> = {
    accept: 'application/vnd.github+json',
    'user-agent': 'zhaomu-todo-worker',
  };
  // 匿名额度只有 60 次/小时，而且和同一出口 IP 的其它项目共享（实测会被
  // 别人吃光、直接 403）。配了 token 就用上，额度是 5000 次/小时。
  const token = (env.GITHUB_TOKEN ?? '').trim();
  if (token) headers.authorization = `Bearer ${token}`;

  let release: GitHubRelease | null = null;
  try {
    const res = await fetchRelease(
      `https://api.github.com/repos/${repo}/releases/latest`,
      { headers },
    );
    if (res.ok) release = (await res.json()) as GitHubRelease;
    else console.warn('GitHub API 返回', res.status);
  } catch (err) {
    // 网络抖动：走下面的兜底分支，再不行才 503。
    console.warn('GitHub API 请求失败', err);
  }

  let payload: LatestApp | null = null;

  if (release) {
    // tag 约定带 `v` 前缀（v0.19.7）；去掉它才和 App 里的 kAppVersion 同形。
    const version = (release.tag_name ?? '').trim().replace(/^v/i, '');
    if (version) {
      const wantExt = platform === 'windows' ? /\.exe$/i : /\.apk$/i;
      const asset = (release.assets ?? []).find((a) =>
        wantExt.test(a.name ?? ''),
      );
      const body = release.body ?? '';
      payload = {
        platform,
        version,
        // 一律给中转地址，不把 GitHub 直链交给客户端：直链在国内的速度
        // 撑不起 App 内下载。中转挂了这条路由会 302 回原地址。
        url: asset
          ? appDownloadUrl(url.origin, platform, version)
          : release.html_url ?? '',
        size: asset?.size ?? null,
        notes: summarizeReleaseNotes(body),
        detail: parseReleaseBlocks(body),
        page: release.html_url ?? '',
        // 正文里写 [force] 才强制更新；默认 false，
        // 别让一次发版把所有老版本踢下线。
        force: /\[force\]/i.test(body),
        publishedAt: release.published_at ?? null,
      };
    }
  }

  // API 不可用（限流 / 网络 / 仓库改名）时降级。实测不带 token 的 API 会
  // 直接 403，所以这两条兜底大概率是线上常态，不能省。
  if (!payload) {
    const atom = await latestFromAtom(repo);
    if (atom) {
      payload = {
        platform,
        version: atom.version,
        url: appDownloadUrl(url.origin, platform, atom.version),
        size: null,
        notes: atom.notes,
        detail: atom.detail,
        page: atom.page || `https://github.com/${repo}/tags`,
        force: false,
        publishedAt: atom.publishedAt,
      };
    }
  }

  // 最后一层：只要版本号也行，安装地址按发版约定拼。
  if (!payload) {
    const version = await latestTagViaRedirect(repo);
    if (version) {
      payload = {
        platform,
        version,
        url: appDownloadUrl(url.origin, platform, version),
        size: null,
        notes: [],
        detail: [],
        page: `https://github.com/${repo}/releases/tag/v${version}`,
        force: false,
        publishedAt: null,
      };
    }
  }

  // 两条路都走不通就明说。**不要**返回一个编造的版本号，否则客户端会误判。
  if (!payload) {
    return new Response(JSON.stringify({ error: 'release_unavailable' }), {
      status: 503,
      headers: {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
        'access-control-allow-origin': '*',
      },
    });
  }

  return new Response(JSON.stringify(payload), {
    status: 200,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      // 客户端自己还有 24 小时节流，这里放开一点，省得每次启动都打到 Worker。
      'cache-control': 'public, max-age=1800',
      'access-control-allow-origin': '*',
    },
  });
}

/** 认证结果。带上明文 token 是为了 `/account/bind` 能把旧 token 登记进来。 */
interface Auth {
  spaceId: string;
  token: string;
  /** tokens 表里的行 id。走旧 `spaces.token_hash` 认证进来时是 null。 */
  tokenId: string | null;
}

/**
 * 认证：token → 空间。
 *
 * 先查 `tokens` 表（一设备一 token，可单独吊销），查不到再回退到旧版的
 * `spaces.token_hash`。回退这条分支只为了**不断掉已经装好的老设备** ——
 * 老设备一旦在 App 里绑定账号，legacy hash 就会被抹掉，此后只走 tokens。
 */
async function authenticate(req: Request, env: Env): Promise<Auth | null> {
  const header = req.headers.get('authorization') ?? '';
  if (!header.toLowerCase().startsWith('bearer ')) return null;
  const token = header.slice(7).trim();
  if (!token) return null;

  // 同步码本身是高熵随机串，SHA-256 足够，不需要 bcrypt/argon2
  // （那种算法是为低熵口令设计的，在这里只会拖慢每次请求）。
  const hash = await sha256Hex(token);

  const row = await env.DB.prepare(
    'SELECT id, space_id FROM tokens WHERE token_hash = ? AND revoked = 0',
  )
    .bind(hash)
    .first<{ id: string; space_id: string }>();
  if (row) return { spaceId: row.space_id, token, tokenId: row.id };

  // 旧版同步码：spaces.token_hash 里存的是 sha256(token)。
  // 账号体系新建的 space 这里存的是 'acct:<spaceId>'，永远不会等于 64 位
  // 十六进制摘要，所以不会误命中。
  const legacy = await env.DB.prepare(
    'SELECT id FROM spaces WHERE token_hash = ?',
  )
    .bind(hash)
    .first<{ id: string }>();
  if (!legacy) return null;
  return { spaceId: legacy.id, token, tokenId: null };
}

// ---------------------------------------------------------------- 订阅

/** 订阅状态。只由 `expires_at` 推导，不落库。 */
type SubscriptionState = 'trial' | 'active' | 'grace' | 'expired';

/** 返回给客户端的订阅视图。字段名和 App 的 `SyncSubscription` 对齐。 */
interface Subscription {
  plan: string;
  state: SubscriptionState;
  expiresAt: number;
  /** 剩余天数：有效期显示订阅剩余，宽限期显示「还能写几天」。 */
  daysLeft: number;
  /** 还能不能推。拉取永远可以，所以没有 canPull —— 它恒为 true。 */
  canPush: boolean;
}

/** `SUBSCRIPTION_ENFORCE` 没配 = 不拦截（灰度期）。 */
function subscriptionEnforced(env: Env): boolean {
  const raw = (env.SUBSCRIPTION_ENFORCE ?? '').trim().toLowerCase();
  if (!raw) return false;
  return !(raw === '0' || raw === 'false' || raw === 'off');
}

/**
 * 由 `plan + expires_at` 推出订阅视图（纯函数，不查库）。
 *
 *   now <= expires_at          → active（正常读写）
 *   now <= expires_at + 7 天   → grace（能拉不能推）
 *   再往后                      → expired（只能拉）
 *
 * 管理端查账号时也走这里，保证和 App 看到的「剩余 N 天」是同一个口径。
 */
function describeSubscription(plan: string, expiresAt: number): Subscription {
  const now = Date.now();
  const graceUntil = expiresAt + GRACE_DAYS * DAY_MS;

  let state: SubscriptionState;
  if (now <= expiresAt) state = 'active';
  else if (now <= graceUntil) state = 'grace';
  else state = 'expired';

  // 向上取整：还剩 1 小时显示「剩余 1 天」，显示 0 天会让人以为已经过期。
  const anchor = state === 'grace' ? graceUntil : expiresAt;
  const daysLeft = state === 'expired'
    ? 0
    : Math.max(1, Math.ceil((anchor - now) / DAY_MS));

  return {
    plan,
    state,
    expiresAt,
    daysLeft,
    // 只有有效期内的空间能推。宽限期（grace）也是「只能拉」——
    // 写成 `state !== 'expired'` 会把宽限期一起放行，那不仅多送 7 天写入，
    // 还和界面上「已到期，续费后才能继续上传」的文案自相矛盾。
    canPush: state === 'active',
  };
}

/**
 * 读一个空间的订阅。
 *
 * 没有订阅行、或 `expires_at = 0` 的一律按 expired 处理。存量空间由
 * 迁移脚本补过 90 天，走到这里还没有行的，说明是手工建的 space，
 * 不该白送 —— 让管理员显式发兑换码。
 */
async function readSubscription(
  env: Env,
  spaceId: string,
): Promise<Subscription | null> {
  let row: { plan: string; expires_at: number } | null;
  try {
    row = await env.DB.prepare(
      'SELECT plan, expires_at FROM subscriptions WHERE space_id = ?',
    )
      .bind(spaceId)
      .first<{ plan: string; expires_at: number }>();
  } catch {
    // subscriptions 表还没建：代码先上线、迁移还没跑。
    // 返回 null 让调用方当「这台服务端没有订阅概念」处理 —— 绝不能把异常
    // 抛出去，否则 /sync/status 和 /account/me 会一起 500，
    // App 连同步页都进不去，比「不拦订阅」严重得多。
    return null;
  }

  if (!row || !row.expires_at) {
    return {
      plan: row?.plan ?? 'official',
      state: 'expired',
      expiresAt: 0,
      daysLeft: 0,
      canPush: false,
    };
  }

  return describeSubscription(row.plan, row.expires_at);
}

/**
 * 给空间加天数（兑换码 / 手工开通共用）。
 *
 * 续期从 `max(now, 当前到期)` 起算：还没到期就续费的话，剩余天数
 * 不会被吞掉，是往后顺延。
 *
 * `permanent = true` 直接写成 [PERMANENT_UNTIL]；已经是永久的空间再
 * 兑换别的码不会被改小，也不叠加。
 */
async function grantSubscription(
  env: Env,
  spaceId: string,
  days: number,
  source: string,
  externalId: string | null = null,
  permanent = false,
): Promise<number> {
  const current = await env.DB.prepare(
    'SELECT expires_at FROM subscriptions WHERE space_id = ?',
  )
    .bind(spaceId)
    .first<{ expires_at: number }>();

  const now = Date.now();
  const existing = current?.expires_at ?? 0;
  // 已经是永久（或更远）就别动：再兑换没有意义，还会把到期日写回去。
  if (existing >= PERMANENT_UNTIL) return existing;

  const expiresAt = permanent
    ? PERMANENT_UNTIL
    : Math.max(now, existing) + days * DAY_MS;

  await env.DB.prepare(
    `INSERT INTO subscriptions (space_id, plan, expires_at, source, external_id, created_at, updated_at)
     VALUES (?, 'official', ?, ?, ?, ?, ?)
     ON CONFLICT(space_id) DO UPDATE SET
       expires_at  = excluded.expires_at,
       source      = excluded.source,
       external_id = COALESCE(excluded.external_id, subscriptions.external_id),
       updated_at  = excluded.updated_at`,
  )
    .bind(spaceId, expiresAt, source, externalId, now, now)
    .run();

  return expiresAt;
}

/** 给一台设备签发新 token，同一设备的旧 token 立刻作废。 */
async function issueToken(
  env: Env,
  spaceId: string,
  deviceId: string,
  deviceName: string,
): Promise<string> {
  const device = deviceId.trim() || `anon-${crypto.randomUUID()}`;
  const token = randomToken();
  const hash = await sha256Hex(token);
  const id = crypto.randomUUID();
  const now = Date.now();

  await env.DB.batch([
    // 同一设备重新登录：旧凭据作废，避免 tokens 表无限增长。
    env.DB.prepare(
      'UPDATE tokens SET revoked = 1 WHERE space_id = ? AND device_id = ? AND revoked = 0',
    ).bind(spaceId, device),
    env.DB.prepare(
      `INSERT INTO tokens (id, space_id, device_id, device_name, token_hash, revoked, created_at, last_used_at)
       VALUES (?, ?, ?, ?, ?, 0, ?, ?)`,
    ).bind(
      id,
      spaceId,
      device,
      deviceName.trim().slice(0, 60),
      hash,
      now,
      now,
    ),
  ]);

  return token;
}

/** 32 字节随机数 → 64 位十六进制。这就是同步码。 */
function randomToken(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** 配对码用的字母表：去掉了 0/O/1/I 这些看错的字符。 */
const PAIR_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

function randomPairCode(length = 6): string {
  const bytes = new Uint8Array(length);
  crypto.getRandomValues(bytes);
  let out = '';
  for (const byte of bytes) {
    out += PAIR_ALPHABET[byte % PAIR_ALPHABET.length];
  }
  return out;
}

async function sha256Hex(text: string): Promise<string> {
  const data = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest('SHA-256', data);
  return [...new Uint8Array(digest)]
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

// ---------------------------------------------------------------- 账号工具

/** 默认 PBKDF2 迭代次数，见 Env.PASSWORD_ITERATIONS。 */
const DEFAULT_ITERATIONS = 100000;

/** 用户名规则：3–32 位小写字母、数字、下划线。存库前统一转小写。 */
const USERNAME_RE = /^[a-z0-9_]{3,32}$/;

const MIN_PASSWORD_LENGTH = 8;
const MAX_PASSWORD_LENGTH = 200;

function bytesToBase64(bytes: Uint8Array): string {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}

function base64ToBytes(text: string): Uint8Array {
  const binary = atob(text);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function randomSalt(): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  return bytesToBase64(bytes);
}

/** PBKDF2-SHA256。100000 次迭代下，一个弱口令也要几毫秒才能试一次。 */
async function derivePassword(
  password: string,
  saltB64: string,
  iterations: number,
): Promise<string> {
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(password),
    'PBKDF2',
    false,
    ['deriveBits'],
  );
  const bits = await crypto.subtle.deriveBits(
    {
      name: 'PBKDF2',
      salt: base64ToBytes(saltB64),
      iterations,
      hash: 'SHA-256',
    },
    key,
    256,
  );
  return bytesToBase64(new Uint8Array(bits));
}

/** 定长比较，别让「只差最后一个字符」比「全错」快一点点。 */
function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

// ------------------------------------------------------------ E2EE 参数

/**
 * 端到端加密（见 docs/e2ee-design.md）。
 *
 * 服务端只存两样东西：登录用的 verifier（等价于口令哈希）和「被口令包裹的
 * DEK」。两者都解不开内容 —— 口令从来不上行，服务端也就派生不出 KEK。
 */

/** verifier = base64(PBKDF2-SHA256(password, salt, iterations))，32 字节。 */
function isValidVerifier(value: string): boolean {
  if (!value) return false;
  try {
    return base64ToBytes(value).length === 32;
  } catch {
    return false;
  }
}

/** 盐固定 16 字节。 */
function isValidSalt(value: string): boolean {
  if (!value) return false;
  try {
    return base64ToBytes(value).length === 16;
  } catch {
    return false;
  }
}

/** 迭代次数：太低等于没迭代，太高会把登录拖成分钟级。 */
function isValidIterations(value: number): boolean {
  return Number.isFinite(value) && value >= 50000 && value <= 1000000;
}

/** 包裹文本：`v1.<nonce>.<mac+ciphertext>`，两段都是 base64。 */
function isValidWrappedDek(value: string): boolean {
  const parts = value.split('.');
  if (parts.length !== 3 || parts[0] !== 'v1') return false;
  if (parts[1].length < 8 || parts[1].length > 64) return false;
  if (parts[2].length < 40 || parts[2].length > 200) return false;
  try {
    base64ToBytes(parts[1]);
    base64ToBytes(parts[2]);
    return true;
  } catch {
    return false;
  }
}

/** 从 body 里读一组「新口令凭据」。缺字段或格式不对返回 null。 */
function readCredential(
  body: AccountBody,
  prefix: '' | 'new' = '',
): { verifier: string; salt: string; iterations: number } | null {
  const verifier =
    prefix === 'new' ? text(body.newVerifier) : text(body.verifier);
  const salt = prefix === 'new' ? text(body.newSalt) : text(body.salt);
  const iterations = Number(
    (prefix === 'new' ? body.newIterations : body.iterations) ?? 0,
  );
  if (!isValidVerifier(verifier)) return null;
  if (!isValidSalt(salt)) return null;
  if (!isValidIterations(iterations)) return null;
  return { verifier, salt, iterations };
}

/** 从 body 里读加密材料。要么全有、要么全无。 */
function readE2eeMaterial(body: AccountBody): {
  dekWrapped: string;
  kdfSalt: string;
  kdfIterations: number;
} | null {
  const dekWrapped = text(body.dekWrapped);
  const kdfSalt = text(body.kdfSalt);
  const kdfIterations = Number(body.kdfIterations ?? 0);
  if (!isValidWrappedDek(dekWrapped)) return null;
  if (!isValidSalt(kdfSalt)) return null;
  if (!isValidIterations(kdfIterations)) return null;
  return { dekWrapped, kdfSalt, kdfIterations };
}

/** 这个空间有没有开加密。查询失败时按「没开」处理（老库还没跑迁移）。 */
async function e2eeEnabled(env: Env, spaceId: string): Promise<boolean> {
  try {
    const row = await env.DB.prepare(
      'SELECT e2ee FROM accounts WHERE space_id = ?',
    )
      .bind(spaceId)
      .first<{ e2ee: number }>();
    return row?.e2ee === 1;
  } catch {
    return false;
  }
}

// -------------------------------------------------------------- 邮箱验证码

/** 邮件相关的失败。status 直接当 HTTP 状态码用。 */
class MailError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message);
  }
}

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

/** 验证码有效期：10 分钟。 */
const EMAIL_CODE_TTL_MS = 10 * 60 * 1000;

/** 同一个码最多试 5 次，超过作废。6 位数字熵低，靠这道闸兜住。 */
const EMAIL_CODE_MAX_ATTEMPTS = 5;

function normalizeEmail(raw: string): string {
  return raw.trim().toLowerCase();
}

/** 6 位数字验证码。取模偏差忽略不计（2^32 个值对 100 万取模）。 */
function randomEmailCode(): string {
  const bytes = new Uint8Array(4);
  crypto.getRandomValues(bytes);
  const value = new DataView(bytes.buffer).getUint32(0);
  return (value % 1000000).toString().padStart(6, '0');
}

function emailCodeHtml(code: string): string {
  return `
  <div style="font-family:-apple-system,Segoe UI,Roboto,sans-serif;max-width:420px;margin:0 auto;padding:24px">
    <h2 style="font-size:18px;margin:0 0 12px">朝暮Todo 验证码</h2>
    <p style="color:#555;line-height:1.6;margin:0 0 16px">
      你的验证码是下面这 6 位数字，10 分钟内有效：
    </p>
    <div style="font-size:32px;letter-spacing:8px;font-weight:600;padding:16px;text-align:center;background:#f2f4f3;border-radius:10px">${code}</div>
    <p style="color:#888;font-size:12px;line-height:1.6;margin-top:16px">
      如果不是你本人操作，忽略这封邮件即可 —— 没有验证码，谁也改不了你的密码。
    </p>
  </div>`;
}

/**
 * 发一封邮件。
 *
 * 没配 `RESEND_API_KEY` 时：
 * - `MAIL_DEV_LOG=1`：只把内容打到日志，本地调试用；
 * - 否则抛 [MailError]，让接口明确告诉用户「邮件服务还没配置」。
 */
async function sendMail(
  env: Env,
  to: string,
  subject: string,
  html: string,
): Promise<void> {
  if (env.MAIL_DEV_LOG === '1') {
    console.log(`[mail:dev] to=${to} subject=${subject}\n${html}`);
    return;
  }

  const key = (env.RESEND_API_KEY ?? '').trim();
  if (!key) {
    throw new MailError('邮件服务还没配置，暂时没法用邮箱找回密码', 503);
  }

  const from = (env.MAIL_FROM ?? '').trim() || '朝暮Todo <onboarding@resend.dev>';
  let response: Response;
  try {
    response = await fetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: {
        authorization: `Bearer ${key}`,
        'content-type': 'application/json',
      },
      body: JSON.stringify({ from, to: [to], subject, html }),
    });
  } catch {
    throw new MailError('发信服务连不上，稍后再试', 502);
  }

  if (!response.ok) {
    const detail = await response.text().catch(() => '');
    console.error(`resend failed ${response.status}: ${detail.slice(0, 200)}`);
    throw new MailError('验证码没发出去，稍后再试', 502);
  }
}

/**
 * 生成验证码并发送。
 *
 * 同一个账号同一用途只保留最新一条：发新码时把旧的置 used，避免
 * 用户连续点两次后拿旧码去试。
 */
async function sendEmailCode(
  env: Env,
  accountId: string,
  email: string,
  purpose: 'verify' | 'reset',
): Promise<void> {
  const code = randomEmailCode();
  const codeHash = await sha256Hex(code);
  const now = Date.now();

  await env.DB.batch([
    env.DB.prepare(
      'UPDATE email_codes SET used = 1 WHERE account_id = ? AND purpose = ? AND used = 0',
    ).bind(accountId, purpose),
    env.DB.prepare(
      `INSERT INTO email_codes (id, account_id, email, purpose, code_hash, expires_at, attempts, used, created_at)
       VALUES (?, ?, ?, ?, ?, ?, 0, 0, ?)`,
    ).bind(
      crypto.randomUUID(),
      accountId,
      email,
      purpose,
      codeHash,
      now + EMAIL_CODE_TTL_MS,
      now,
    ),
  ]);

  const subject =
    purpose === 'reset' ? '朝暮Todo 密码重置验证码' : '朝暮Todo 邮箱验证码';
  await sendMail(env, email, subject, emailCodeHtml(code));
}

function normalizeUsername(raw: string): string {
  return raw.trim().toLowerCase();
}

/**
 * 这个错误是不是「某列 / 某条索引撞了 UNIQUE」。
 *
 * D1 把 SQLite 的约束错误包成普通 Error，消息有两种形状：
 *   UNIQUE constraint failed: accounts.username
 *   UNIQUE constraint failed: index 'idx_accounts_email_unique'
 * 表级约束报「表.列」，部分唯一索引只报索引名，所以两种都要认。
 */
function uniqueViolationOn(
  error: unknown,
  column: 'email' | 'username',
): boolean {
  const message = `${error}`.toUpperCase();
  if (!message.includes('UNIQUE')) return false;
  const name = column.toUpperCase();
  return (
    message.includes(`ACCOUNTS.${name}`) ||
    message.includes(`IDX_ACCOUNTS_${name}_UNIQUE`)
  );
}

/** 密码强度只卡长度：口令短语比复杂度规则更管用，别再逼用户加符号。 */
function validatePassword(password: string): string | null {
  if (password.length < MIN_PASSWORD_LENGTH) {
    return `密码至少 ${MIN_PASSWORD_LENGTH} 位`;
  }
  if (password.length > MAX_PASSWORD_LENGTH) {
    return `密码最多 ${MAX_PASSWORD_LENGTH} 位`;
  }
  return null;
}

/** 校验用户名/密码格式；返回给用户看的错误文案，null 表示通过。 */
function validateCredentials(username: string, password: string): string | null {
  if (!USERNAME_RE.test(username)) {
    return '用户名要 3–32 位，只能用字母、数字和下划线';
  }
  return validatePassword(password);
}

async function passwordIterations(env: Env): Promise<number> {
  const raw = Number(env.PASSWORD_ITERATIONS ?? '');
  if (!Number.isFinite(raw) || raw < 10000) return DEFAULT_ITERATIONS;
  return Math.min(Math.floor(raw), 1_000_000);
}

function clientIp(req: Request): string {
  return req.headers.get('cf-connecting-ip') ?? 'unknown';
}

const USER_FAILURE_LIMIT = 5;
const USER_LOCK_MS = 15 * 60 * 1000;
const IP_FAILURE_LIMIT = 30;
const IP_LOCK_MS = 60 * 60 * 1000;

/**
 * 检查是否还在锁定中。返回 0 表示可以继续，否则返回解锁时间戳。
 *
 * 锁到期时顺手把计数清零：不清的话，下一个密码输错又会立刻再锁 15 分钟。
 */
async function checkLoginGate(
  env: Env,
  username: string,
  ip: string,
): Promise<number> {
  const now = Date.now();
  const { results } = await env.DB.prepare(
    'SELECT key, locked_until FROM login_attempts WHERE key IN (?, ?)',
  )
    .bind(`u:${username}`, `ip:${ip}`)
    .all<{ key: string; locked_until: number }>();

  let lockedUntil = 0;
  for (const row of results) {
    if (row.locked_until > now) lockedUntil = Math.max(lockedUntil, row.locked_until);
    if (row.locked_until > 0 && row.locked_until <= now) {
      await env.DB.prepare(
        'UPDATE login_attempts SET failures = 0, locked_until = 0 WHERE key = ?',
      )
        .bind(row.key)
        .run();
    }
  }
  return lockedUntil;
}

async function bumpLoginFailure(
  env: Env,
  key: string,
  limit: number,
  lockMs: number,
): Promise<void> {
  const now = Date.now();
  const row = await env.DB.prepare(
    'SELECT failures FROM login_attempts WHERE key = ?',
  )
    .bind(key)
    .first<{ failures: number }>();
  const failures = (row?.failures ?? 0) + 1;
  const lockedUntil = failures >= limit ? now + lockMs : 0;
  await env.DB.prepare(
    `INSERT INTO login_attempts (key, failures, locked_until, updated_at)
     VALUES (?, ?, ?, ?)
     ON CONFLICT(key) DO UPDATE SET
       failures = excluded.failures,
       locked_until = excluded.locked_until,
       updated_at = excluded.updated_at`,
  )
    .bind(key, failures, lockedUntil, now)
    .run();
}

async function recordLoginFailure(
  env: Env,
  username: string,
  ip: string,
): Promise<void> {
  await Promise.all([
    bumpLoginFailure(env, `u:${username}`, USER_FAILURE_LIMIT, USER_LOCK_MS),
    bumpLoginFailure(env, `ip:${ip}`, IP_FAILURE_LIMIT, IP_LOCK_MS),
  ]);
}

async function clearLoginFailures(
  env: Env,
  username: string,
  ip: string,
): Promise<void> {
  await env.DB.prepare('DELETE FROM login_attempts WHERE key IN (?, ?)')
    .bind(`u:${username}`, `ip:${ip}`)
    .run();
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

/**
 * 写入类接口的统一订阅闸门：返回 null 表示放行，返回 Response 就是 402。
 *
 * 只拦「写」：push 和图片上传。**pull 和图片下载永远不走这里** ——
 * 到期后用户仍然能把数据全部导出去，这是不被绑架的底线。
 * 只在 `SUBSCRIPTION_ENFORCE` 打开时生效。
 */
async function guardWriteSubscription(
  env: Env,
  spaceId: string,
): Promise<Response | null> {
  if (!subscriptionEnforced(env)) return null;
  const sub = await readSubscription(env, spaceId);
  if (sub && sub.canPush) return null;

  // 从来没开通过（expires_at = 0）和「到期了」是两种处境，文案不能共用：
  // 新注册的人看到「已到期」会以为账号坏了。
  const neverOpened = sub !== null && sub.expiresAt === 0;
  return json(
    {
      error: 'subscription_required',
      message: neverOpened
        ? '账号还没开通云同步，开通后就能同步'
        : sub?.state === 'grace'
          ? '专业版已到期，续费后才能继续上传'
          : '专业版已到期，数据仍可下载',
      expiresAt: sub?.expiresAt ?? 0,
    },
    402,
  );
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

  // 订阅拦截：放在解析之后、写库之前。到期后**仍然可以 pull**，
  // 只是不能再往上推 —— 用户随时能把数据导出去，不会被绑架。
  // SUBSCRIPTION_ENFORCE 没配时不拦（灰度期），订阅照常记录和返回。
  const denied = await guardWriteSubscription(env, spaceId);
  if (denied) return denied;

  // 先滤掉缺字段的行再分组：脏数据不该让后面按 kind 分组时拿到 undefined。
  const incoming = (body.changes ?? [])
    .filter((change) => change && change.kind && change.id)
    .slice(0, MAX_CHANGES_PER_PUSH);

  // 加密空间只收密文行。老版本 App 会把明文行混进来 —— 一旦接受，服务端
  // 就又多了一份明文底，加密等于白开。宁可让它同步报错提示升级。
  const encryptedSpace = incoming.length > 0 && (await e2eeEnabled(env, spaceId));
  if (encryptedSpace) {
    const plaintext = incoming.some((change) => {
      const payload = change.payload;
      return !(
        payload &&
        typeof payload === 'object' &&
        (payload as Record<string, unknown>).v === 2
      );
    });
    if (plaintext) {
      return json(
        {
          error: 'encryption_required',
          message: '这个账号已开启数据加密，当前 App 版本太旧，升级后再同步',
        },
        409,
      );
    }
  }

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
    // 按 MAX_LOOKUP_IDS 分块查：每块只绑 98 + 2 个参数，结果合并进同一张表。
    // 原来的写法在一批 100 条全是同一 kind 时会绑 102 个参数，D1 直接报错。
    for (let i = 0; i < ids.length; i += MAX_LOOKUP_IDS) {
      const chunk = ids.slice(i, i + MAX_LOOKUP_IDS);
      const placeholders = chunk.map(() => '?').join(',');
      const { results } = await env.DB.prepare(
        `SELECT id, rev, payload, deleted
           FROM records
          WHERE space_id = ? AND kind = ? AND id IN (${placeholders})`,
      )
        .bind(spaceId, kind, ...chunk)
        .all<StoredRecord>();
      for (const row of results) stored.set(`${kind}:${row.id}`, row);
    }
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

  // 历史明文清洗：`changes` 是只追加的变更流，光把 records 覆盖成密文
  // 不够 —— 旧的明文 payload 还躺在历史里，能一直读到。这里把所有非密文
  // 的历史行替换成「该行当前（已加密）的 records 快照」：
  //   * 语义不变：同一 id 的最新版本仍然在最后一条 change 里；
  //   * 拉取方看到的只是「旧版本里就已经是最终内容」，LWW 之后照样收敛；
  //   * 没被重推到的行，records 还是明文，这条 UPDATE 对它们是 no-op，
  //     等那一行被重推（开启加密时的全量重推）之后的下一轮再清洗。
  if (encryptedSpace) {
    await env.DB.prepare(
      `UPDATE changes
          SET payload = COALESCE((
                SELECT r.payload FROM records r
                 WHERE r.space_id = changes.space_id
                   AND r.kind = changes.kind
                   AND r.id = changes.id
              ), payload)
        WHERE space_id = ? AND payload NOT LIKE '%"v":2%'`,
    )
      .bind(spaceId)
      .run();
  }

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
  const subscription = await readSubscription(env, spaceId);
  return json({
    version: 1,
    records: records?.n ?? 0,
    changes: changes?.n ?? 0,
    devices: devices?.n ?? 0,
    lastSeq: await maxSeq(env, spaceId),
    subscription,
  });
}

// ---------------------------------------------------------------- 图片对象
//
// 图片走独立的 blob 通道，**不进 records/changes 那条同步流**：
// 笔记正文里的 `![](attachments/<id>.jpg)` 本身就是清单，客户端按需来取。
// 文件名是客户端生成的 uuid、写入后永不改名，所以内容不可变，重传重下都
// 幂等，不需要版本裁决。

/** GET /blob —— 能力探测。 */
function handleBlobProbe(): Response {
  return json({ blobs: true, version: 1 });
}

/** PUT /blob/:id —— 上传（覆盖写）。 */
async function handleBlobPut(
  req: Request,
  env: Env,
  spaceId: string,
  id: string,
): Promise<Response> {
  if (!BLOB_ID_RE.test(id)) return json({ error: 'bad_id' }, 400);

  // 图片上传也算「写」：未开通 / 已到期的账号不该继续占用 R2。
  // 下载（GET/HEAD）不拦，数据和图片都还能拿走。
  const denied = await guardWriteSubscription(env, spaceId);
  if (denied) return denied;

  // 加密空间只收密文图（客户端带 `X-Encrypted: 1`）。老版本直接传的明文
  // 图片必须挡在门外，否则服务端又多一份能看的底。
  if (
    (await e2eeEnabled(env, spaceId)) &&
    req.headers.get('X-Encrypted') !== '1'
  ) {
    return json(
      {
        error: 'encryption_required',
        message: '这个账号已开启数据加密，当前 App 版本太旧，升级后再上传图片',
      },
      409,
    );
  }

  const length = Number(req.headers.get('content-length') ?? '0');
  if (!Number.isFinite(length) || length <= 0) {
    // R2 的 put() 要求可读流长度已知，缺 Content-Length 会抛 TypeError。
    return json({ error: 'length_required' }, 411);
  }
  if (length > MAX_IMAGE_BYTES) return json({ error: 'too_large' }, 413);

  const object = await env.BLOBS.put(blobKey(spaceId, id), req.body, {
    httpMetadata: { contentType: 'image/jpeg' },
  });

  // 重新上传说明这张图还有设备在用：撤销可能存在的删除登记。
  // 这是延迟删除机制的自愈点 —— 只要有人还在用，图就死不了。
  try {
    await env.DB.prepare('DELETE FROM blob_gc WHERE space_id = ? AND id = ?')
      .bind(spaceId, id)
      .run();
  } catch {
    // blob_gc 还没建（新 Worker 先上线、schema 还没执行）不该让上传失败。
    // 那张表只是「以后要不要删」的登记，缺了它图片本身仍然存得进去。
  }

  return json({ id, size: object?.size ?? length }, 201);
}

/** GET /blob/:id —— 下载。 */
async function handleBlobGet(
  env: Env,
  spaceId: string,
  id: string,
): Promise<Response> {
  if (!BLOB_ID_RE.test(id)) return json({ error: 'bad_id' }, 400);

  const object = await env.BLOBS.get(blobKey(spaceId, id));
  if (!object) return json({ error: 'not_found' }, 404);

  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set('etag', object.httpEtag);
  // 对象名是 uuid、内容永不改变，可以放心 immutable。
  headers.set('cache-control', 'private, max-age=604800, immutable');
  // 流式返回，别 arrayBuffer()：省内存，也避免撑爆 isolate 的 128MB。
  return new Response(object.body, { headers });
}

/** HEAD /blob/:id —— 存在性检查。 */
async function handleBlobHead(
  env: Env,
  spaceId: string,
  id: string,
): Promise<Response> {
  if (!BLOB_ID_RE.test(id)) return json({ error: 'bad_id' }, 400);

  const object = await env.BLOBS.head(blobKey(spaceId, id));
  if (!object) return json({ error: 'not_found' }, 404);

  const headers = new Headers();
  headers.set('content-length', String(object.size));
  headers.set('etag', object.httpEtag);
  return new Response(null, { headers });
}

/** POST /blob/gc —— 登记「这几张图不要了」，延迟执行。 */
async function handleBlobGc(
  req: Request,
  env: Env,
  spaceId: string,
): Promise<Response> {
  let body: { ids?: unknown; delayDays?: unknown };
  try {
    body = (await req.json()) as { ids?: unknown; delayDays?: unknown };
  } catch {
    return json({ error: 'invalid json' }, 400);
  }

  const raw = Array.isArray(body.ids) ? body.ids : [];
  const ids = [...new Set(raw.map((value) => String(value ?? '').trim()))]
    .filter((id) => BLOB_ID_RE.test(id))
    .slice(0, 200);
  if (ids.length === 0) return json({ version: 1, scheduled: 0 });

  // 延迟几天由客户端给，服务端只执行 —— 以后调整不用重新部署 Worker。
  const rawDays = Number(body.delayDays ?? 7);
  const delayDays = Math.min(Math.max(Number.isFinite(rawDays) ? rawDays : 7, 0), 30);
  const scheduledAt = Date.now() + delayDays * 24 * 60 * 60 * 1000;

  await env.DB.batch(
    ids.map((id) =>
      env.DB.prepare(
        `INSERT INTO blob_gc (space_id, id, scheduled_at) VALUES (?, ?, ?)
         ON CONFLICT(space_id, id) DO UPDATE SET
           scheduled_at = excluded.scheduled_at`,
      ).bind(spaceId, id, scheduledAt),
    ),
  );

  return json({ version: 1, scheduled: ids.length });
}

/** D1 里有没有这张表。用来兼容「Worker 先上线、schema.sql 后执行」。 */
async function hasTable(env: Env, name: string): Promise<boolean> {
  const row = await env.DB.prepare(
    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
  )
    .bind(name)
    .first();
  return row !== null;
}

/**
 * 清理已注销空间的图片。
 *
 * 一次只处理 1 个空间：免费 Cron 每次只有 50 个 subrequest，把预算集中给它，
 * 单空间能删到两万多张。删不完就**保留那一行**，明天继续。
 */
async function purgeDeletedSpaces(env: Env): Promise<void> {
  const { results } = await env.DB.prepare(
    'SELECT space_id FROM blob_purge ORDER BY created_at ASC LIMIT 1',
  ).all<{ space_id: string }>();

  for (const row of results) {
    const prefix = `s/${row.space_id}/`;
    let cursor: string | undefined;
    try {
      do {
        const listed = await env.BLOBS.list({ prefix, cursor, limit: 1000 });
        if (listed.objects.length > 0) {
          await env.BLOBS.delete(listed.objects.map((object) => object.key));
        }
        // 终止条件必须用 truncated：带 include 时返回条数可能少于 limit。
        cursor = listed.truncated ? listed.cursor : undefined;
      } while (cursor);
    } catch {
      // 网络抖动之类：留着这行，明天再来。删到一半无所谓，list 会接着返回剩下的。
      continue;
    }
    await env.DB.prepare('DELETE FROM blob_purge WHERE space_id = ?')
      .bind(row.space_id)
      .run();
  }
}

/** 执行到期的单张图片删除。R2 单次 delete 上限 1000 个 key。 */
async function purgeExpiredBlobs(env: Env): Promise<void> {
  const { results } = await env.DB.prepare(
    'SELECT space_id, id FROM blob_gc WHERE scheduled_at <= ? LIMIT 1000',
  )
    .bind(Date.now())
    .all<{ space_id: string; id: string }>();
  if (results.length === 0) return;

  await env.BLOBS.delete(
    results.map((row) => blobKey(row.space_id, row.id)),
  );
  await env.DB.batch(
    results.map((row) =>
      env.DB.prepare('DELETE FROM blob_gc WHERE space_id = ? AND id = ?')
        .bind(row.space_id, row.id),
    ),
  );
}

/**
 * POST /space/create —— 老接口：不用账号，直接开一个空间。
 *
 * 新客户端都走 `/account/register`，这里只留给「账号体系之前」的旧版本。
 * 它不再发放试用、也不再认邀请码：`REGISTRATION_OPEN=0` 时直接关闭，
 * 避免这个不需要账号的接口被拿来刷 D1 额度。
 */
async function handleCreateSpace(req: Request, env: Env): Promise<Response> {
  if (!registrationOpen(env)) {
    return json(
      {
        error: 'registration_closed',
        message: '这个接口已经关闭，请升级到最新版 App 注册账号',
      },
      403,
    );
  }

  let name = '我的待办';
  try {
    const body = (await req.json()) as { name?: string };
    const raw = String(body.name ?? '').trim();
    if (raw) name = raw.slice(0, 40);
  } catch {
    // 没有 body 就用默认名字，不算错误。
  }

  const token = randomToken();
  const hash = await sha256Hex(token);
  const spaceId = crypto.randomUUID();
  const now = Date.now();

  // 不写 subscriptions 行：旧接口建出来的空间同样是「未开通」，
  // 想用官方同步得走兑换码或付费开通。自建部署不拦订阅，不受影响。
  await env.DB.prepare(
    'INSERT INTO spaces (id, name, token_hash, created_at) VALUES (?, ?, ?, ?)',
  )
    .bind(spaceId, name, hash, now)
    .run();

  return json({ version: 1, token, spaceId, name });
}

/**
 * POST /pair/create —— 已配置的设备生成一个配对码，用来给另一台设备扫。
 *
 * 同一空间只保留最新的一个码：用户重新点「显示二维码」时，旧码立刻作废，
 * 免得屏幕上出现好几个码不知道扫哪个。
 *
 * 码里**不再带同步码**：claim 时给扫码设备签发它自己的 token（一设备一 token）。
 */
async function handlePairCreate(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const code = randomPairCode();
  const expiresAt = Date.now() + 5 * 60 * 1000;

  await env.DB.prepare('DELETE FROM pair_codes WHERE space_id = ?')
    .bind(auth.spaceId)
    .run();
  await env.DB.prepare(
    'INSERT INTO pair_codes (code, space_id, token, expires_at) VALUES (?, ?, ?, ?)',
  )
    .bind(code, auth.spaceId, '', expiresAt)
    .run();

  const here = new URL(req.url);
  return json({
    version: 1,
    code,
    expiresAt,
    url: `${here.protocol}//${here.host}`,
  });
}

/**
 * POST /pair/claim —— 新设备拿配对码换一枚自己的 token。一次性，用过即焚。
 *
 * 兼容两种码：新式码的 `token` 是空串（签发新的），旧式码里是明文同步码
 * （原样返回）。旧式码只是为了让已经装在别人手机上的老版本还能配对。
 */
async function handlePairClaim(req: Request, env: Env): Promise<Response> {
  const body = await readBody(req);
  const code = text(body.code).trim().toUpperCase();
  if (!code) return json({ error: 'code required' }, 400);

  const row = await env.DB.prepare(
    'SELECT space_id, token, expires_at FROM pair_codes WHERE code = ?',
  )
    .bind(code)
    .first<{ space_id: string; token: string; expires_at: number }>();

  if (!row) return json({ error: 'code not found' }, 404);
  if (row.expires_at < Date.now()) {
    await env.DB.prepare('DELETE FROM pair_codes WHERE code = ?').bind(code).run();
    return json({ error: 'code expired' }, 410);
  }

  // 一次性凭据：换出去就删，防止同一个码被重复使用。
  await env.DB.prepare('DELETE FROM pair_codes WHERE code = ?').bind(code).run();

  if (row.token) {
    return json({ version: 1, token: row.token, spaceId: row.space_id });
  }

  const token = await issueToken(
    env,
    row.space_id,
    text(body.deviceId),
    text(body.deviceName),
  );
  return json({ version: 1, token, spaceId: row.space_id });
}

// ---------------------------------------------------------------- 账号接口

/**
 * 账号体系的三条不变量：
 *
 * 1. **一个账号一个 space**。注册 = 建空间，登录 = 拿回这个空间的 token。
 *    以后要做「一个账号多个空间」，把 accounts.space_id 拆成 memberships 表即可。
 * 2. **一设备一 token**。登录 / 注册 / 扫码都签发新 token，同设备旧的自动
 *    置 revoked。好处是丢一台手机只吊销那一枚。
 * 3. **密码只存派生值**。任何接口都不回传 password_hash / salt。
 */
interface AccountRow {
  id: string;
  username: string;
  password_hash: string;
  salt: string;
  iterations: number;
  space_id: string;
}

interface AccountBody {
  username?: unknown;
  /**
   * 登录标识：可以是用户名，也可以是邮箱（含 @ 当邮箱）。
   * 新客户端发这个字段；老客户端仍发 username，两个都读。
   */
  identifier?: unknown;
  password?: unknown;
  oldPassword?: unknown;
  newPassword?: unknown;
  deviceId?: unknown;
  deviceName?: unknown;
  code?: unknown;
  email?: unknown;
  emailCode?: unknown;
  // ---- 端到端加密（见 docs/e2ee-design.md） ----
  /** 登录验证子 = base64(PBKDF2(password, salt, iterations))。 */
  verifier?: unknown;
  salt?: unknown;
  iterations?: unknown;
  /** 被口令包裹的 DEK 与它的 KDF 参数。 */
  dekWrapped?: unknown;
  kdfSalt?: unknown;
  kdfIterations?: unknown;
  /** 改密码 / 重置密码时的新凭据。 */
  newVerifier?: unknown;
  newSalt?: unknown;
  newIterations?: unknown;
  oldVerifier?: unknown;
  /** 下单：买多少天（只允许 30 / 365，价格由服务端定）。 */
  days?: unknown;
  /** 核销：订单 id。 */
  orderId?: unknown;
  // ---- 下面几个只给管理端用（/billing/gift、/billing/grant） ----
  /** 直接指定同步空间。 */
  spaceId?: unknown;
  /** 兑换码备注，只有管理员看得到。 */
  note?: unknown;
  /** 永久：true / 1 / "1"，其余都按非永久。 */
  permanent?: unknown;
}

/** 用户名不存在时也拿它跑一遍 PBKDF2，让响应时间不泄露「这个名字没注册」。 */
const DUMMY_SALT = 'AAAAAAAAAAAAAAAAAAAAAA==';

/** 用户名不存在时拿来陪跑的 verifier：让响应时间不泄露账号是否存在。 */
const DUMMY_VERIFIER = bytesToBase64(new Uint8Array(32));

/** 账号上的加密字段。老库跑完 0011 迁移之前是 NULL。 */
interface E2eeRow {
  e2ee: number | null;
  dek_wrapped: string | null;
  kdf_salt: string | null;
  kdf_iterations: number | null;
}

/**
 * 按用户名 / 空间读账号，连带加密字段。
 *
 * 老库还没跑 0011 迁移时，带那几列的 SELECT 会直接报错 —— 退回老查询，
 * 把「没加密」当成默认值。**登录不能因为迁移没跑就整个挂掉**。
 */
async function loadAccountByUsername(
  env: Env,
  username: string,
): Promise<(AccountRow & Partial<E2eeRow>) | null> {
  try {
    return await env.DB.prepare(
      `SELECT id, username, password_hash, salt, iterations, space_id,
              e2ee, dek_wrapped, kdf_salt, kdf_iterations
         FROM accounts WHERE username = ?`,
    )
      .bind(username)
      .first<AccountRow & E2eeRow>();
  } catch {
    return await env.DB.prepare(
      `SELECT id, username, password_hash, salt, iterations, space_id
         FROM accounts WHERE username = ?`,
    )
      .bind(username)
      .first<AccountRow>();
  }
}

async function loadAccountBySpace(
  env: Env,
  spaceId: string,
): Promise<(AccountRow & Partial<E2eeRow>) | null> {
  try {
    return await env.DB.prepare(
      `SELECT id, username, password_hash, salt, iterations, space_id,
              e2ee, dek_wrapped, kdf_salt, kdf_iterations
         FROM accounts WHERE space_id = ?`,
    )
      .bind(spaceId)
      .first<AccountRow & E2eeRow>();
  } catch {
    return await env.DB.prepare(
      `SELECT id, username, password_hash, salt, iterations, space_id
         FROM accounts WHERE space_id = ?`,
    )
      .bind(spaceId)
      .first<AccountRow>();
  }
}

/**
 * 账号或邮箱的规范化：两者都只做「去首尾空格 + 转小写」。
 *
 * 用户名的规则见 USERNAME_RE，邮箱见 EMAIL_RE —— 两边的大小写口径一致，
 * 所以这里可以共用一套，不会出现「邮箱能查到、用户名查不到」的不一致。
 */
function normalizeIdentifier(raw: string): string {
  return raw.trim().toLowerCase();
}

/** 账号行的选择列。带加密字段的查询失败时退回老列，见下面的注释。 */
const ACCOUNT_COLUMNS =
  'id, username, password_hash, salt, iterations, space_id';

/**
 * 按邮箱读账号，**只认已验证的邮箱**（email_verified = 1）。
 *
 * 为什么只认已验证：注册时邮箱要和验证码一起过关才写库，但发信失败等
 * 情况下可能留下「填了邮箱、没验证」的行。让未验证邮箱也能登录，
 * 等于谁先填上这个地址谁就能收走账号 —— 必须排除。
 *
 * 老库没跑 0003 迁移时 email 列不存在，SELECT 会直接报错；这里把它
 * 当成「查不到」，让邮箱登录自然退化成不可用，而不是把登录接口整个 500。
 */
async function loadAccountByEmail(
  env: Env,
  email: string,
): Promise<(AccountRow & Partial<E2eeRow>) | null> {
  try {
    return await env.DB.prepare(
      `SELECT ${ACCOUNT_COLUMNS},
              e2ee, dek_wrapped, kdf_salt, kdf_iterations
         FROM accounts WHERE email = ? AND email_verified = 1`,
    )
      .bind(email)
      .first<AccountRow & E2eeRow>();
  } catch {
    try {
      return await env.DB.prepare(
        `SELECT ${ACCOUNT_COLUMNS}
           FROM accounts WHERE email = ? AND email_verified = 1`,
      )
        .bind(email)
        .first<AccountRow>();
    } catch {
      return null;
    }
  }
}

/**
 * 按「账号或邮箱」读账号：登录和取盐共用这一个入口。
 *
 * 判据只有一条：**含 @ 就当邮箱**，否则当用户名。
 *
 * 用户名规则是 /^[a-z0-9_]{3,32}$/，结构上不允许 @（注册接口也会拒绝），
 * 所以两种标识天然互斥 —— 数据库里不可能存在「既是用户名又是邮箱」的
 * 字符串，也就不需要「优先试哪个」这种排序逻辑。
 *
 * 含 @ 但不像合法邮箱（例如 `a@`）时**直接当查不到**，不回退去用户名
 * 表里碰运气：回退会让「这串到底是账号还是邮箱」不可判定，也给了构造
 * 输入绕开限流的口子。
 */
async function loadAccountByIdentifier(
  env: Env,
  raw: string,
): Promise<(AccountRow & Partial<E2eeRow>) | null> {
  const value = normalizeIdentifier(raw);
  if (!value) return null;
  if (value.includes('@')) {
    if (!EMAIL_RE.test(value)) return null;
    return loadAccountByEmail(env, value);
  }
  return loadAccountByUsername(env, value);
}

async function readBody(req: Request): Promise<AccountBody> {
  try {
    const data = await req.json();
    return data && typeof data === 'object' ? (data as AccountBody) : {};
  } catch {
    return {};
  }
}

function text(value: unknown): string {
  return typeof value === 'string' ? value : '';
}

/** 今天（UTC）已经注册了多少个账号。 */
async function signupsToday(env: Env): Promise<number> {
  const start = new Date();
  start.setUTCHours(0, 0, 0, 0);
  const row = await env.DB.prepare(
    'SELECT COUNT(*) AS n FROM accounts WHERE created_at >= ?',
  )
    .bind(start.getTime())
    .first<{ n: number }>();
  return row?.n ?? 0;
}

function dailySignupLimit(env: Env): number {
  const raw = Number(env.MAX_DAILY_SIGNUPS ?? '');
  if (!Number.isFinite(raw) || raw <= 0) return 20;
  return Math.min(Math.floor(raw), 1000);
}

/**
 * 老接口 `/space/create` 是否开放。不配置时默认开放 —— 自建部署往往
 * 还在服务旧版客户端，升级上来行为不变。
 *
 * 它**不影响** `/account/register`：邀请码下线之后，注册只靠邮箱验证码
 * 和每日上限；这个不需要账号的老接口可以用开关单独关掉。
 */
function registrationOpen(env: Env): boolean {
  const raw = (env.REGISTRATION_OPEN ?? '').trim().toLowerCase();
  if (!raw) return true;
  return !['0', 'false', 'off', 'no', 'closed'].includes(raw);
}

/**
 * GET /account/kdf —— 下发 PBKDF2 盐和迭代次数（公开值，泄漏无害）。
 *
 * 客户端拿它在本地算 verifier，再上行登录 —— 口令因此不必离开设备。
 * 标识可以是用户名，也可以是邮箱（含 @ 当邮箱，只认已验证的）。
 * 账号不存在时返回一个由标识决定的**稳定假盐**：形状和真盐一样，
 * 攻击者没法靠这个接口枚举账号。
 */
async function handleKdf(
  url: URL,
  env: Env,
  auth: Auth | null,
): Promise<Response> {
  // 新客户端传 identifier（账号或邮箱），老客户端仍传 username。
  const identifier = normalizeIdentifier(
    url.searchParams.get('identifier') ??
      url.searchParams.get('username') ??
      '',
  );
  if (!identifier && !auth) return json({ error: 'unauthorized' }, 401);

  let row: {
    salt: string;
    iterations: number;
    e2ee?: number | null;
    dek_wrapped?: string | null;
    kdf_salt?: string | null;
    kdf_iterations?: number | null;
  } | null = null;
  if (identifier) {
    row = await loadAccountByIdentifier(env, identifier);
  } else if (auth) {
    row = await loadAccountBySpace(env, auth.spaceId);
  }

  if (!row) {
    const fake = await sha256Hex(`zhaomu-kdf:${identifier || 'anon'}`);
    const bytes = new Uint8Array(16);
    for (let i = 0; i < 16; i++) {
      bytes[i] = Number.parseInt(fake.slice(i * 2, i * 2 + 2), 16);
    }
    return json({
      version: 1,
      salt: bytesToBase64(bytes),
      iterations: DEFAULT_ITERATIONS,
      e2ee: false,
    });
  }

  return json({
    version: 1,
    salt: row.salt,
    iterations: row.iterations,
    e2ee: (row.e2ee ?? 0) === 1,
    // 只有「拿着 token 查自己」才回密钥材料。按标识公开查时**不给**：
    // wrappedDEK + 公开盐能让攻击者离线爆破口令，等于绕开登录限流。
    ...(auth && !identifier
      ? {
          dekWrapped: row.dek_wrapped ?? '',
          kdfSalt: row.kdf_salt ?? '',
          kdfIterations: row.kdf_iterations ?? 0,
        }
      : {}),
  });
}

/**
 * POST /account/e2ee/enable —— 存量账号开启端到端加密。
 *
 * 要求上行 verifier（现算）并比对：包 DEK 的 KEK 是从口令派生的，密码错
 * 就等于包了一把谁也打不开的钥匙，必须在服务端拦下来。
 *
 * **已经开启的空间直接拒绝**：再开一次会换掉 DEK，等于把旧密文全部作废。
 */
async function handleEnableE2ee(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const account = await loadAccountBySpace(env, auth.spaceId);
  if (!account) {
    return json(
      {
        error: 'not_an_account',
        message: '这个空间还没绑定账号，账号空间才支持数据加密',
      },
      400,
    );
  }
  if ((account.e2ee ?? 0) === 1) {
    return json(
      { error: 'already_enabled', message: '这个账号已经开启加密了' },
      409,
    );
  }

  const body = await readBody(req);
  const verifier = text(body.verifier);
  if (!isValidVerifier(verifier)) {
    return json(
      { error: 'invalid_input', message: '加密参数不完整' },
      400,
    );
  }
  if (!constantTimeEqual(verifier, account.password_hash)) {
    return json(
      { error: 'invalid_credentials', message: '密码不正确，加密没有开启' },
      401,
    );
  }
  const material = readE2eeMaterial(body);
  if (!material) {
    return json(
      { error: 'invalid_input', message: '加密参数不完整' },
      400,
    );
  }

  await env.DB.prepare(
    `UPDATE accounts
        SET e2ee = 1, dek_wrapped = ?, kdf_salt = ?, kdf_iterations = ?
      WHERE id = ?`,
  )
    .bind(
      material.dekWrapped,
      material.kdfSalt,
      material.kdfIterations,
      account.id,
    )
    .run();

  return json({ version: 1, e2ee: true });
}

/**
 * 建空间 + 建账号 + 发第一枚 token。三步同一个 batch，不会建出半个账号。
 */async function createAccount(
  env: Env,
  username: string,
  credential: { verifier: string; salt: string; iterations: number },
  deviceId: string,
  deviceName: string,
  email: string | null = null,
  e2ee: {
    dekWrapped: string;
    kdfSalt: string;
    kdfIterations: number;
  } | null = null,
): Promise<{ token: string; spaceId: string }> {
  const spaceId = crypto.randomUUID();
  const accountId = crypto.randomUUID();
  const token = randomToken();
  const tokenHash = await sha256Hex(token);
  const now = Date.now();
  const device = deviceId.trim() || `anon-${crypto.randomUUID()}`;

  await env.DB.batch([
    // token_hash 放 'acct:<spaceId>' 而不是空串：这一列有 UNIQUE 约束，
    // 空串只能容纳一个 space。这个前缀也保证它永远不会被当成同步码摘要命中。
    env.DB.prepare(
      'INSERT INTO spaces (id, name, token_hash, created_at) VALUES (?, ?, ?, ?)',
    ).bind(spaceId, username.slice(0, 40), `acct:${spaceId}`, now),
    // recovery_hash 是恢复码时代留下的列：机制已经下架，但老库还需要这一列，
    // 所以统一写空串占位（它永远不会再被读到）。
    //
    // e2ee 三个列：老库第一次注册会带上默认值；新库由 0011 迁移加。
    env.DB.prepare(
      `INSERT INTO accounts (id, username, password_hash, salt, iterations, recovery_hash, space_id, created_at, email, email_verified, e2ee, dek_wrapped, kdf_salt, kdf_iterations)
       VALUES (?, ?, ?, ?, ?, '', ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).bind(
      accountId,
      username,
      credential.verifier,
      credential.salt,
      credential.iterations,
      spaceId,
      now,
      email,
      email ? 1 : 0,
      e2ee ? 1 : 0,
      e2ee?.dekWrapped ?? '',
      e2ee?.kdfSalt ?? '',
      e2ee?.kdfIterations ?? 0,
    ),
    env.DB.prepare(
      `INSERT INTO tokens (id, space_id, device_id, device_name, token_hash, revoked, created_at, last_used_at)
       VALUES (?, ?, ?, ?, ?, 0, ?, ?)`,
    ).bind(
      crypto.randomUUID(),
      spaceId,
      device,
      deviceName.trim().slice(0, 60),
      tokenHash,
      now,
      now,
    ),
  ]);

  // 刻意不写 subscriptions：注册只是建账号，**不送任何天数**。
  // 新账号在 /sync/status 里是 expired，兑换码或付费订单才会写入订阅。
  return { token, spaceId };
}

/**
 * POST /account/register —— 注册账号 = 建一份同步空间（**不送时长**）。
 *
 * 邀请码已整体下线：注册不看任何码，只靠邮箱验证码 + 每日上限
 * （默认 20）兜住 D1 写额度。新账号默认未开通，`/sync/status` 返回
 * expired；朋友用兑换码、陌生人用付费订单，才会写入 subscriptions。
 *
 * 新客户端会在 body 里带 `email` + `emailCode`：验证码由
 * `/account/signup/code` 提前发到邮箱，这里只核对，不通过就不建号 ——
 * 也就是说「发验证码」阶段不产生账号和同步空间，邮箱绑定和建号是同一步。
 * 两个字段都没带（旧版本客户端）时保持原来的行为，不绑邮箱。
 */
async function handleRegister(req: Request, env: Env): Promise<Response> {
  const body = await readBody(req);
  const username = normalizeUsername(text(body.username));
  const password = text(body.password);

  if (!USERNAME_RE.test(username)) {
    return json(
      { error: 'invalid_input', message: '用户名要 3–32 位，只能用字母、数字和下划线' },
      400,
    );
  }

  // 新客户端走 verifier：口令不上行，服务端只存它算出来的验证子。
  // 老客户端仍传 password，照旧由服务端派生 —— 两种都收，升级期间不互相挡。
  const provided = readCredential(body);
  let credential: { verifier: string; salt: string; iterations: number };
  if (provided) {
    credential = provided;
  } else {
    const passwordError = validatePassword(password);
    if (passwordError) {
      return json({ error: 'invalid_input', message: passwordError }, 400);
    }
    const iterations = await passwordIterations(env);
    const salt = randomSalt();
    credential = {
      verifier: await derivePassword(password, salt, iterations),
      salt,
      iterations,
    };
  }

  // 注册时会顺手把「包裹好的 DEK」一起传上来；没传就是老客户端，不加密。
  const material = readE2eeMaterial(body);

  if ((await signupsToday(env)) >= dailySignupLimit(env)) {
    return json(
      { error: 'signup_closed', message: '今天注册的人有点多，明天再试' },
      429,
    );
  }

  const existing = await env.DB.prepare(
    'SELECT id FROM accounts WHERE username = ?',
  )
    .bind(username)
    .first<{ id: string }>();
  if (existing) {
    return json(
      { error: 'username_taken', message: '这个用户名已经被占用了' },
      409,
    );
  }

  // 邮箱验证码：先核对，不通过就不往下建号。码本身留到建号成功才作废，
  // 用户名 / 邮箱之类的问题不会让用户白等一封新邮件。
  const rawEmail = text(body.email);
  const rawEmailCode = text(body.emailCode);
  let email: string | null = null;
  let signupCodeId: string | null = null;
  if (rawEmail || rawEmailCode) {
    email = normalizeEmail(rawEmail);
    if (!EMAIL_RE.test(email)) {
      return json({ error: 'invalid_input', message: '邮箱格式不对' }, 400);
    }
    const code = rawEmailCode.replace(/\s/g, '');
    if (!/^\d{6}$/.test(code)) {
      return json({ error: 'invalid_input', message: '验证码是 6 位数字' }, 400);
    }

    const taken = await env.DB.prepare(
      'SELECT id FROM accounts WHERE email = ? AND email_verified = 1',
    )
      .bind(email)
      .first<{ id: string }>();
    if (taken) {
      return json(
        { error: 'email_taken', message: '这个邮箱已经绑定了别的账号' },
        409,
      );
    }

    const row = await env.DB.prepare(
      `SELECT id, code_hash, attempts
         FROM signup_codes
        WHERE email = ? AND used = 0 AND expires_at > ?
        ORDER BY created_at DESC LIMIT 1`,
    )
      .bind(email, Date.now())
      .first<{ id: string; code_hash: string; attempts: number }>();

    if (!row) {
      return json(
        { error: 'code_expired', message: '验证码过期了，重新发送一次' },
        400,
      );
    }
    if (row.attempts >= EMAIL_CODE_MAX_ATTEMPTS) {
      await env.DB.prepare('UPDATE signup_codes SET used = 1 WHERE id = ?')
        .bind(row.id)
        .run();
      return json(
        { error: 'too_many_attempts', message: '验证码错太多次，重新发送一次' },
        400,
      );
    }
    const hash = await sha256Hex(code);
    if (!constantTimeEqual(hash, row.code_hash)) {
      await env.DB.prepare(
        'UPDATE signup_codes SET attempts = attempts + 1 WHERE id = ?',
      )
        .bind(row.id)
        .run();
      return json({ error: 'invalid_code', message: '验证码不对' }, 400);
    }
    signupCodeId = row.id;
  }

  try {
    const created = await createAccount(
      env,
      username,
      credential,
      text(body.deviceId),
      text(body.deviceName),
      email,
      material,
    );
    if (signupCodeId) {
      await env.DB.prepare('UPDATE signup_codes SET used = 1 WHERE id = ?')
        .bind(signupCodeId)
        .run();
    }
    return json({
      version: 1,
      username,
      spaceId: created.spaceId,
      token: created.token,
      e2ee: material !== null,
      dekWrapped: material?.dekWrapped ?? '',
      kdfSalt: material?.kdfSalt ?? '',
      kdfIterations: material?.kdfIterations ?? 0,
    });
  } catch (error) {
    // 并发注册撞上 UNIQUE：别把 500 甩给用户。邮箱唯一索引是新加的，
    // 冲突时要给「换个邮箱」的提示 —— 说成用户名被占用会把人带偏。
    if (uniqueViolationOn(error, 'email')) {
      return json(
        { error: 'email_taken', message: '这个邮箱已经绑定了别的账号' },
        409,
      );
    }
    if (`${error}`.toUpperCase().includes('UNIQUE')) {
      return json(
        { error: 'username_taken', message: '这个用户名已经被占用了' },
        409,
      );
    }
    throw error;
  }
}

/**
 * POST /account/login —— 换一枚本设备的 token。
 *
 * 标识可以是**用户名，也可以是邮箱**（含 @ 就当邮箱，见
 * loadAccountByIdentifier）。新客户端把字段叫 `identifier`；老客户端仍发
 * `username`，这里两个都读，老客户端的行为完全不变。
 *
 * 失败一律回同一句「账号/邮箱或密码不正确」：回「用户不存在」等于送攻击者
 * 一个枚举接口。
 */
async function handleLogin(req: Request, env: Env): Promise<Response> {
  const body = await readBody(req);
  const identifier = normalizeIdentifier(
    text(body.identifier) || text(body.username),
  );
  const password = text(body.password);
  const deviceId = text(body.deviceId);
  const deviceName = text(body.deviceName);
  const ip = clientIp(req);

  // 限流按「用户填的那个标识」计数。同一账号用用户名和邮箱登录会各算一份，
  // 这是有意的：查库之前拿不到 spaceId，硬要合并就得先查库再限流，等于
  // 给枚举开了口子。两种标识各自被限住，已经够用。
  const lockedUntil = await checkLoginGate(env, identifier, ip);
  if (lockedUntil > Date.now()) {
    const minutes = Math.max(1, Math.ceil((lockedUntil - Date.now()) / 60000));
    return json(
      {
        error: 'too_many_attempts',
        message: `密码错太多次，${minutes} 分钟后再试`,
      },
      429,
    );
  }

  const account = await loadAccountByIdentifier(env, identifier);

  // 两种登录方式都收：新客户端上行 verifier（口令没离开设备），
  // 老客户端仍上行 password，由服务端派生后比对。
  const providedVerifier = text(body.verifier);
  let ok = false;
  if (providedVerifier) {
    ok = constantTimeEqual(
      providedVerifier,
      account?.password_hash ?? DUMMY_VERIFIER,
    );
    ok = ok && !!account;
  } else {
    // 账号不存在也照跑一遍 PBKDF2：快速失败等于告诉对方这个标识没注册。
    const iterations = account?.iterations ?? (await passwordIterations(env));
    const salt = account?.salt ?? DUMMY_SALT;
    const computed = await derivePassword(password, salt, iterations);
    ok = !!account && constantTimeEqual(computed, account.password_hash);
  }

  if (!ok) {
    await recordLoginFailure(env, identifier, ip);
    return json(
      { error: 'invalid_credentials', message: '账号/邮箱或密码不正确' },
      401,
    );
  }

  await clearLoginFailures(env, identifier, ip);
  const token = await issueToken(env, account!.space_id, deviceId, deviceName);
  return json({
    version: 1,
    username: account!.username,
    spaceId: account!.space_id,
    token,
    e2ee: (account!.e2ee ?? 0) === 1,
    dekWrapped: account!.dek_wrapped ?? '',
    kdfSalt: account!.kdf_salt ?? '',
    kdfIterations: account!.kdf_iterations ?? 0,
  });
}

/**
 * POST /account/bind —— 老空间补绑账号（迁移用）。
 *
 * 老用户升级时 App 里还存着旧同步码，账号表里却没有记录。这个接口用
 * 「当前 token」证明身份，补一个账号，并把旧同步码转正成 tokens 表里的一行。
 * 转正的副作用是：以后吊销 token 才真的能吊销 —— 旧路径 `spaces.token_hash`
 * 会被抹成 `acct:<spaceId>`。
 */
async function handleBind(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const existing = await env.DB.prepare(
    'SELECT username FROM accounts WHERE space_id = ?',
  )
    .bind(auth.spaceId)
    .first<{ username: string }>();
  if (existing) {
    return json(
      {
        error: 'already_bound',
        message: `这个空间已经绑定了账号 ${existing.username}`,
        username: existing.username,
      },
      409,
    );
  }

  const body = await readBody(req);
  const username = normalizeUsername(text(body.username));
  const password = text(body.password);
  const formatError = validateCredentials(username, password);
  if (formatError) {
    return json({ error: 'invalid_input', message: formatError }, 400);
  }

  const taken = await env.DB.prepare(
    'SELECT id FROM accounts WHERE username = ?',
  )
    .bind(username)
    .first<{ id: string }>();
  if (taken) {
    return json(
      { error: 'username_taken', message: '这个用户名已经被占用了' },
      409,
    );
  }

  const iterations = await passwordIterations(env);
  const salt = randomSalt();
  const passwordHash = await derivePassword(password, salt, iterations);
  const now = Date.now();
  const deviceId = text(body.deviceId).trim() || `anon-${crypto.randomUUID()}`;
  const deviceName = text(body.deviceName).trim().slice(0, 60);
  const tokenHash = await sha256Hex(auth.token);

  await env.DB.batch([
    // recovery_hash 已废弃，写空串占位（列还在，老库不用改结构）。
    env.DB.prepare(
      `INSERT INTO accounts (id, username, password_hash, salt, iterations, recovery_hash, space_id, created_at)
       VALUES (?, ?, ?, ?, ?, '', ?, ?)`,
    ).bind(
      crypto.randomUUID(),
      username,
      passwordHash,
      salt,
      iterations,
      auth.spaceId,
      now,
    ),
    // 旧同步码转正：登记进 tokens，并把 legacy hash 抹掉。
    env.DB.prepare('UPDATE spaces SET token_hash = ? WHERE id = ?').bind(
      `acct:${auth.spaceId}`,
      auth.spaceId,
    ),
    env.DB.prepare(
      `INSERT OR IGNORE INTO tokens (id, space_id, device_id, device_name, token_hash, revoked, created_at, last_used_at)
       VALUES (?, ?, ?, ?, ?, 0, ?, ?)`,
    ).bind(
      crypto.randomUUID(),
      auth.spaceId,
      deviceId,
      deviceName,
      tokenHash,
      now,
      now,
    ),
  ]);

  return json({
    version: 1,
    username,
    spaceId: auth.spaceId,
    token: auth.token,
  });
}

/**
 * POST /account/recover —— 已停用：恢复码机制下架。
 *
 * 恢复码是「用户自己保管的一次性钥匙」，丢了就是死路；邮箱能随时重发，
 * 少一条链路反而少一个死角。现在找回密码只走邮箱
 * （`/account/password/forgot` + `/account/password/reset`）。
 *
 * 路由保留是为了让还没升级的老客户端收到一句人话，而不是 404
 * 「找不到同步接口」——那看起来像服务地址填错了。
 */
function handleRecoverDisabled(): Response {
  return json(
    {
      error: 'recovery_disabled',
      message: '恢复码已经停用，请用绑定的邮箱找回密码',
    },
    410,
  );
}

/**
 * POST /account/password —— 改密码。
 *
 * **已登录设备不需要旧密码**：持有有效 token 就等于拥有这个空间的全权，
 * 再要求旧密码只会制造「密码忘了 + 邮箱也没绑」的死局。
 *
 * 如果传了 `oldPassword` 就顺手校验一下（换密码时的习惯动作），填错直接拒。
 */
async function handleChangePassword(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const body = await readBody(req);
  const newPassword = text(body.newPassword);
  const oldPassword = text(body.oldPassword);

  const account = await loadAccountBySpace(env, auth.spaceId);

  if (!account) {
    return json(
      { error: 'no_account', message: '这个空间还没绑定账号，先绑定再用账号功能' },
      400,
    );
  }

  // 新凭据：优先 verifier（口令不上行），老客户端仍传 newPassword。
  const next = readCredential(body, 'new');
  let credential: { verifier: string; salt: string; iterations: number };
  if (next) {
    credential = next;
  } else {
    const passwordError = validatePassword(newPassword);
    if (passwordError) {
      return json({ error: 'invalid_input', message: passwordError }, 400);
    }
    const iterations = await passwordIterations(env);
    const salt = randomSalt();
    credential = {
      verifier: await derivePassword(newPassword, salt, iterations),
      salt,
      iterations,
    };
  }

  // 旧凭据校验（可选）：传了就核，填错直接拒。
  const oldVerifier = text(body.oldVerifier);
  if (oldVerifier || oldPassword) {
    const computed =
      oldVerifier ||
      (await derivePassword(oldPassword, account.salt, account.iterations));
    if (!constantTimeEqual(computed, account.password_hash)) {
      return json(
        { error: 'invalid_credentials', message: '旧密码不正确' },
        401,
      );
    }
  }

  // 开了加密的空间必须同时换「包裹好的 DEK」，否则新口令打不开旧密钥。
  const material = readE2eeMaterial(body);
  if (material && (account.e2ee ?? 0) !== 1) {
    return json(
      { error: 'not_encrypted', message: '这个空间还没开启加密，不需要更新密钥' },
      400,
    );
  }

  if (material) {
    await env.DB.prepare(
      `UPDATE accounts
          SET password_hash = ?, salt = ?, iterations = ?,
              dek_wrapped = ?, kdf_salt = ?, kdf_iterations = ?
        WHERE id = ?`,
    )
      .bind(
        credential.verifier,
        credential.salt,
        credential.iterations,
        material.dekWrapped,
        material.kdfSalt,
        material.kdfIterations,
        account.id,
      )
      .run();
  } else {
    await env.DB.prepare(
      'UPDATE accounts SET password_hash = ?, salt = ?, iterations = ? WHERE id = ?',
    )
      .bind(
        credential.verifier,
        credential.salt,
        credential.iterations,
        account.id,
      )
      .run();
  }

  return json({
    version: 1,
    ok: true,
    username: account.username,
    e2ee: (account.e2ee ?? 0) === 1,
  });
}

/**
 * POST /account/recovery/rotate —— 已停用，和 `/account/recover` 一起下架。
 *
 * 保留路由只为老客户端能得到「恢复码已停用」这句人话，而不是 404。
 */
function handleRotateRecoveryDisabled(): Response {
  return json(
    {
      error: 'recovery_disabled',
      message: '恢复码已经停用，不需要再保存或重新生成',
    },
    410,
  );
}

// ---------------------------------------------------------------- 邮箱接口

/**
 * POST /account/signup/code —— 注册前给邮箱发验证码。
 *
 * 这时还没有账号：验证码只用来证明「这个邮箱是用户的」，和同步空间
 * 没有关系。建号时 `/account/register` 带着 email + emailCode 一起来，
 * 核过才创建账号，失败就什么都不留。
 */
async function handleSignupCode(
  req: Request,
  env: Env,
): Promise<Response> {
  const body = await readBody(req);
  const email = normalizeEmail(text(body.email));
  if (!EMAIL_RE.test(email)) {
    return json({ error: 'invalid_input', message: '邮箱格式不对' }, 400);
  }

  const taken = await env.DB.prepare(
    'SELECT id FROM accounts WHERE email = ? AND email_verified = 1',
  )
    .bind(email)
    .first<{ id: string }>();
  if (taken) {
    return json(
      { error: 'email_taken', message: '这个邮箱已经绑定了别的账号' },
      409,
    );
  }

  // 同一邮箱每小时最多 5 封。
  const since = Date.now() - 60 * 60 * 1000;
  const recent = await env.DB.prepare(
    'SELECT COUNT(*) AS n FROM signup_codes WHERE email = ? AND created_at >= ?',
  )
    .bind(email, since)
    .first<{ n: number }>();
  if ((recent?.n ?? 0) >= 5) {
    return json(
      { error: 'too_many_requests', message: '验证码发得太频繁，过一会儿再试' },
      429,
    );
  }

  const code = randomEmailCode();
  const codeHash = await sha256Hex(code);
  const now = Date.now();
  await env.DB.batch([
    env.DB.prepare(
      'UPDATE signup_codes SET used = 1 WHERE email = ? AND used = 0',
    ).bind(email),
    env.DB.prepare(
      `INSERT INTO signup_codes (id, email, code_hash, expires_at, attempts, used, created_at)
       VALUES (?, ?, ?, ?, 0, 0, ?)`,
    ).bind(
      crypto.randomUUID(),
      email,
      codeHash,
      now + EMAIL_CODE_TTL_MS,
      now,
    ),
  ]);

  try {
    await sendMail(env, email, '朝暮Todo 注册验证码', emailCodeHtml(code));
  } catch (error) {
    if (error instanceof MailError) {
      return json({ error: 'mail_failed', message: error.message }, error.status);
    }
    throw error;
  }

  return json({ version: 1, ok: true });
}

/** POST /account/email —— 设置 / 更换邮箱，给这个邮箱发验证码。 */
async function handleSetEmail(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const body = await readBody(req);
  const email = normalizeEmail(text(body.email));
  if (!EMAIL_RE.test(email)) {
    return json({ error: 'invalid_input', message: '邮箱格式不对' }, 400);
  }

  const account = await env.DB.prepare(
    'SELECT id, email FROM accounts WHERE space_id = ?',
  )
    .bind(auth.spaceId)
    .first<{ id: string; email: string | null }>();
  if (!account) {
    return json(
      { error: 'no_account', message: '这个空间还没绑定账号，先绑定再用邮箱' },
      400,
    );
  }

  // 同一账号每小时最多 5 封，别让这里变成邮件轰炸机。
  const since = Date.now() - 60 * 60 * 1000;
  const recent = await env.DB.prepare(
    "SELECT COUNT(*) AS n FROM email_codes WHERE account_id = ? AND purpose = 'verify' AND created_at >= ?",
  )
    .bind(account.id, since)
    .first<{ n: number }>();
  if ((recent?.n ?? 0) >= 5) {
    return json(
      { error: 'too_many_requests', message: '验证码发得太频繁，过一会儿再试' },
      429,
    );
  }

  const taken = await env.DB.prepare(
    'SELECT id FROM accounts WHERE email = ? AND id != ?',
  )
    .bind(email, account.id)
    .first<{ id: string }>();
  if (taken) {
    return json(
      { error: 'email_taken', message: '这个邮箱已经绑定了别的账号' },
      409,
    );
  }

  try {
    await sendEmailCode(env, account.id, email, 'verify');
  } catch (error) {
    if (error instanceof MailError) {
      return json({ error: 'mail_failed', message: error.message }, error.status);
    }
    throw error;
  }

  return json({ version: 1, ok: true });
}

/** POST /account/email/verify —— 提交 6 位验证码，邮箱绑定生效。 */
async function handleVerifyEmail(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const body = await readBody(req);
  const code = text(body.code).replace(/\s/g, '');
  if (!/^\d{6}$/.test(code)) {
    return json(
      { error: 'invalid_input', message: '验证码是 6 位数字' },
      400,
    );
  }

  const account = await env.DB.prepare(
    'SELECT id FROM accounts WHERE space_id = ?',
  )
    .bind(auth.spaceId)
    .first<{ id: string }>();
  if (!account) {
    return json(
      { error: 'no_account', message: '这个空间还没绑定账号' },
      400,
    );
  }

  const row = await env.DB.prepare(
    `SELECT id, email, code_hash, attempts
       FROM email_codes
      WHERE account_id = ? AND purpose = 'verify' AND used = 0 AND expires_at > ?
      ORDER BY created_at DESC LIMIT 1`,
  )
    .bind(account.id, Date.now())
    .first<{
      id: string;
      email: string;
      code_hash: string;
      attempts: number;
    }>();

  if (!row) {
    return json(
      { error: 'code_expired', message: '验证码过期了，重新发送一次' },
      400,
    );
  }
  if (row.attempts >= EMAIL_CODE_MAX_ATTEMPTS) {
    await env.DB.prepare('UPDATE email_codes SET used = 1 WHERE id = ?')
      .bind(row.id)
      .run();
    return json(
      { error: 'too_many_attempts', message: '验证码错太多次，重新发送一次' },
      400,
    );
  }

  const hash = await sha256Hex(code);
  if (!constantTimeEqual(hash, row.code_hash)) {
    await env.DB.prepare(
      'UPDATE email_codes SET attempts = attempts + 1 WHERE id = ?',
    )
      .bind(row.id)
      .run();
    return json({ error: 'invalid_code', message: '验证码不对' }, 400);
  }

  // 写库前再查一次占用。发码时那次检查挡不住「两个账号先后给同一邮箱
  // 发码、再分别验证」：发码阶段 accounts.email 还是空的，两边都能通过。
  // 这里是应用层的最后一道闸门 —— 数据库上还有 idx_accounts_email_unique
  // 兜住真正的并发（两个请求在对方写库前都查完的情况）。
  const taken = await env.DB.prepare(
    'SELECT id FROM accounts WHERE email = ? AND email_verified = 1 AND id != ?',
  )
    .bind(row.email, account.id)
    .first<{ id: string }>();
  if (taken) {
    return json(
      { error: 'email_taken', message: '这个邮箱已经绑定了别的账号' },
      409,
    );
  }

  try {
    await env.DB.batch([
      // 账号那行先写：万一两条语句没落在同一个事务里，失败也停在
      // 「邮箱没绑上」这一侧，而不是「码作废了、邮箱还是空的」。
      env.DB.prepare(
        'UPDATE accounts SET email = ?, email_verified = 1 WHERE id = ?',
      ).bind(row.email, account.id),
      env.DB.prepare('UPDATE email_codes SET used = 1 WHERE id = ?').bind(
        row.id,
      ),
    ]);
  } catch (error) {
    // 并发验证同一邮箱：上面那次复查可能和对方错开，这里由唯一索引拒掉。
    // 转成和注册时一样的 409，别让用户看到「服务器错误」。
    if (uniqueViolationOn(error, 'email')) {
      return json(
        { error: 'email_taken', message: '这个邮箱已经绑定了别的账号' },
        409,
      );
    }
    throw error;
  }

  return json({ version: 1, ok: true, email: row.email });
}

/**
 * POST /account/password/forgot —— 发重置验证码。
 *
 * **永远返回同一句**：邮箱没绑定、邮箱不存在、发得太频繁，都不给区分，
 * 否则这就是一个现成的邮箱枚举接口。
 */
async function handleForgotPassword(
  req: Request,
  env: Env,
): Promise<Response> {
  const body = await readBody(req);
  const email = normalizeEmail(text(body.email));
  const generic = json({
    version: 1,
    ok: true,
    message: '如果这个邮箱绑定了账号，验证码已经发出',
  });

  if (!EMAIL_RE.test(email)) return generic;

  // 同一个邮箱每小时最多 3 封。超了也静默返回，不暴露。
  const since = Date.now() - 60 * 60 * 1000;
  const recent = await env.DB.prepare(
    "SELECT COUNT(*) AS n FROM email_codes WHERE email = ? AND purpose = 'reset' AND created_at >= ?",
  )
    .bind(email, since)
    .first<{ n: number }>();
  if ((recent?.n ?? 0) >= 3) return generic;

  const account = await env.DB.prepare(
    'SELECT id FROM accounts WHERE email = ? AND email_verified = 1',
  )
    .bind(email)
    .first<{ id: string }>();
  if (!account) return generic;

  try {
    await sendEmailCode(env, account.id, email, 'reset');
  } catch (error) {
    // 发信失败是全局问题（没配 Key / 服务挂了），不构成邮箱枚举。
    if (error instanceof MailError) {
      return json({ error: 'mail_failed', message: error.message }, error.status);
    }
    throw error;
  }

  return generic;
}

/** POST /account/password/reset —— 邮箱 + 验证码 + 新密码，重置并登录。 */
async function handleResetPassword(
  req: Request,
  env: Env,
): Promise<Response> {
  const body = await readBody(req);
  const email = normalizeEmail(text(body.email));
  const code = text(body.code).replace(/\s/g, '');
  const newPassword = text(body.newPassword);
  const next = readCredential(body, 'new');

  if (!EMAIL_RE.test(email)) {
    return json(
      { error: 'invalid_reset', message: '邮箱或验证码不正确' },
      401,
    );
  }
  if (!next) {
    const passwordError = validatePassword(newPassword);
    if (passwordError) {
      return json({ error: 'invalid_input', message: passwordError }, 400);
    }
  }
  if (!/^\d{6}$/.test(code)) {
    return json(
      { error: 'invalid_reset', message: '邮箱或验证码不正确' },
      401,
    );
  }

  const account = await env.DB.prepare(
    'SELECT id, username, space_id FROM accounts WHERE email = ? AND email_verified = 1',
  )
    .bind(email)
    .first<{ id: string; username: string; space_id: string }>();
  if (!account) {
    return json(
      { error: 'invalid_reset', message: '邮箱或验证码不正确' },
      401,
    );
  }

  const row = await env.DB.prepare(
    `SELECT id, code_hash, attempts
       FROM email_codes
      WHERE account_id = ? AND purpose = 'reset' AND used = 0 AND expires_at > ?
      ORDER BY created_at DESC LIMIT 1`,
  )
    .bind(account.id, Date.now())
    .first<{ id: string; code_hash: string; attempts: number }>();

  if (!row) {
    return json(
      { error: 'code_expired', message: '验证码过期了，重新发一封' },
      400,
    );
  }
  if (row.attempts >= EMAIL_CODE_MAX_ATTEMPTS) {
    await env.DB.prepare('UPDATE email_codes SET used = 1 WHERE id = ?')
      .bind(row.id)
      .run();
    return json(
      { error: 'too_many_attempts', message: '验证码错太多次，重新发一封' },
      400,
    );
  }

  const hash = await sha256Hex(code);
  if (!constantTimeEqual(hash, row.code_hash)) {
    await env.DB.prepare(
      'UPDATE email_codes SET attempts = attempts + 1 WHERE id = ?',
    )
      .bind(row.id)
      .run();
    return json(
      { error: 'invalid_reset', message: '邮箱或验证码不正确' },
      401,
    );
  }

  // 新凭据：优先 verifier；老客户端仍传 newPassword，由服务端派生。
  let credential: { verifier: string; salt: string; iterations: number };
  if (next) {
    credential = next;
  } else {
    const iterations = await passwordIterations(env);
    const salt = randomSalt();
    credential = {
      verifier: await derivePassword(newPassword, salt, iterations),
      salt,
      iterations,
    };
  }

  // 这台设备还留着 DEK 时会把「新口令包裹好的一份」一起传上来 ——
  // 这是「忘了密码但有旧设备」保住数据的唯一路径。没传就只重置登录口令。
  const material = readE2eeMaterial(body);
  const wasEncrypted = await e2eeEnabled(env, account.space_id);

  const update = material
    ? env.DB.prepare(
        `UPDATE accounts
            SET password_hash = ?, salt = ?, iterations = ?,
                dek_wrapped = ?, kdf_salt = ?, kdf_iterations = ?
          WHERE id = ?`,
      ).bind(
        credential.verifier,
        credential.salt,
        credential.iterations,
        material.dekWrapped,
        material.kdfSalt,
        material.kdfIterations,
        account.id,
      )
    : env.DB.prepare(
        'UPDATE accounts SET password_hash = ?, salt = ?, iterations = ? WHERE id = ?',
      ).bind(
        credential.verifier,
        credential.salt,
        credential.iterations,
        account.id,
      );

  await env.DB.batch([
    env.DB.prepare('UPDATE email_codes SET used = 1 WHERE id = ?').bind(row.id),
    update,
  ]);

  const token = await issueToken(
    env,
    account.space_id,
    text(body.deviceId),
    text(body.deviceName),
  );
  return json({
    version: 1,
    username: account.username,
    spaceId: account.space_id,
    token,
    e2ee: material !== null || wasEncrypted,
    dekWrapped: material?.dekWrapped ?? '',
    kdfSalt: material?.kdfSalt ?? '',
    kdfIterations: material?.kdfIterations ?? 0,
  });
}

/**
 * POST /account/delete —— 注销账号：确认密码后，把这个账号连同它的同步空间
 * 一起删除。
 *
 * 这是唯一能真正销毁同步空间的入口。「退出登录」只吊销当前这枚 token，
 * 云端数据还在；注销才会把空间从服务端抹掉。
 *
 * 三条约束：
 *
 * 1. **只删自己**。所有 DELETE 都带 `space_id` / `account_id` 条件；没有
 *    账号的空间（老式手填同步码）一律拒绝，别让一次误点带走别人的数据。
 * 2. **要密码**。能碰到这台设备的人不该一键删掉账号；忘了密码就先走
 *    邮箱验证码重设，再回来注销。
 * 3. **一个 batch**。D1 的 batch 是事务，要么全删要么全不删，不会留下
 *    孤儿 space 或半个账号。
 *
 * 用户名删完立刻释放，可以重新注册同名账号。
 */
async function handleDeleteAccount(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const account = await env.DB.prepare(
    'SELECT id, username, password_hash, salt, iterations FROM accounts WHERE space_id = ?',
  )
    .bind(auth.spaceId)
    .first<{
      id: string;
      username: string;
      password_hash: string;
      salt: string;
      iterations: number;
    }>();
  if (!account) {
    return json(
      {
        error: 'not_an_account',
        message: '这个同步空间还没有绑定账号，用「断开连接」就行',
      },
      409,
    );
  }

  const body = await readBody(req);
  const password = text(body.password);
  const verifier = text(body.verifier);
  if (!password && !verifier) {
    return json(
      { error: 'needs_password', message: '请输入账号密码确认' },
      400,
    );
  }

  const ip = clientIp(req);
  const lockedUntil = await checkLoginGate(env, account.username, ip);
  if (lockedUntil > Date.now()) {
    const minutes = Math.max(1, Math.ceil((lockedUntil - Date.now()) / 60000));
    return json(
      {
        error: 'too_many_attempts',
        message: `密码错太多次，${minutes} 分钟后再试`,
      },
      429,
    );
  }

  // verifier 是新客户端上行的（口令不出设备）；老客户端传 password。
  const hash =
    verifier ||
    (await derivePassword(password, account.salt, account.iterations));
  if (!constantTimeEqual(hash, account.password_hash)) {
    // 和登录共用同一套失败计数：注销不能变成绕过限流的撞库入口。
    await recordLoginFailure(env, account.username, ip);
    return json(
      { error: 'invalid_password', message: '密码不正确，账号没有被删除' },
      401,
    );
  }

  // 新表可能还没建（Worker 先上线、schema.sql 后执行）。缺表时退化成「只删
  // 数据」：注销本身绝不能因为清理登记失败而被卡住 —— 那是最糟的结果。
  const canPurgeBlobs = await hasTable(env, 'blob_purge');

  await env.DB.batch([
    // ① 登记：这个空间的图片要清掉（cron 按 space_id 前缀删）。
    //    和下面 10 条放进同一个事务，保证「注销成功」一定伴随「清理已登记」，
    //    不存在漏登记的可能 —— 这是把登记塞进 batch 的唯一理由。
    ...(canPurgeBlobs
      ? [
          env.DB.prepare(
            'INSERT OR REPLACE INTO blob_purge (space_id, created_at) VALUES (?, ?)',
          ).bind(auth.spaceId, Date.now()),
          // ② 顺带清掉这个空间在「延迟删除队列」里的残留行。
          env.DB.prepare('DELETE FROM blob_gc WHERE space_id = ?').bind(
            auth.spaceId,
          ),
        ]
      : []),
    // 订阅行跟着空间一起删。订阅表可能还没建（代码先上线、迁移后跑），
    // 所以只在表存在时才删 —— 否则注销接口会 500，用户连账号都删不掉。
    ...((await hasTable(env, 'subscriptions'))
      ? [
          env.DB.prepare('DELETE FROM subscriptions WHERE space_id = ?').bind(
            auth.spaceId,
          ),
        ]
      : []),
    env.DB.prepare('DELETE FROM tokens WHERE space_id = ?').bind(auth.spaceId),
    env.DB.prepare('DELETE FROM records WHERE space_id = ?').bind(auth.spaceId),
    env.DB.prepare('DELETE FROM changes WHERE space_id = ?').bind(auth.spaceId),
    env.DB.prepare('DELETE FROM devices WHERE space_id = ?').bind(auth.spaceId),
    env.DB.prepare('DELETE FROM pair_codes WHERE space_id = ?').bind(
      auth.spaceId,
    ),
    env.DB.prepare('DELETE FROM email_codes WHERE account_id = ?').bind(
      account.id,
    ),
    env.DB.prepare('DELETE FROM accounts WHERE id = ?').bind(account.id),
    env.DB.prepare('DELETE FROM spaces WHERE id = ?').bind(auth.spaceId),
    // 只清这个用户名自己的失败计数；`ip:*` 是其他用户共用的，别动。
    env.DB.prepare('DELETE FROM login_attempts WHERE key = ?').bind(
      `u:${account.username}`,
    ),
  ]);

  return json({ version: 1, ok: true, username: account.username });
}

/** POST /account/logout —— 吊销当前这枚 token，其它设备不受影响。 */
async function handleLogout(env: Env, auth: Auth): Promise<Response> {
  if (auth.tokenId) {
    await env.DB.prepare('UPDATE tokens SET revoked = 1 WHERE id = ?')
      .bind(auth.tokenId)
      .run();
  }
  // 旧同步码（tokenId 为 null）没法单独吊销：此时空间还没绑账号，抹掉
  // spaces.token_hash 会让这个空间的所有设备一起掉线。留给 bind 去转正。
  return json({ version: 1, ok: true });
}

/** GET /account/me —— 账号信息 + 设备列表。 */
async function handleMe(env: Env, auth: Auth): Promise<Response> {
  const account = await env.DB.prepare(
    'SELECT username, email, email_verified FROM accounts WHERE space_id = ?',
  )
    .bind(auth.spaceId)
    .first<{ username: string; email: string | null; email_verified: number }>();

  const { results } = await env.DB.prepare(
    `SELECT id, device_id, device_name, created_at, revoked
       FROM tokens WHERE space_id = ?
      ORDER BY created_at DESC`,
  )
    .bind(auth.spaceId)
    .all<{
      id: string;
      device_id: string;
      device_name: string;
      created_at: number;
      revoked: number;
    }>();

  return json({
    version: 1,
    spaceId: auth.spaceId,
    username: account?.username ?? '',
    email: account?.email ?? '',
    emailVerified: account?.email_verified === 1,
    subscription: await readSubscription(env, auth.spaceId),
    devices: results.map((row) => ({
      deviceId: row.device_id,
      deviceName: row.device_name,
      createdAt: row.created_at,
      revoked: row.revoked === 1,
      current: auth.tokenId != null && row.id === auth.tokenId,
    })),
  });
}

/**
 * POST /account/redeem —— 用兑换码开通 / 续期专业版。
 *
 * 兑换码是朋友这条路的唯一入口：管理员用 `new-gift.ps1` 生成码，用户在这里
 * 核销。一个码只能用一次。
 *
 * 并发安全靠「条件更新 + 检查 meta.changes」，不是「先查 used_at 再改」——
 * 后者两个请求同时进来会都看到未使用，双双加时长。
 */
async function handleRedeem(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const body = await readBody(req);
  // 用户复制过来的码可能带空格、连字符、小写，统一归一化再算哈希。
  const code = text(body.code).replace(/[\s-]/g, '').toUpperCase();
  if (code.length < 8) {
    return json({ error: 'invalid_code', message: '兑换码格式不对' }, 400);
  }

  const codeHash = await sha256Hex(code);
  // `permanent` 是 0009 迁移加的列。代码先上线、迁移后跑时不能让整个
  // 兑换接口 500：查不到这一列就退回旧查询，按「非永久」处理。
  type RedeemRow = { days: number; permanent: number; used_at: number | null };
  let row: RedeemRow | null;
  try {
    row = await env.DB.prepare(
      'SELECT days, permanent, used_at FROM redeem_codes WHERE code_hash = ?',
    )
      .bind(codeHash)
      .first<RedeemRow>();
  } catch {
    const legacy = await env.DB.prepare(
      'SELECT days, used_at FROM redeem_codes WHERE code_hash = ?',
    )
      .bind(codeHash)
      .first<{ days: number; used_at: number | null }>();
    row = legacy ? { ...legacy, permanent: 0 } : null;
  }

  if (!row) {
    return json({ error: 'invalid_code', message: '兑换码不存在' }, 404);
  }
  if (row.used_at) {
    return json({ error: 'code_used', message: '这个兑换码已经被用过了' }, 409);
  }

  const now = Date.now();
  const claim = await env.DB.prepare(
    'UPDATE redeem_codes SET used_at = ?, used_space_id = ? WHERE code_hash = ? AND used_at IS NULL',
  )
    .bind(now, auth.spaceId, codeHash)
    .run();

  // changes 为 0 说明另一个请求抢先兑换了，同一个码绝不重复加时长。
  if ((claim.meta?.changes ?? 0) === 0) {
    return json({ error: 'code_used', message: '这个兑换码已经被用过了' }, 409);
  }

  const permanent = row.permanent === 1;
  await grantSubscription(
    env,
    auth.spaceId,
    row.days,
    'redeem',
    null,
    permanent,
  );

  const subscription = await readSubscription(env, auth.spaceId);
  if (!subscription) {
    // 码已经核销了但订阅读不出来：不该发生，也不该吞掉。
    return json(
      { error: 'not_ready', message: '订阅已记录，但服务端还没准备好，请稍后重试' },
      503,
    );
  }

  // days = -1 表示永久，客户端据此显示「永久」而不是「剩余 N 天」。
  return json({
    version: 1,
    days: permanent ? -1 : row.days,
    ...subscription,
  });
}

// ---------------------------------------------------------------- 付费订单
//
// 「扫码支付 → 开通专业版」的订单台账。
//
// 个人收款码没有支付回调，所以这里走**半自动**闭环：
//   下单 → 用户付款时把 6 位短码填进备注 → 点「我已付款」→ 管理员核销 → 开通
//
// 以后接第三方聚合支付，只需要在 `/billing/notify` 里补验签，然后复用
// `confirmOrder()` 那套「条件更新 + 加天数」，订单模型一行不用改。

interface OrderRow {
  id: string;
  space_id: string;
  days: number;
  amount_cents: number;
  status: string;
  short_code: string;
  source: string;
  external_id: string | null;
  created_at: number;
  expires_at: number;
  paid_at: number | null;
  /** LEFT JOIN accounts 带出来的，只有管理端列表有。 */
  username?: string | null;
  email?: string | null;
}

/** 用户填在支付备注里的 6 位码：去掉 0/O/1/I 这些容易看错的字符。 */
function randomShortCode(length = 6): string {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const bytes = new Uint8Array(length);
  crypto.getRandomValues(bytes);
  let out = '';
  for (const byte of bytes) out += alphabet[byte % alphabet.length];
  return out;
}

/**
 * 按天数查价格（分）。不在允许档位里就返回 null。
 *
 * 价格由服务端决定，客户端只负责显示。当前定价：月付 ¥5（500 分）、
 * 年付 ¥50（5000 分）。调价优先改 `wrangler.toml` 的 vars；改这里的
 * fallback 是为了让「没配 vars 的部署」也拿到新默认价。
 */
function planCents(env: Env, days: number): number | null {
  const key = ORDER_PLANS[days];
  if (!key) return null;
  const fallback = days === 30 ? 500 : 5000;
  const raw = Number(env[key as keyof Env] ?? '');
  return Number.isFinite(raw) && raw > 0 ? Math.round(raw) : fallback;
}

/** 订单视图：只暴露客户端需要的字段，内部列不外泄。 */
function orderView(row: OrderRow) {
  return {
    id: row.id,
    days: row.days,
    amountCents: row.amount_cents,
    status: row.status,
    shortCode: row.short_code,
    createdAt: row.created_at,
    expiresAt: row.expires_at,
    paidAt: row.paid_at,
  };
}

/** 读一个订单；顺手把超时未付的 pending 判成 expired（只影响返回，不改库）。 */
async function readOrder(env: Env, orderId: string): Promise<OrderRow | null> {
  const row = await env.DB.prepare('SELECT * FROM orders WHERE id = ?')
    .bind(orderId)
    .first<OrderRow>();
  if (!row) return null;
  if (row.status === 'pending' && row.expires_at < Date.now()) {
    return { ...row, status: 'expired' };
  }
  return row;
}

/** GET /billing/config —— 价格、收款码、说明文案都给服务端决定。 */
async function handleBillingConfig(env: Env): Promise<Response> {
  return json({
    version: 1,
    payQrUrl: (env.PAY_QR_URL ?? '').trim(),
    plans: [
      { days: 30, amountCents: planCents(env, 30) ?? 500, label: '月付' },
      { days: 365, amountCents: planCents(env, 365) ?? 5000, label: '年付' },
    ],
    // 文案放服务端：改提示语不用发新版 App。
    hint: '付款时请在备注里写上这个订单号；付完回本页点「我已付款」，确认后自动开通。',
  });
}

/** POST /billing/order —— 建单。同一空间最多留一张未支付的单。 */
async function handleCreateOrder(
  req: Request,
  env: Env,
  auth: Auth,
): Promise<Response> {
  const body = await readBody(req);
  // 这里的 text() 是给「body 字段一律是字符串」那套接口用的，它对 number
  // 返回空串；而 days 客户端是按数字传的，所以单独转一次。
  const rawDays = body.days;
  const days = typeof rawDays === 'number'
    ? Math.round(rawDays)
    : Number(String(rawDays ?? '').trim() || '30');
  const cents = planCents(env, days);
  if (cents === null) {
    // 价格由服务端定：客户端传什么天数都行的话，等于把定价权交出去。
    return json({ error: 'invalid_plan', message: '没有这个购买档位' }, 400);
  }

  // 用户重复点「开通」不该堆一屏订单：还在有效期内的那张直接复用。
  const existing = await env.DB.prepare(
    `SELECT * FROM orders
      WHERE space_id = ? AND status IN ('pending','submitted') AND expires_at > ?
      ORDER BY created_at DESC LIMIT 1`,
  )
    .bind(auth.spaceId, Date.now())
    .first<OrderRow>();
  if (existing) {
    return json({ version: 1, ...orderView(existing), reused: true });
  }

  const now = Date.now();
  // 短码是全局唯一索引：撞了就换一个重试（32^6 下基本一次就中）。
  for (let attempt = 0; attempt < 5; attempt++) {
    const id = crypto.randomUUID();
    const shortCode = randomShortCode();
    try {
      await env.DB.prepare(
        `INSERT INTO orders (id, space_id, days, amount_cents, status, short_code, source, created_at, expires_at)
         VALUES (?, ?, ?, ?, 'pending', ?, 'manual', ?, ?)`,
      )
        .bind(id, auth.spaceId, days, cents, shortCode, now, now + ORDER_TTL_MS)
        .run();
      return json({
        version: 1,
        id,
        days,
        amountCents: cents,
        status: 'pending',
        shortCode,
        createdAt: now,
        expiresAt: now + ORDER_TTL_MS,
        paidAt: null,
      });
    } catch {
      // 唯一索引冲突：换一个短码再来。
    }
  }
  return json({ error: 'order_failed', message: '下单失败，稍后再试' }, 500);
}

/** GET /billing/order/:id */
async function handleGetOrder(
  env: Env,
  spaceId: string,
  orderId: string,
): Promise<Response> {
  const row = await readOrder(env, orderId);
  // 别人的订单一律当成不存在：不给「这个 id 存在但不是你的」这种信息。
  if (!row || row.space_id !== spaceId) {
    return json({ error: 'not_found', message: '没有这个订单' }, 404);
  }
  return json({ version: 1, ...orderView(row) });
}

/**
 * GET /billing/order/current —— 我手上还有没有没结的单。
 *
 * 购买页重新进入时靠它把「已付款、等确认」接回来。没有这个接口的话，
 * 用户付完款、点过「我已付款」、退出页面再进来，只看到「账号还没开通」和
 * 一个空白的下单入口 —— 他的感受是「钱被吞了」。
 *
 * 只认两种单：
 *   - `submitted`：已经点过「我已付款」，等你核对，**永久有效**；
 *   - 未超时的 `pending`：还在付款窗口里。
 * `paid` / 超时的 `pending` 都不返回 —— 前者已经体现在订阅里，后者该重新下单。
 */
async function handleCurrentOrder(
  env: Env,
  spaceId: string,
): Promise<Response> {
  const now = Date.now();
  const row = await env.DB.prepare(
    `SELECT * FROM orders
      WHERE space_id = ?
        AND (status = 'submitted' OR (status = 'pending' AND expires_at > ?))
      ORDER BY created_at DESC
      LIMIT 1`,
  )
    .bind(spaceId, now)
    .first<OrderRow>();
  return json({ version: 1, order: row ? orderView(row) : null });
}

/** POST /billing/order/:id/submit —— 用户点「我已付款」。 */
async function handleSubmitOrder(
  env: Env,
  spaceId: string,
  orderId: string,
): Promise<Response> {
  const row = await readOrder(env, orderId);
  if (!row || row.space_id !== spaceId) {
    return json({ error: 'not_found', message: '没有这个订单' }, 404);
  }
  if (row.status === 'paid') return json({ version: 1, ...orderView(row) });
  if (row.status !== 'pending' && row.status !== 'submitted') {
    return json(
      { error: 'order_closed', message: '这个订单已经关闭，请重新下单' },
      409,
    );
  }

  await env.DB.prepare(
    "UPDATE orders SET status = 'submitted' WHERE id = ? AND status IN ('pending','submitted')",
  )
    .bind(orderId)
    .run();

  const fresh = await readOrder(env, orderId);
  return json({
    version: 1,
    ...orderView(fresh ?? { ...row, status: 'submitted' }),
  });
}

/**
 * POST /billing/order/:id/reopen —— 用户点错了：撤回「我已付款」。
 *
 * 只把还没核销的单退回 `pending`，顺带把付款窗口重新算 30 分钟；订单 id
 * 和备注短码不变，用户重新扫同一张收款码、填同一个短码即可。已经 `paid`
 * 的单不能撤回：原样返回 `paid`，客户端据此直接切到「已开通」。
 *
 * 条件更新防并发：管理员刚核销完的话这里 changes = 0，重读出来就是
 * `paid`，绝不会把已开通的订单改回待付款。
 */
async function handleReopenOrder(
  env: Env,
  spaceId: string,
  orderId: string,
): Promise<Response> {
  const row = await readOrder(env, orderId);
  if (!row || row.space_id !== spaceId) {
    return json({ error: 'not_found', message: '没有这个订单' }, 404);
  }
  if (row.status === 'paid') {
    return json({ version: 1, ...orderView(row) });
  }

  const now = Date.now();
  const nextExpires = now + ORDER_TTL_MS;
  const result = await env.DB.prepare(
    "UPDATE orders SET status = 'pending', expires_at = ? WHERE id = ? AND status IN ('pending','submitted')",
  )
    .bind(nextExpires, orderId)
    .run();
  const fresh = await readOrder(env, orderId);

  if ((result.meta?.changes ?? 0) === 0) {
    // 没改到行：要么刚好被核销成 paid，要么状态已经变了。如实返回当前状态。
    return json({
      version: 1,
      ...(fresh ? orderView(fresh) : orderView(row)),
    });
  }
  return json({
    version: 1,
    ...orderView(
      fresh ?? { ...row, status: 'pending', expires_at: nextExpires },
    ),
  });
}

/**
 * 管理端鉴权：`x-admin-token` 必须等于 ADMIN_TOKEN，或者带上登录后种的
 * 面板 cookie（值是 HMAC，不含明文口令）。没配就 503。
 */
async function checkAdmin(req: Request, env: Env): Promise<Response | null> {
  const expected = (env.ADMIN_TOKEN ?? '').trim();
  if (!expected) {
    // 不配密钥 = 人人可核销，所以宁可整块关掉。
    return json(
      { error: 'admin_disabled', message: '还没配置 ADMIN_TOKEN' },
      503,
    );
  }
  const got = (req.headers.get('x-admin-token') ?? '').trim();
  if (got && constantTimeEqual(got, expected)) return null;
  if (await panelAuthed(req, env)) return null;
  return json({ error: 'unauthorized' }, 401);
}

/** 订单列表的状态过滤。白名单拼 SQL，绝不把 query 参数直接拼进去。 */
const ORDER_STATUS_FILTERS: Record<string, string> = {
  open: "'pending','submitted'",
  pending: "'pending'",
  submitted: "'submitted'",
  paid: "'paid'",
  all: '',
};

/**
 * GET /billing/orders —— 管理端订单列表。
 *
 * query 参数（都可以不传，不传就和以前一样：近 48 小时的待核销单）：
 *   hours   往前看多少小时，默认 48，最多 90 天
 *   status  open（默认）/ pending / submitted / paid / all
 *
 * 顺带 join 出 username / email：管理页要显示「谁下的单」，
 * 否则盯着一串 space_id 根本对不上人。
 */
async function handleListOrders(env: Env, url: URL): Promise<Response> {
  const hoursRaw = Number(url.searchParams.get('hours') ?? '');
  const hours = Number.isFinite(hoursRaw) && hoursRaw > 0
    ? Math.min(Math.floor(hoursRaw), 24 * 90)
    : 48;
  const statusKey = (url.searchParams.get('status') ?? 'open').trim().toLowerCase();
  const statusSql = ORDER_STATUS_FILTERS[statusKey] ?? ORDER_STATUS_FILTERS.open;

  const where = ['o.created_at > ?'];
  const binds: (string | number)[] = [Date.now() - hours * 3600 * 1000];
  if (statusSql) where.push(`o.status IN (${statusSql})`);

  const { results } = await env.DB.prepare(
    `SELECT o.*, a.username, a.email
       FROM orders o
       LEFT JOIN accounts a ON a.space_id = o.space_id
      WHERE ${where.join(' AND ')}
      ORDER BY o.created_at DESC
      LIMIT 200`,
  )
    .bind(...binds)
    .all<OrderRow>();

  return json({
    version: 1,
    orders: results.map((row) => ({
      ...orderView(row),
      spaceId: row.space_id,
      username: row.username ?? '',
      email: row.email ?? '',
    })),
  });
}

/**
 * POST /billing/confirm —— 核销并开通。
 *
 * 幂等靠「条件更新 + 看 meta.changes」：只有 pending/submitted 能变 paid，
 * changes 为 0 说明已经核销过，直接回当前状态，**绝不重复加天数**。
 * 加天数和改状态不在同一个 SQL 里，但顺序是「先占状态、再加天数」——
 * 即使加天数失败，订单已经 paid，重试也没有副作用（管理员会看到异常）。
 */
async function handleConfirmOrder(
  req: Request,
  env: Env,
): Promise<Response> {
  const body = await readBody(req);
  const orderId = text(body.orderId).trim();
  if (!orderId) return json({ error: 'orderId required' }, 400);

  const row = await readOrder(env, orderId);
  if (!row) return json({ error: 'not_found', message: '没有这个订单' }, 404);
  if (row.status === 'paid') {
    return json({ version: 1, alreadyPaid: true, ...orderView(row) });
  }

  const now = Date.now();
  const claim = await env.DB.prepare(
    "UPDATE orders SET status = 'paid', paid_at = ? WHERE id = ? AND status IN ('pending','submitted')",
  )
    .bind(now, orderId)
    .run();

  if ((claim.meta?.changes ?? 0) === 0) {
    const fresh = await readOrder(env, orderId);
    return json({
      version: 1,
      alreadyPaid: true,
      ...(fresh ? orderView(fresh) : orderView(row)),
    });
  }

  await grantSubscription(env, row.space_id, row.days, 'order');
  return json({
    version: 1,
    ...orderView({ ...row, status: 'paid', paid_at: now }),
    subscription: await readSubscription(env, row.space_id),
  });
}

// ---------------------------------------------------------------- 管理端
//
// 这一组接口只给 admin.html（浏览器管理页）和 powershell 脚本用，
// 统一走 checkAdmin（x-admin-token）。App 永远不会调它们。

/** 宽松的布尔：true / 1 / "1" / "true" / "yes" / "on" 都算真。 */
function truthy(value: unknown): boolean {
  if (typeof value === 'boolean') return value;
  if (typeof value === 'number') return value === 1;
  return typeof value === 'string' && /^(1|true|yes|on)$/i.test(value.trim());
}

/** 兑换码明文：24 个字符，4 位一组。和 new-gift.ps1 一个格式。 */
function randomGiftCode(): string {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const bytes = new Uint8Array(24);
  crypto.getRandomValues(bytes);
  let raw = '';
  for (const byte of bytes) raw += alphabet[byte % alphabet.length];
  return raw.replace(/(.{4})/g, '$1-').slice(0, -1);
}

/**
 * POST /billing/gift —— 生成一个朋友兑换码。
 *
 * 和 new-gift.ps1 完全同口径：库里只存 SHA-256（对去掉连字符的明文算），
 * 明文只在这条响应里出现一次。
 */
async function handleCreateGift(req: Request, env: Env): Promise<Response> {
  const body = await readBody(req);
  const permanent = truthy(body.permanent);
  const daysRaw = Number(body.days ?? '');
  const days = Number.isFinite(daysRaw) ? Math.round(daysRaw) : 0;
  if (!permanent && (days < 1 || days > 3650)) {
    return json(
      { error: 'invalid_days', message: '天数要在 1 到 3650 之间，或者选永久' },
      400,
    );
  }

  const note = text(body.note).trim().slice(0, 100);
  const code = randomGiftCode();
  // 用户输入时会带连字符，handleRedeem 会先去掉再算哈希，这里必须同口径。
  const codeHash = await sha256Hex(code.replace(/-/g, ''));
  const now = Date.now();
  const storeDays = permanent ? 0 : days;

  try {
    await env.DB.prepare(
      'INSERT INTO redeem_codes (code_hash, days, permanent, note, created_at) VALUES (?, ?, ?, ?, ?)',
    )
      .bind(codeHash, storeDays, permanent ? 1 : 0, note, now)
      .run();
  } catch {
    // permanent 列是 0009 迁移加的：库还没迁移时别让整个接口 500。
    // 永久码直接说清楚缺什么，普通码退回旧列口径照样能用。
    if (permanent) {
      return json(
        {
          error: 'migration_missing',
          message: 'redeem_codes 还没有 permanent 列，先跑 npm run db:migrate:gift',
        },
        503,
      );
    }
    await env.DB.prepare(
      'INSERT INTO redeem_codes (code_hash, days, note, created_at) VALUES (?, ?, ?, ?)',
    )
      .bind(codeHash, storeDays, note, now)
      .run();
  }

  return json({
    version: 1,
    code,
    days: permanent ? -1 : days,
    permanent,
    note,
  });
}

interface AdminAccountRow {
  id: string;
  username: string;
  email: string | null;
  email_verified: number;
  space_id: string;
  created_at: number;
  /** 管理端备注：标记朋友 / 熟人，App 不读写。迁移 0012 之前为 null。 */
  note: string | null;
  plan: string | null;
  expires_at: number | null;
  source: string | null;
}

/**
 * GET /billing/accounts?q= —— 按用户名 / 邮箱 / 空间 id 找账号和订阅。
 *
 * 不带 q 时回最近注册的 20 个，管理页一打开就有东西看。
 */
async function handleSearchAccounts(env: Env, url: URL): Promise<Response> {
  const q = (url.searchParams.get('q') ?? '').trim().slice(0, 100);
  const like = `%${q}%`;

  let rows: AdminAccountRow[];
  try {
    const { results } = await env.DB.prepare(
      `SELECT a.id, a.username, a.email, a.email_verified, a.space_id, a.created_at,
              a.note, s.plan, s.expires_at, s.source
         FROM accounts a
         LEFT JOIN subscriptions s ON s.space_id = a.space_id
        WHERE (? = '' OR a.username LIKE ? OR a.email LIKE ? OR a.space_id = ?
                OR a.note LIKE ?)
        ORDER BY a.created_at DESC
        LIMIT 20`,
    )
      .bind(q, like, like, q, like)
      .all<AdminAccountRow>();
    rows = results;
  } catch {
    // subscriptions / note 列还没建：退化成只查老列，订阅当「未开通」、备注空。
    const { results } = await env.DB.prepare(
      `SELECT id, username, email, email_verified, space_id, created_at,
              NULL AS note, NULL AS plan, 0 AS expires_at, NULL AS source
         FROM accounts
        WHERE (? = '' OR username LIKE ? OR email LIKE ? OR space_id = ?)
        ORDER BY created_at DESC
        LIMIT 20`,
    )
      .bind(q, like, like, q)
      .all<AdminAccountRow>();
    rows = results;
  }

  return json({
    version: 1,
    accounts: rows.map((row) => ({
      id: row.id,
      username: row.username,
      email: row.email ?? '',
      emailVerified: row.email_verified === 1,
      spaceId: row.space_id,
      createdAt: row.created_at,
      note: row.note ?? '',
      source: row.source ?? '',
      subscription:
        row.expires_at && row.expires_at > 0
          ? describeSubscription(row.plan ?? 'official', row.expires_at)
          : null,
    })),
  });
}

/**
 * POST /billing/note —— 给账号写管理端备注（标记「这是我朋友 / 熟人」）。
 *
 * 用户多了以后光看用户名认不出人，备注只服务管理面板：App 不读也不写这一列。
 * 走 /billing/* 的 adminPaths，和核销、加天数一样要 ADMIN_TOKEN / 面板 cookie。
 *
 * 定位口径和 /billing/grant 一致：优先 spaceId，其次 username。
 * note 是纯文本，最长 200 字；传空串 = 清除备注。页面端负责转义后显示。
 */
async function handleSetAccountNote(req: Request, env: Env): Promise<Response> {
  const body = await req.json().catch(() => ({})) as Record<string, unknown>;
  const note = text(body.note).trim().slice(0, 200);

  let spaceId = text(body.spaceId).trim();
  if (!spaceId) {
    const username = text(body.username).trim().toLowerCase();
    if (!username) {
      return json(
        {
          error: 'target_required',
          message: '要说清给哪个账号写备注：传 spaceId 或 username',
        },
        400,
      );
    }
    const row = await env.DB.prepare(
      'SELECT space_id FROM accounts WHERE username = ?',
    )
      .bind(username)
      .first<{ space_id: string }>();
    if (!row) {
      return json({ error: 'not_found', message: '没有这个用户名' }, 404);
    }
    spaceId = row.space_id;
  }

  const result = await env.DB.prepare(
    'UPDATE accounts SET note = ? WHERE space_id = ?',
  )
    .bind(note, spaceId)
    .run();
  if (!(result.meta?.changes ?? 0)) {
    return json({ error: 'not_found', message: '没有这个账号' }, 404);
  }

  return json({ ok: true, version: 1, spaceId, note });
}

/**
 * POST /billing/grant —— 手动给某个空间加天数 / 永久（source = 'manual'）。
 *
 * 这是「订单对不上、批量补偿、救急」那条路，以前只能改库。
 * 定位优先用 spaceId，其次 username；两个都不给就 400。
 */
async function handleGrantSubscription(
  req: Request,
  env: Env,
): Promise<Response> {
  const body = await readBody(req);
  const permanent = truthy(body.permanent);
  const daysRaw = Number(body.days ?? '');
  const days = Number.isFinite(daysRaw) ? Math.round(daysRaw) : 0;
  if (!permanent && (days < 1 || days > 3650)) {
    return json(
      { error: 'invalid_days', message: '天数要在 1 到 3650 之间，或者选永久' },
      400,
    );
  }

  let spaceId = text(body.spaceId).trim();
  if (spaceId) {
    const space = await env.DB.prepare('SELECT id FROM spaces WHERE id = ?')
      .bind(spaceId)
      .first<{ id: string }>();
    if (!space) {
      return json({ error: 'not_found', message: '没有这个同步空间' }, 404);
    }
  } else {
    const username = text(body.username).trim();
    if (!username) {
      return json(
        {
          error: 'target_required',
          message: '要说清给哪个账号加：传 spaceId 或 username',
        },
        400,
      );
    }
    const account = await env.DB.prepare(
      'SELECT space_id FROM accounts WHERE username = ?',
    )
      .bind(username)
      .first<{ space_id: string }>();
    if (!account) {
      return json({ error: 'not_found', message: '没有这个用户名' }, 404);
    }
    spaceId = account.space_id;
  }

  await grantSubscription(
    env,
    spaceId,
    permanent ? 0 : days,
    'manual',
    null,
    permanent,
  );

  return json({
    version: 1,
    spaceId,
    subscription: await readSubscription(env, spaceId),
  });
}

/**
 * GET /billing/overview —— 管理页顶部的几个数字。
 *
 * 全是只读统计，不写库。日界按 UTC 算，和 Cron、注册限流一致。
 */
async function handleAdminOverview(env: Env): Promise<Response> {
  const now = Date.now();
  const dayStart = new Date(now);
  dayStart.setUTCHours(0, 0, 0, 0);

  const [openOrders, paidToday, revenue30, activeSubs, totalAccounts, new7d] =
    await Promise.all([
      env.DB.prepare(
        "SELECT COUNT(*) AS n FROM orders WHERE status IN ('pending','submitted') AND created_at > ?",
      )
        .bind(now - 72 * 3600 * 1000)
        .first<{ n: number }>(),
      env.DB.prepare(
        "SELECT COUNT(*) AS n, COALESCE(SUM(amount_cents), 0) AS cents FROM orders WHERE status = 'paid' AND paid_at >= ?",
      )
        .bind(dayStart.getTime())
        .first<{ n: number; cents: number }>(),
      env.DB.prepare(
        "SELECT COALESCE(SUM(amount_cents), 0) AS cents FROM orders WHERE status = 'paid' AND paid_at >= ?",
      )
        .bind(now - 30 * DAY_MS)
        .first<{ cents: number }>(),
      env.DB.prepare(
        'SELECT COUNT(*) AS n FROM subscriptions WHERE expires_at > ?',
      )
        .bind(now)
        .first<{ n: number }>()
        .catch(() => null),
      env.DB.prepare('SELECT COUNT(*) AS n FROM accounts').first<{ n: number }>(),
      env.DB.prepare('SELECT COUNT(*) AS n FROM accounts WHERE created_at >= ?')
        .bind(now - 7 * DAY_MS)
        .first<{ n: number }>(),
    ]);

  return json({
    version: 1,
    serverTime: now,
    orders: {
      open: openOrders?.n ?? 0,
      paidToday: paidToday?.n ?? 0,
      paidTodayCents: paidToday?.cents ?? 0,
      revenue30dCents: revenue30?.cents ?? 0,
    },
    accounts: {
      total: totalAccounts?.n ?? 0,
      new7d: new7d?.n ?? 0,
      activeSubscriptions: activeSubs?.n ?? 0,
    },
  });
}

/**
 * POST /billing/notify —— 第三方平台回调（预留）。
 *
 * 现在没接平台，固定 501。真要接的时候只改这里：
 *   1. 按平台文档验签（拿不到签名直接 401）；
 *   2. 把平台订单号写进 external_id（唯一索引挡住重复投递）；
 *   3. 复用 handleConfirmOrder 那套「条件更新 + grantSubscription」。
 */
async function handleBillingNotify(
  _req: Request,
  _env: Env,
): Promise<Response> {
  return json(
    {
      error: 'not_configured',
      message: '平台回调还没接：先按文档补验签，再接进订单核销',
    },
    501,
  );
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
    // `x-admin-token` 必须在允许列表里，否则 admin.html 的预检直接失败。
    if (req.method === 'OPTIONS') {
      return new Response(null, {
        status: 204,
        headers: {
          'access-control-allow-origin': '*',
          'access-control-allow-headers': 'authorization, content-type, x-admin-token',
          'access-control-allow-methods': 'GET, POST, PUT, HEAD, OPTIONS',
          'access-control-max-age': '86400',
        },
      });
    }

    // ---- App 更新检查 ----
    //
    // 放在鉴权之前：它只读公开的 Release 信息，不需要账号，也不该被
    // 订阅/登录态影响 —— 提示「有新版本」的前提是用户还能打得开 App。
    if (req.method === 'GET' && url.pathname === '/app/latest') {
      return handleAppLatest(url, env);
    }

    // 安装包下载中转。同样放在鉴权之前：下载不该要求任何账号。
    // HEAD 也放行 —— 客户端下之前可能先探一下大小和是否支持 Range。
    if (
      (req.method === 'GET' || req.method === 'HEAD') &&
      url.pathname === '/app/download'
    ) {
      return handleAppDownload(req, url, env);
    }

    // ---- 管理面板：独立域名上的页面与登录 ----
    //
    // 同一个 Worker 服务两个域名：面板域名只多认这几条路由，/billing/*
    // 仍然落到下面的管理接口（cookie 会在 checkAdmin 里通过）。同步域名
    // 完全不知道面板的存在。
    const panelHosts = (env.PANEL_HOSTS ?? 'admin.ykp957.xyz')
      .split(',')
      .map((host) => host.trim().toLowerCase())
      .filter(Boolean);
    if (isPanelRequest(url, panelHosts)) {
      const quick = await handleKeyLogin(url, env);
      if (quick) return quick;
      if (url.pathname === '/' || url.pathname === '/index.html') {        if (!(await panelAuthed(req, env))) return loginRedirect();
        return handlePanelPage(panelHtml);
      }
      if (url.pathname === '/__admin/login') {
        return req.method === 'POST' ? panelLogin(req, env) : handleLoginPage(url);
      }
      if (url.pathname === '/__admin/logout') {
        return panelLogout();
      }
      if (url.pathname === '/admin/overview') {
        if (!(await panelAuthed(req, env))) return json({ error: 'unauthorized' }, 401);
        return handleOverview(env);
      }
    }

    // 账号入口：注册、登录、找回密码都不需要先有同步码。
    if (req.method === 'POST' && url.pathname === '/account/signup/code') {
      return handleSignupCode(req, env);
    }
    if (req.method === 'POST' && url.pathname === '/account/register') {
      return handleRegister(req, env);
    }
    if (req.method === 'POST' && url.pathname === '/account/login') {
      return handleLogin(req, env);
    }
    // 登录前也要能查盐：不传 username 时允许带 token 查自己的参数。
    if (req.method === 'GET' && url.pathname === '/account/kdf') {
      const rawToken = (req.headers.get('authorization') ?? '')
        .replace(/^Bearer\s*/i, '')
        .trim();
      let kdfAuth: Auth | null = null;
      if (rawToken) {
        kdfAuth = await authenticate(req, env);
        if (!kdfAuth) return json({ error: 'unauthorized' }, 401);
      }
      return handleKdf(url, env, kdfAuth);
    }
    if (req.method === 'POST' && url.pathname === '/account/recover') {
      return handleRecoverDisabled();
    }
    if (req.method === 'POST' && url.pathname === '/account/password/forgot') {
      return handleForgotPassword(req, env);
    }
    if (req.method === 'POST' && url.pathname === '/account/password/reset') {
      return handleResetPassword(req, env);
    }

    // 这三个入口不需要同步码：建空间、扫配对码、还有个只读的健康检查。
    if (req.method === 'POST' && url.pathname === '/space/create') {
      return handleCreateSpace(req, env);
    }
    if (req.method === 'POST' && url.pathname === '/pair/claim') {
      return handlePairClaim(req, env);
    }

    // 支付平台回调：平台不会带用户 token，必须放在鉴权之前。
    if (req.method === 'POST' && url.pathname === '/billing/notify') {
      return handleBillingNotify(req, env);
    }

    // 管理端：用独立的 x-admin-token 鉴权，不走用户 token。
    // 这几个路径全部在 authenticate 之前处理，否则浏览器管理页拿不到它们。
    const adminPaths = [
      '/billing/orders',
      '/billing/confirm',
      '/billing/cancel',
      '/billing/gift',
      '/billing/accounts',
      '/billing/note',
      '/billing/grant',
      '/billing/overview',
    ];
    if (adminPaths.includes(url.pathname)) {
      const denied = await checkAdmin(req, env);
      if (denied) return denied;
      if (req.method === 'GET' && url.pathname === '/billing/orders') {
        return handleListOrders(env, url);
      }
      if (req.method === 'GET' && url.pathname === '/billing/accounts') {
        return handleSearchAccounts(env, url);
      }
      if (req.method === 'GET' && url.pathname === '/billing/overview') {
        return handleAdminOverview(env);
      }
      if (req.method === 'POST' && url.pathname === '/billing/confirm') {
        return handleConfirmOrder(req, env);
      }
      if (req.method === 'POST' && url.pathname === '/billing/cancel') {
        return handleCancel(req, env);
      }
      if (req.method === 'POST' && url.pathname === '/billing/gift') {
        return handleCreateGift(req, env);
      }
      if (req.method === 'POST' && url.pathname === '/billing/grant') {
        return handleGrantSubscription(req, env);
      }
      if (req.method === 'POST' && url.pathname === '/billing/note') {
        return handleSetAccountNote(req, env);
      }
      return json({ error: 'method_not_allowed' }, 405);
    }

    const auth = await authenticate(req, env);
    if (!auth) return json({ error: 'unauthorized' }, 401);

    // ---- 笔记图片（独立通道，不碰 records/changes） ----
    if (req.method === 'GET' && url.pathname === '/blob') {
      return handleBlobProbe();
    }
    // 注意这条必须排在下面的 id 正则之前，否则 "gc" 会被当成非法附件 id。
    if (req.method === 'POST' && url.pathname === '/blob/gc') {
      return handleBlobGc(req, env, auth.spaceId);
    }
    const blobMatch = /^\/blob\/([^/]+)$/.exec(url.pathname);
    if (blobMatch) {
      const blobId = blobMatch[1];
      if (req.method === 'PUT') {
        return handleBlobPut(req, env, auth.spaceId, blobId);
      }
      if (req.method === 'GET') {
        return handleBlobGet(env, auth.spaceId, blobId);
      }
      if (req.method === 'HEAD') {
        return handleBlobHead(env, auth.spaceId, blobId);
      }
      return json({ error: 'method_not_allowed' }, 405);
    }

    if (req.method === 'POST' && url.pathname === '/account/bind') {
      return handleBind(req, env, auth);
    }
    if (req.method === 'POST' && url.pathname === '/account/e2ee/enable') {
      return handleEnableE2ee(req, env, auth);
    }
    if (req.method === 'POST' && url.pathname === '/account/password') {
      return handleChangePassword(req, env, auth);
    }
    if (req.method === 'POST' && url.pathname === '/account/email') {
      return handleSetEmail(req, env, auth);
    }
    if (req.method === 'POST' && url.pathname === '/account/email/verify') {
      return handleVerifyEmail(req, env, auth);
    }
    if (req.method === 'POST' && url.pathname === '/account/recovery/rotate') {
      return handleRotateRecoveryDisabled();
    }
    if (req.method === 'POST' && url.pathname === '/account/logout') {
      return handleLogout(env, auth);
    }
    if (req.method === 'POST' && url.pathname === '/account/delete') {
      return handleDeleteAccount(req, env, auth);
    }
    if (req.method === 'GET' && url.pathname === '/account/me') {
      return handleMe(env, auth);
    }
    if (req.method === 'POST' && url.pathname === '/account/redeem') {
      return handleRedeem(req, env, auth);
    }

    // ---- 付费订单（用户侧） ----
    if (req.method === 'GET' && url.pathname === '/billing/config') {
      return handleBillingConfig(env);
    }
    if (req.method === 'POST' && url.pathname === '/billing/order') {
      return handleCreateOrder(req, env, auth);
    }
    // 必须在 /billing/order/:id 那条正则之前：否则 current 会被当成订单 id。
    if (req.method === 'GET' && url.pathname === '/billing/order/current') {
      return handleCurrentOrder(env, auth.spaceId);
    }
    const orderSubmit = /^\/billing\/order\/([^/]+)\/submit$/.exec(url.pathname);
    if (req.method === 'POST' && orderSubmit) {
      return handleSubmitOrder(env, auth.spaceId, orderSubmit[1]);
    }
    const orderReopen = /^\/billing\/order\/([^/]+)\/reopen$/.exec(url.pathname);
    if (req.method === 'POST' && orderReopen) {
      return handleReopenOrder(env, auth.spaceId, orderReopen[1]);
    }
    const orderGet = /^\/billing\/order\/([^/]+)$/.exec(url.pathname);
    if (req.method === 'GET' && orderGet) {
      return handleGetOrder(env, auth.spaceId, orderGet[1]);
    }
    if (req.method === 'POST' && url.pathname === '/pair/create') {
      return handlePairCreate(req, env, auth);
    }
    if (req.method === 'GET' && url.pathname === '/sync/pull') {
      return handlePull(url, env, auth.spaceId);
    }
    if (req.method === 'POST' && url.pathname === '/sync/push') {
      return handlePush(req, env, auth.spaceId);
    }
    if (req.method === 'GET' && url.pathname === '/sync/status') {
      return handleStatus(env, auth.spaceId);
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
    // 图片清理先跑，而且注销优先：注销是用户的明确意愿，晚一天都不好；
    // 单张延迟删除只是日常打扫，晚一天没人受影响。
    //
    // 两段都用 try 包住：它们依赖 blob_gc / blob_purge 两张新表，表还没建时
    // 抛异常会连带把后面的变更流压缩也打断，那是更要紧的事。
    try {
      await purgeDeletedSpaces(env);
      await purgeExpiredBlobs(env);
    } catch {
      // 新表还没建（schema.sql 没执行）或 R2 暂时不可用：跳过图片清理。
    }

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
