-- 付费订单（0007）
--
-- 「扫码支付 → 自动/半自动开通专业版」的订单台账。
--
-- 设计取舍：
--
-- 1. **订单只描述「该给多少天」，不描述「怎么付的」。**
--    付款通道以后可能从「个人收款码 + 人工核销」换成第三方聚合支付，
--    换通道时只改 confirm 的来源（source 列），订单模型一行不用动。
--
-- 2. **`short_code` 是给用户填在支付备注里的 6 位码。**
--    个人收款码没有回调，只能靠「备注」把一笔到账和一份订单对上。
--    码要短到好抄、又要够随机（32^6 ≈ 10 亿），冲突了重新生成即可。
--
-- 3. **状态机**
--      pending   → 已下单，等用户付款
--      submitted → 用户点了「我已付款」，等你核对
--      paid      → 已核销，订阅已加天数
--      expired   → 超时未付，自动关单
--    `paid` 是不可逆终态：核销和开通在同一个 batch 里，不会出现
--    「订单一 paid、天数没加」的中间态。
--
-- 4. **`external_id` 留给第三方平台订单号**，唯一索引保证回调重复投递
--    时只有第一次能落库。
CREATE TABLE IF NOT EXISTS orders (
  id           TEXT PRIMARY KEY,
  space_id     TEXT NOT NULL,
  days         INTEGER NOT NULL,       -- 这一单买多少天
  amount_cents INTEGER NOT NULL,       -- 金额（分），展示用
  status       TEXT NOT NULL DEFAULT 'pending',
  short_code   TEXT NOT NULL UNIQUE,   -- 用户填在支付备注里的码
  source       TEXT NOT NULL DEFAULT 'manual',  -- manual | platform
  external_id  TEXT,                   -- 第三方平台订单号
  created_at   INTEGER NOT NULL,
  expires_at   INTEGER NOT NULL,       -- 未支付超时时间
  paid_at      INTEGER
);

CREATE INDEX IF NOT EXISTS idx_orders_space ON orders (space_id, created_at);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders (status, created_at);
CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_external
  ON orders (external_id) WHERE external_id IS NOT NULL;
