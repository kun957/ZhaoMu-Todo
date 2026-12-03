-- 删除邀请码表（0010）
--
-- 邀请码已经整体下线：注册只看邮箱验证码 + 每日上限，代码里不再有任何
-- `invite_codes` 的读写。这张表只剩历史数据，留着只会让人误以为它还在用。
--
-- 不可逆：执行前确认确实不再需要历史邀请码记录（`new-invite.ps1` 已删除，
-- 也没有任何接口会再生成或核销邀请码）。
--
-- 部署：
--   npm run db:drop-invite          # 远程
--   npm run db:drop-invite:local    # 本地

DROP TABLE IF EXISTS invite_codes;
