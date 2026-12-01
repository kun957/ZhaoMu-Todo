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
-- 这里**故意存了同步码明文**：配对本质就是「把已经验证过的凭据交给另一台
-- 设备」，而服务端只存哈希，没法反推。所以只能临时存一份，5 分钟有效、
-- 用过即删。风险窗口很小，换来的是不用在多台设备之间手抄 64 位字符。
CREATE TABLE IF NOT EXISTS pair_codes (
  code       TEXT PRIMARY KEY,
  space_id   TEXT NOT NULL,
  token      TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);

