-- 兑换码支持「永久」（0009）
--
-- 朋友码可以在生成时选永久：`permanent = 1`，`days` 填 0（会被忽略）。
-- 永久在服务端写成 expires_at = 2100-01-01（PERMANENT_UNTIL），
-- **不是 0** —— 0 在 readSubscription 里表示「从未开通」。
--
-- 这条迁移是纯加列，不动已有数据；已有的兑换码一律按 permanent = 0 处理。
--
-- 部署：
--   npm run db:migrate:gift          # 远程
--   npm run db:migrate:gift:local    # 本地

ALTER TABLE redeem_codes ADD COLUMN permanent INTEGER NOT NULL DEFAULT 0;
