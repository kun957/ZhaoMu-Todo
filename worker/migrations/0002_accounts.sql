-- 0002：账号体系（accounts / tokens / login_attempts）
--
-- 已经部署过的库只跑这一个文件即可，不需要重跑 schema.sql。
--   npx wrangler d1 execute qingdan-sync --remote --file=./migrations/0002_accounts.sql
--
-- 全部 IF NOT EXISTS：重复执行安全。

CREATE TABLE IF NOT EXISTS accounts (
  id            TEXT PRIMARY KEY,
  username      TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  salt          TEXT NOT NULL,
  iterations    INTEGER NOT NULL,
  recovery_hash TEXT NOT NULL,
  space_id      TEXT NOT NULL,
  created_at    INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_accounts_space ON accounts (space_id);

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

CREATE TABLE IF NOT EXISTS login_attempts (
  key          TEXT PRIMARY KEY,
  failures     INTEGER NOT NULL DEFAULT 0,
  locked_until INTEGER NOT NULL DEFAULT 0,
  updated_at   INTEGER NOT NULL
);
