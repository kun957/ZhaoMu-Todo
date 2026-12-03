-- 专业版订阅（0006）
--
-- 背景：云同步从「免费」改成「自己的服务器免费 / 用官方服务器收费」。
-- 这一步只加表，不改任何已有数据 —— 老数据一行都不动。
--
-- 部署：
--   npm run db:migrate:subs          # 远程
--   npm run db:migrate:subs:local    # 本地

-- 订阅：一个 space 一行。
--
-- 主键用 space_id 而不是 account_id，是因为 `authenticate()` 拿到的就是
-- spaceId，这样 `/sync/push`、`/sync/status` 这些接口查订阅时多一次点查就够，
-- 不需要再关联 accounts 表。空间和账号本来就是 1:1（一个账号一份空间）。
--
-- 刻意不存 status 列：有效 / 宽限 / 过期全部由 `expires_at` 推导
-- （见 index.ts 的 readSubscription）。存了会出现「状态说有效、时间已过期」
-- 这种自相矛盾的数据，每次改逻辑都要回填，不如不存。
CREATE TABLE IF NOT EXISTS subscriptions (
  space_id    TEXT PRIMARY KEY,
  plan        TEXT NOT NULL DEFAULT 'official',  -- official | free
  expires_at  INTEGER NOT NULL DEFAULT 0,        -- 毫秒时间戳；0 = 从未开通
  source      TEXT NOT NULL DEFAULT 'trial',     -- trial | grandfather | redeem | manual | platform
  external_id TEXT,                              -- 外部订单号，支付回调幂等用
  created_at  INTEGER NOT NULL,
  updated_at  INTEGER NOT NULL
);

-- 兑换码：只存 SHA-256，明文只在生成时显示一次（和 invite_codes 一个口径）。
--
-- 这是阶段 1 唯一的收款通路：管理员用 new-redeem.ps1 生成，用户在 App 里
-- 输入核销。一个码只能用一次，用完即 `used_at` 落值。
CREATE TABLE IF NOT EXISTS redeem_codes (
  code_hash     TEXT PRIMARY KEY,
  days          INTEGER NOT NULL,             -- 这个码兑换多少天
  note          TEXT,                         -- 给谁的，仅管理员可见
  created_at    INTEGER NOT NULL,
  used_at       INTEGER,                      -- 非空 = 已用掉
  used_space_id TEXT                          -- 用在了哪个空间，方便追溯
);

CREATE INDEX IF NOT EXISTS idx_redeem_codes_used ON redeem_codes (used_at);

-- ---------------------------------------------------------------- 存量空间
--
-- 必须做：迁移之前创建的 space 都没有订阅行，按 readSubscription 的规则会
-- 直接判成 expired。一旦打开 SUBSCRIPTION_ENFORCE=1，这些用户会立刻同步
-- 失败 —— 上线当天全员断供。
--
-- 所以给存量空间一次性补 90 天，source 单独标 'grandfather'，以后想区分
-- 「赠送到期」和「试用到期」只看这一列。
--
-- INSERT OR IGNORE 保证幂等：这条语句重复执行不会覆盖已经开通的订阅。
INSERT OR IGNORE INTO subscriptions
  (space_id, plan, expires_at, source, created_at, updated_at)
SELECT id,
       'official',
       (strftime('%s','now') * 1000) + 90 * 86400000,
       'grandfather',
       strftime('%s','now') * 1000,
       strftime('%s','now') * 1000
  FROM spaces;
