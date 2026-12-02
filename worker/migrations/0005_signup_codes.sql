-- 0005：注册前的邮箱验证码。
--
-- 已经部署过的库只跑这一个文件：
--   npx wrangler d1 execute qingdan-sync --remote --file=./migrations/0005_signup_codes.sql
--
-- 新库直接跑 schema.sql 即可，里面已经包含这张表。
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
