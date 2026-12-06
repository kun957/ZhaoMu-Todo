-- 端到端加密（0011）
--
-- 背景见 todo/docs/e2ee-design.md。服务端只加四列，**不碰任何已有数据**：
--   e2ee            这个账号的空间开没开加密
--   dek_wrapped     被口令包裹的 DEK（服务端解不开）
--   kdf_salt        包裹 DEK 的 PBKDF2 盐
--   kdf_iterations  包裹 DEK 的 PBKDF2 迭代次数
--
-- 登录用的验证子沿用原来的 password_hash / salt / iterations 三列 ——
-- 老账号的 `password_hash` 本来就是 `base64(PBKDF2(password, salt, iters))`，
-- 客户端在本地算出来直接比对即可，**不需要重置密码、不需要迁移数据**。
--
-- 部署（必须在新 Worker 上线前跑，否则登录查询会退回不带加密列的老路径）：
--   npx wrangler d1 execute <库名> --remote --file=./migrations/0011_e2ee.sql
--
-- 注意：SQLite 不支持 `ADD COLUMN IF NOT EXISTS`，这个文件只能跑一次。

ALTER TABLE accounts ADD COLUMN e2ee INTEGER NOT NULL DEFAULT 0;

-- 包裹文本形如 `v1.<nonce>.<mac+ciphertext>`；空串表示没开加密。
ALTER TABLE accounts ADD COLUMN dek_wrapped TEXT NOT NULL DEFAULT '';

ALTER TABLE accounts ADD COLUMN kdf_salt TEXT NOT NULL DEFAULT '';

ALTER TABLE accounts ADD COLUMN kdf_iterations INTEGER NOT NULL DEFAULT 0;
