-- 朝暮Todo 云同步服务端（Cloudflare D1）
--
-- 部署前先在 D1 控制台或 `wrangler d1 execute` 里跑一遍这个文件。
-- 全部语句都是 IF NOT EXISTS，重复执行不会破坏已有数据。

-- 工作区（一个同步码对应一份数据）。
-- token 只存 SHA-256，不存明文：就算数据库泄漏，也拿不到能用的同步码。
CREATE TABLE IF NOT EXISTS spaces (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL
);

-- 每条记录的最新状态。全量快照从这里读。
CREATE TABLE IF NOT EXISTS records (
  space_id TEXT NOT NULL,
  kind     TEXT NOT NULL,          -- 'task' | 'focus'
  id       TEXT NOT NULL,          -- 客户端生成的 UUID
  rev      TEXT NOT NULL,          -- HLC 版本戳，定长可直接比较
  payload  TEXT NOT NULL,          -- 整行 JSON
  deleted  INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (space_id, kind, id)
);

-- 变更流。pull 的唯一数据源，seq 单调递增。
CREATE TABLE IF NOT EXISTS changes (
  seq      INTEGER PRIMARY KEY AUTOINCREMENT,
  space_id TEXT NOT NULL,
  kind     TEXT NOT NULL,
  id       TEXT NOT NULL,
  rev      TEXT NOT NULL,
  payload  TEXT NOT NULL,
  deleted  INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_changes_space_seq ON changes (space_id, seq);

-- 设备表：记录每台设备拉到第几号变更，用于墓碑压缩。
CREATE TABLE IF NOT EXISTS devices (
  space_id  TEXT NOT NULL,
  id        TEXT NOT NULL,
  name      TEXT,
  last_seq  INTEGER NOT NULL DEFAULT 0,
  last_seen INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (space_id, id)
);

-- 一次性配对码：电脑展示二维码，手机扫走换同步码。
--
-- 注意 `token` 列：新式配对码这里是**空串**，claim 时给扫码设备签发一枚
-- 属于它自己的 token（见 tokens 表）。只有旧版本生成的配对码才会带明文
-- 同步码 —— 那是历史遗留，claim 时原样返回，保证老码还能用。
CREATE TABLE IF NOT EXISTS pair_codes (
  code       TEXT PRIMARY KEY,
  space_id   TEXT NOT NULL,
  token      TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);

-- ---------------------------------------------------------------- 账号体系

-- 账号：对外唯一的登录入口。
--
-- 一个账号对应一个 space（「创建用户 = 创建同步空间」）。同步码退居幕后，
-- 变成登录成功后服务端签发的内部凭据，用户不需要知道它。
--
-- `username` 统一小写存储，避免 Alice / alice 撞成两个账号。
-- 密码只存 PBKDF2-SHA256 的派生值 + 盐 + 迭代次数：迭代次数跟着每行走，
-- 以后调高全局参数，老账号还能用自己当初的次数验证。
--
-- `recovery_hash` 已废弃：恢复码机制下架，找回密码只走绑定邮箱。这一列
-- 保留在表里只是为了已部署的库不用跑删列迁移；新账号统一写空串，代码
-- 不再读写它。`email` / `email_verified` 才是「忘记密码」的唯一凭据。
CREATE TABLE IF NOT EXISTS accounts (
  id             TEXT PRIMARY KEY,
  username       TEXT NOT NULL UNIQUE,
  password_hash  TEXT NOT NULL,
  salt           TEXT NOT NULL,
  iterations     INTEGER NOT NULL,
  recovery_hash  TEXT NOT NULL,
  space_id       TEXT NOT NULL,
  created_at     INTEGER NOT NULL,
  -- 绑定后可用于「忘记密码」；注册新客户端时是必填。
  email          TEXT,
  email_verified INTEGER NOT NULL DEFAULT 0,
  -- 端到端加密（见 docs/e2ee-design.md）。
  -- `password_hash` 在这里同时充当登录验证子：客户端用本地算出的 verifier
  -- 直接比对，口令本身不上行。这三列存的是「被口令包裹的 DEK」及其 KDF 参数，
  -- 服务端没有口令，解不开。
  e2ee           INTEGER NOT NULL DEFAULT 0,
  dek_wrapped    TEXT NOT NULL DEFAULT '',
  kdf_salt       TEXT NOT NULL DEFAULT '',
  kdf_iterations INTEGER NOT NULL DEFAULT 0,
  -- 管理端备注：标记「这是我朋友 / 熟人」，App 不读写。
  -- 已部署的库用 migrations/0012_account_note.sql 补这一列。
  note           TEXT NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS idx_accounts_space ON accounts (space_id);
CREATE INDEX IF NOT EXISTS idx_accounts_email ON accounts (email);

-- 一个已验证的邮箱只能挂在一个账号下。应用层（注册 / 绑账号 / 换邮箱 /
-- 验证邮箱）每一处都会先查一次，但「先查后写」挡不住并发：两个请求可以
-- 在对方写库前都查完、然后都写成功。这条部分唯一索引是最后一道墙 ——
-- 未绑邮箱（NULL）和空串的行不进索引，老数据不受影响。
-- 存量库走 migrations/0008_email_unique.sql 单独加。
CREATE UNIQUE INDEX IF NOT EXISTS idx_accounts_email_unique
  ON accounts (email)
  WHERE email IS NOT NULL AND email != '' AND email_verified = 1;

-- 邮箱验证码 / 重置码。
--
-- 只存 hash，明文只出现在邮件里。一条记录一次性：用完置 used = 1，
-- 同一个账号同一用途只保留最新的那条（发新码时把旧的作废）。
--
-- 6 位数字熵只有 100 万，靠三道闸兜底：10 分钟过期、错 5 次作废、
-- 每邮箱/每 IP 的发送频率限制。
CREATE TABLE IF NOT EXISTS email_codes (
  id         TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  email      TEXT NOT NULL,
  purpose    TEXT NOT NULL,          -- 'verify' | 'reset'
  code_hash  TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  attempts   INTEGER NOT NULL DEFAULT 0,
  used       INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_email_codes_account ON email_codes (account_id, purpose);
CREATE INDEX IF NOT EXISTS idx_email_codes_email ON email_codes (email, created_at);

-- 注册用的邮箱验证码：这时还没有账号，所以只按邮箱存。
--
-- 和 email_codes 分开，是因为注册验证只回答「这个邮箱是不是用户的」，
-- 不碰账号和同步空间；建号时由 /account/register 核过再一起创建。
CREATE TABLE IF NOT EXISTS signup_codes (
  id         TEXT PRIMARY KEY,
  email      TEXT NOT NULL,
  code_hash  TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  attempts   INTEGER NOT NULL DEFAULT 0,
  used       INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_signup_codes_email ON signup_codes (email, created_at);

-- 设备令牌：一个 space 可以挂多个 token，一台设备一枚。
--
-- 这是「一设备一 token」的落点：登录 / 注册 / 扫码配对都签发新 token，
-- 同一设备再登录会先把旧 token 置 `revoked = 1`。好处是某台手机丢了，
-- 可以只吊销那一枚，不用把全家设备都踢下线。
--
-- 认证走 `token_hash`（SHA-256）；明文只在签发的那一次返回给客户端。
CREATE TABLE IF NOT EXISTS tokens (
  id           TEXT PRIMARY KEY,
  space_id     TEXT NOT NULL,
  device_id    TEXT NOT NULL,
  device_name  TEXT NOT NULL DEFAULT '',
  token_hash   TEXT NOT NULL UNIQUE,
  revoked      INTEGER NOT NULL DEFAULT 0,
  created_at   INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_tokens_space_device ON tokens (space_id, device_id);
CREATE INDEX IF NOT EXISTS idx_tokens_hash ON tokens (token_hash);

-- 登录失败计数：用户名和 IP 各记一份，防止公开注册后被撞库。
-- 放 D1 而不是内存，是因为 Workers 实例之间不共享内存。
CREATE TABLE IF NOT EXISTS login_attempts (
  key          TEXT PRIMARY KEY,   -- 'u:<username>' 或 'ip:<addr>'
  failures     INTEGER NOT NULL DEFAULT 0,
  locked_until INTEGER NOT NULL DEFAULT 0,
  updated_at   INTEGER NOT NULL
);

-- ---------------------------------------------------------------- 图片对象
--
-- 图片本体存在 R2（key = `s/<space_id>/<attachment_id>.jpg`），这里只记
-- 「什么时候该删」和「哪个空间注销了还没清干净」。
--
-- 两张表都不参与 records/changes 那条同步流：图片靠笔记正文里的
-- `![](attachments/<id>.jpg)` 引用本身就是清单，不需要额外同步元数据。

-- 单张图的延迟删除队列。
--
-- 用户彻底删任务 / 删掉正文里的图片引用时登记到这里，到期才真删。
-- 延迟的理由是「删除这个动作本身也要传播」：立刻删会让还没同步到的设备
-- 看到空图。PUT 重新上传同一张图会撤销这里的记录（图又有人用了）。
CREATE TABLE IF NOT EXISTS blob_gc (
  space_id     TEXT NOT NULL,
  id           TEXT NOT NULL,   -- 附件 uuid，拼 `s/<space_id>/<id>.jpg`
  scheduled_at INTEGER NOT NULL, -- 到期时间戳（毫秒）
  PRIMARY KEY (space_id, id)
);

CREATE INDEX IF NOT EXISTS idx_blob_gc_due ON blob_gc (scheduled_at);

-- 注销账号的清理台账。
--
-- 注销时和「删账号」放进同一个 D1 batch（事务）：只要注销成功，这条就
-- 一定存在，cron 会把 `s/<space_id>/` 前缀下的对象全部删掉再清掉这一行。
-- 删到一半失败就保留，第二天继续 —— 绝不「删了一部分就把记录清掉」。
CREATE TABLE IF NOT EXISTS blob_purge (
  space_id   TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL
);

-- ---------------------------------------------------------------- 订阅
--
-- 云同步从「免费」改成「自己的服务器免费 / 用官方服务器收费」。
-- 主键用 space_id（不是 account_id）：鉴权拿到的就是 spaceId，
-- 同步接口查订阅多一次点查就够，不用再关联 accounts。
--
-- 不存 status 列：有效 / 宽限 / 过期全由 `expires_at` 推导
-- （见 index.ts 的 readSubscription），避免状态和时间打架。
--
-- 存量空间补 90 天的语句在 migrations/0006_subscriptions.sql 里，不在
-- 这份 schema 里 —— 建新库时还没有任何 space，插了也是空跑。
CREATE TABLE IF NOT EXISTS subscriptions (
  space_id    TEXT PRIMARY KEY,
  plan        TEXT NOT NULL DEFAULT 'official',
  expires_at  INTEGER NOT NULL DEFAULT 0,   -- 毫秒时间戳；0 = 从未开通
  source      TEXT NOT NULL DEFAULT 'trial',-- trial | grandfather | redeem | manual | platform
  external_id TEXT,                          -- 外部订单号，支付回调幂等用
  created_at  INTEGER NOT NULL,
  updated_at  INTEGER NOT NULL
);

-- 兑换码：只存 SHA-256，明文只在生成时显示一次。
--
-- 朋友码由管理员生成后发给对方，一个码只能用一次。
-- `permanent = 1` 表示永久（days 会被忽略），到期时间写成 2100-01-01。
CREATE TABLE IF NOT EXISTS redeem_codes (
  code_hash     TEXT PRIMARY KEY,
  days          INTEGER NOT NULL,
  permanent     INTEGER NOT NULL DEFAULT 0,
  note          TEXT,
  created_at    INTEGER NOT NULL,
  used_at       INTEGER,
  used_space_id TEXT
);

CREATE INDEX IF NOT EXISTS idx_redeem_codes_used ON redeem_codes (used_at);

-- ---------------------------------------------------------------- 付费订单
--
-- 「扫码支付 → 开通专业版」的订单台账。个人收款码没有回调，所以用
-- `short_code`（6 位码）把一笔到账和一份订单对上：用户付款时把码填在备注里，
-- 你在管理端看着到账通知点一下「确认」。
--
-- 状态：pending（等付款）→ submitted（用户说付了）→ paid（已开通）；
-- 超时未付则 expired。paid 是不可逆终态，核销和加天数在同一个 batch 里。
--
-- 以后接第三方聚合支付时，`external_id` 存平台订单号（唯一索引防重复回调），
-- 订单模型不用改。
CREATE TABLE IF NOT EXISTS orders (
  id           TEXT PRIMARY KEY,
  space_id     TEXT NOT NULL,
  days         INTEGER NOT NULL,
  amount_cents INTEGER NOT NULL,
  status       TEXT NOT NULL DEFAULT 'pending',
  short_code   TEXT NOT NULL UNIQUE,
  source       TEXT NOT NULL DEFAULT 'manual',
  external_id  TEXT,
  created_at   INTEGER NOT NULL,
  expires_at   INTEGER NOT NULL,
  paid_at      INTEGER
);

CREATE INDEX IF NOT EXISTS idx_orders_space ON orders (space_id, created_at);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders (status, created_at);
CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_external
  ON orders (external_id) WHERE external_id IS NOT NULL;

