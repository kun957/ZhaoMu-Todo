-- 0003：邮箱联动（accounts.email + email_codes）
--
-- 已经部署过的库只跑这一个文件：
--   npx wrangler d1 execute qingdan-sync --remote --file=./migrations/0003_email.sql
--
-- 注意：SQLite 的 ALTER TABLE ADD COLUMN 没有 IF NOT EXISTS，这个文件
-- 只能执行一次。重复跑会报 duplicate column，属于预期。

ALTER TABLE accounts ADD COLUMN email TEXT;
ALTER TABLE accounts ADD COLUMN email_verified INTEGER NOT NULL DEFAULT 0;

CREATE INDEX IF NOT EXISTS idx_accounts_email ON accounts (email);

CREATE TABLE IF NOT EXISTS email_codes (
  id         TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  email      TEXT NOT NULL,
  purpose    TEXT NOT NULL,
  code_hash  TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  attempts   INTEGER NOT NULL DEFAULT 0,
  used       INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_email_codes_account ON email_codes (account_id, purpose);
CREATE INDEX IF NOT EXISTS idx_email_codes_email ON email_codes (email, created_at);
