-- 0012：账号备注（管理面板里标记「这是我朋友 / 熟人」）
--
-- 用户多了以后，光看用户名认不出谁是谁。加一列 note，管理员在云端管理面板
-- 「开通与充值 → 账号」里给账号写一句备注，之后列表里直接可见、可搜、可筛。
--
-- 部署（只跑一次）：
--   npx wrangler d1 execute qingdan-sync --remote --file=./migrations/0012_account_note.sql
--
-- 注意：SQLite 不支持 `ADD COLUMN IF NOT EXISTS`，这个文件只能跑一次；
-- 重复跑会报 duplicate column，属于预期，不是故障。
-- 这一列只是管理端备注，App 不读、不写，不影响同步和登录。

ALTER TABLE accounts ADD COLUMN note TEXT NOT NULL DEFAULT '';
