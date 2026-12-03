-- 0008：一个邮箱只归一个账号（应用层复查之外的数据库兜底）。
--
-- 背景：注册、绑定账号、换邮箱三处都会在发码前查一次「这个邮箱有没有被
-- 别的账号验证过」，但 `/account/email/verify` 在验证码通过、真正写库的
-- 那一刻并没有复查；而 Worker 会并发执行，两个请求完全可能在对方写库
-- 之前都查完、然后都写成功。应用层查得再严也堵不住这种交错，所以让
-- 数据库自己拒绝第二条。
--
-- 只对「已验证」的邮箱生效：没绑邮箱（NULL）和空串的行不进索引，存量
-- 账号不会因为互相"空着"而建不上索引，也不会影响老库升级。
--
-- ⚠️ 建索引前先跑一遍查重。有重复时这条语句会失败 —— 这是刻意设计的，
--    别改成强制建立：
--
--   SELECT email, COUNT(*) AS n
--     FROM accounts
--    WHERE email IS NOT NULL AND email != '' AND email_verified = 1
--    GROUP BY email HAVING n > 1;
--
-- 查出结果就人工确认该留哪个账号：把另一条的 email 置空（或者让用户
-- 重新绑别的邮箱），再回来跑这条迁移。重复在数据库里无法自动裁决 ——
-- 清错了会让那个账号永久失去找回密码的唯一凭据。
--
-- 执行：npx wrangler d1 execute qingdan-sync --remote --file=./migrations/0008_email_unique.sql

CREATE UNIQUE INDEX IF NOT EXISTS idx_accounts_email_unique
  ON accounts (email)
  WHERE email IS NOT NULL AND email != '' AND email_verified = 1;
