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
