-- 0004：一次性邀请码。
--
-- 配了 REGISTRATION_OPEN=0 之后，公开注册关闭：只有 invite_codes 里
-- 未使用过的码才能创建同步空间，一个码用一次。
--
-- 生成码用 `worker/new-invite.ps1`，它会顺手把 hash 写进这张表。
CREATE TABLE IF NOT EXISTS invite_codes (
  code_hash     TEXT PRIMARY KEY,
  note          TEXT,
  created_at    INTEGER NOT NULL,
  used_at       INTEGER,
  used_space_id TEXT
);

CREATE INDEX IF NOT EXISTS idx_invite_codes_used ON invite_codes (used_at);
