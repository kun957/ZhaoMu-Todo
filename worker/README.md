# 朝暮Todo 云同步服务端

跑在 Cloudflare Workers 上的同步后端，配合 App 的「设置 → 云同步」使用。

- **Workers**：同步 API + 账号 API
- **D1**：SQLite，存快照、变更流、账号和设备令牌
- 每天一次 Cron：压缩变更流

## 对外是账号，对内是同步码

用户看到的是「注册 / 登录账号」，看不到同步码。实际链路是：

```
注册账号 ──> 服务端建 space + 账号 + 签发第一枚 token
登录账号 ──> 校验密码 ──> 签发一台设备一枚 token（旧的作废）
同步     ──> Authorization: Bearer <token>   （和以前完全一样）
```

这样同步协议一行都不用改，账号层只是「换取 token 的前置步骤」。
一个账号对应一个 space（**创建账号 = 创建同步空间**）。

## 前置

- Cloudflare 账号
- Node.js 18+
- 一个已托管到 Cloudflare 的域名（**App 必须用自定义域名**，`*.workers.dev` 在国内被 DNS 污染 + SNI 阻断，用不了）

## 准备：复制配置模板

仓库里只放不含真实信息的 `wrangler.example.toml`。先复制一份，后面所有
域名、D1 id、发信地址都填到复制出来的 `wrangler.toml` 里 —— 它已在
`.gitignore` 中，真实配置不会被提交：

```bash
cd todo/worker
cp wrangler.example.toml wrangler.toml
```

## 二、装依赖

```bash
cd todo/worker
npm install
npx wrangler login
```

## 二、创建 D1 数据库

```bash
npx wrangler d1 create qingdan-sync
```

把输出里的 `database_id` 填进你自己的 `wrangler.toml`：

```toml
[[d1_databases]]
binding = "DB"
database_name = "qingdan-sync"
database_id = "刚才那个 id"
```

## 三、建表

全新库一次到位：

```bash
npm run db:init
```

**已经部署过旧版本的库**跑迁移，别重跑 schema：

```bash
npm run db:migrate
```

迁移按顺序都要跑：

```bash
npm run db:migrate         # 0002：accounts / tokens / login_attempts
npm run db:migrate:email   # 0003：accounts.email + email_codes
npm run db:migrate:invite  # 0004：invite_codes（历史，邀请码已下线，新库可不跑）
npm run db:migrate:signup  # 0005：signup_codes（注册前发邮箱验证码）
npm run db:migrate:subs    # 0006：subscriptions + redeem_codes（专业版订阅）
npm run db:migrate:orders  # 0007：orders（扫码付费订单）
npm run db:migrate:email-unique  # 0008：一个邮箱只归一个账号（部分唯一索引）
npm run db:migrate:gift    # 0009：redeem_codes.permanent（永久兑换码）
npm run db:drop-invite     # 0010：删除 invite_codes（邀请码已下线）
```

`0008` 建索引前**必须先查重**，有重复时语句会失败（这是刻意的），
先跑 `SELECT email, COUNT(*) FROM accounts WHERE email IS NOT NULL
AND email != '' AND email_verified = 1 GROUP BY email HAVING COUNT(*) > 1`
人工确认留哪个账号，再执行迁移。详见迁移文件头部注释。

`0002` 建账号体系，`0003` 加邮箱联动，`0004` 加一次性邀请码（**已删除**：
`0010` 直接 DROP 掉这张表，代码里也没有任何引用），`0005` 加注册验证码表，
`0006` 加专业版订阅和兑换码（**会给所有存量空间补 90 天**，避免上线当天全员
断供），`0009` 给兑换码加「永久」标记。旧数据（`spaces` / `records` /
`changes` / `devices` / `pair_codes`）不动，老同步码**继续有效** —— 老设备
升级后可以在 App 里「绑定账号」转正。

本地调试用 `--local` 版本：`npm run db:init:local` / `npm run db:migrate:local`
/ `npm run db:migrate:email:local` / `npm run db:migrate:signup:local` /
`npm run db:migrate:gift:local`。

## 四、可选的环境变量

在 `wrangler.toml` 里加 `[vars]`，或者在 Cloudflare 面板里配：

```toml
[vars]
# 老接口 /space/create 的开关（默认开）。设 "0" 时这个不需要账号的接口
# 直接 403，避免被刷额度。**它不再影响 /account/register**：邀请码已下线，
# 注册只靠邮箱验证码和每日上限。
REGISTRATION_OPEN = "0"

# 每天最多创建多少个账号，默认 20。一次性码已经控制总量，这个只是兜底。
MAX_DAILY_SIGNUPS = "20"

# PBKDF2 迭代次数，默认 100000。见下面「CPU」一节，别乱调。
PASSWORD_ITERATIONS = "100000"

# 发件人。必须和 Resend 里验证过的域名一致。
MAIL_FROM = "朝暮Todo <noreply@sync.example.com>"

# 订阅拦截：1 = 未开通 / 已到期的账号只能拉、不能推（也不能上传图片）。
# 新账号注册不送天数，所以官方部署这里必须是 1，否则注册完照样能同步。
# 自建部署建议保持 "0"（不拦），否则新注册的人会直接用不了同步。
SUBSCRIPTION_ENFORCE = "1"
```

### 给朋友发兑换码（免费时长）

邀请码已经整体下线：注册只要邮箱验证码，不再需要任何码。想让朋友免费
用一段时间（或者永久），给他发一个**朋友兑换码**：

```powershell
cd todo/worker
powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Days 30 -Note "给老王"
powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Permanent -Note "给家人"
```

它会生成一串形如 `FUA2-VT4R-SFU2-FQFR-6A5Z-828A` 的码（只在终端显示这一次），
并自动把哈希写进 D1 的 `redeem_codes` 表。对方在 App 的
「设置 → 云同步 → 兑换码」里输入即可，注册前后都能兑。

- 一个码只能用一次；要给同一个人续两次，就生成两个码。
- `-Permanent` 把到期写成 2100-01-01，App 显示「专业版 · 永久」；
  已经是永久的账号再兑别的码不会被改小，也不叠加。
- 到期时间从 `max(现在, 当前到期)` 起算，还没到期就续会往后顺延。

管理命令：

```bash
# 还有多少码没被兑换
npx wrangler d1 execute qingdan-sync --remote \
  --command "SELECT COUNT(*) FROM redeem_codes WHERE used_at IS NULL"

# 谁兑换了什么
npx wrangler d1 execute qingdan-sync --remote \
  --command "SELECT note, days, permanent, used_at, used_space_id FROM redeem_codes"
```

服务端只存兑换码的 SHA-256，**脚本跑完就看不到明文了**；没记下来只能重新生成。

### 再挡一层脚本

注册开放之后，公开接口有登录、注册、找回密码、扫码配对。如果 Cloudflare
账号支持 Rate limiting，可以在面板 → Security → WAF 加一条：

- 路径匹配 `starts_with(http.request.uri.path, "/account/")`
- 每 IP 每分钟 10 次，超了返回 429

App 能正常处理 429（提示稍后再试）。**别用 Managed Challenge / Bot
Fight 挡 API**——Dart 的 HTTP 客户端过不了人机验证，会把正常请求一起挡掉。

`RESEND_API_KEY` 建议用 secret，别写进 toml：

```bash
npx wrangler secret put RESEND_API_KEY
```

本地想跑通邮箱流程又不想真发信，可以临时设 `MAIL_DEV_LOG = "1"`：
验证码会打到 `wrangler dev` 的日志里。**生产环境不要开**。

不配 `RESEND_API_KEY` 时，邮箱接口会返回 503「邮件服务还没配置」，
其余功能（账号密码、同步）照常可用。

## 五、部署

```bash
npx wrangler deploy
```

此时会有个 `https://qingdan-sync.<你的子域>.workers.dev` 地址——**只用来验证，App 里不要填它**。

## 六、绑定自定义域名

域名托管到 Cloudflare 后，在 `wrangler.toml` 里取消注释：

```toml
routes = [
  { pattern = "sync.example.com", custom_domain = true }
]
```

再 `npx wrangler deploy` 一次。Cloudflare 会自动建 DNS 记录并签证书，通常 1–5 分钟生效。

## 七、验证

```bash
# 注册一个账号：返回 token
# 新客户端会先调 /account/signup/code 发验证码，再带着 email + emailCode
# 一起来注册；核过才建号，并同时绑定邮箱。
curl -X POST https://sync.example.com/account/register \
  -H "Content-Type: application/json" \
  -d '{"username":"demo","password":"demo-password","deviceId":"dev-1","deviceName":"测试机"}'

# 用账号登录，换这枚设备 token
curl -X POST https://sync.example.com/account/login \
  -H "Content-Type: application/json" \
  -d '{"username":"demo","password":"demo-password","deviceId":"dev-2","deviceName":"第二台"}'

# 带上任意一枚 token：应该返回 records/changes/devices/lastSeq
curl -H "Authorization: Bearer <token>" https://sync.example.com/sync/status
```

## 接口

### 公开接口（不用 token）

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/app/latest?platform=android\|windows` | App 更新检查：最新版本号、安装包直链、整篇说明（按段切好）、是否强制更新 |

`/app/latest` 不鉴权、不碰数据库，读的是 GitHub 的最新 Release（仓库可用
`RELEASE_REPO` 改，默认 `kun957/ZhaoMu-Todo`）。**发版流程不用为它做任何事**：
Release 一发布就自动生效。

取数分三层，从信息最全到最轻：

1. `api.github.com/.../releases/latest`：有附件大小和完整正文。未认证只有 60 次/小时，
   且共享出口 IP，实测会被别人吃光直接 403；按需配 `GITHUB_TOKEN`（只读即可）提到 5000 次/小时；
2. `github.com/<repo>/releases.atom`：不吃 API 配额，给出版本号和正文条目；
3. `github.com/<repo>/releases/latest` 的 302：只给版本号，安装地址按发版命名规则拼。

三层都失败才返回 503。**永远不编造版本号** —— 客户端会拿它和本地版本比，编错就是误报。

> 兜底分支依赖 `dist/` 的文件命名（`zhaomu-todo-<版本>.apk`、
> `zhaomu-todo-<版本>-windows-setup.exe`）。改名要同步改 `guessAssetUrl`
> 和项目根目录的 AGENTS.md。

### 账号（不需要先有同步码）

| 方法 | 路径 | 说明 |
|---|---|---|
| POST | `/account/signup/code` | 注册前给邮箱发 6 位验证码（不建账号、不动同步空间） |
| POST | `/account/register` | 注册：建 space + 账号 + 首枚 token，返回 `token`；带 `email` + `emailCode` 时核过才建号，并同时绑定邮箱 |
| POST | `/account/login` | 登录：校验密码，给这台设备签发新 token（同设备旧的作废） |
| POST | `/account/recover` | **已停用**：恢复码机制下架，固定返回 410 和一句提示 |
| POST | `/account/password/forgot` | 给绑定过的邮箱发 6 位重置码（无论邮箱在不在，都回同一句） |
| POST | `/account/password/reset` | 邮箱 + 验证码 + 新密码 → 重置并签发 token |

### 需要 token

| 方法 | 路径 | 说明 |
|---|---|---|
| POST | `/account/bind` | 老空间补绑账号（迁移用）；当前 token 会转正进 `tokens` 表 |
| POST | `/account/password` | 改密码。已登录设备**不需要旧密码**（传了 `oldPassword` 才会校验） |
| POST | `/account/recovery/rotate` | **已停用**：固定返回 410，不会再生出恢复码 |
| POST | `/account/redeem` | 用兑换码开通 / 续期专业版，一个码只能用一次 |
| POST | `/account/email` | 设置 / 更换邮箱，发验证码 |
| POST | `/account/email/verify` | 提交 6 位验证码，邮箱绑定生效 |
| POST | `/account/logout` | 吊销当前这枚 token，其它设备不受影响 |
| POST | `/account/delete` | 注销账号：验密码后删掉账号和它的同步空间（不可恢复） |
| GET | `/account/me` | 账号名 + 邮箱 + 设备列表 |
| POST | `/pair/create` | 生成一次性配对码（5 分钟，只保留最新一个） |
| POST | `/pair/claim` | 用配对码给扫码设备签发一枚自己的 token |
| GET | `/sync/pull?since=<seq>&limit=<n>` | 拉增量，返回 `changes` / `nextSeq` / `hasMore` |
| POST | `/sync/push` | 推本地变更，返回 `accepted` / `conflicts` / `lastSeq` |
| GET | `/sync/status` | 云端规模，测试连接用 |

### 鉴权与凭据

- 所有同步接口统一用 `Authorization: Bearer <token>`。
- **一设备一 token**：登录 / 注册 / 扫码都会签发新 token，同一设备再操作会先把旧的置 `revoked = 1`。
- 服务端只存 `token_hash`（SHA-256），明文只在签发那一次返回。
- 认证先查 `tokens` 表，查不到再回退旧版的 `spaces.token_hash` —— 这条回退只为不断掉老设备。老设备执行一次「绑定账号」后，legacy hash 会被抹成 `acct:<spaceId>`，此后只走 devices token。

### 密码与邮箱

找回密码只剩两条路：

| 路径 | 需要什么 | 适用场景 |
|---|---|---|
| 邮箱验证码 | 绑定的邮箱 | 密码忘了、设备也掉了 |
| 已登录设备改密码 | 一台还能登录的设备 | 密码忘了但设备还在 |

- 密码：PBKDF2-SHA256，每条记录自带 `salt` 和 `iterations`，以后调全局参数不影响老账号。
- **邮箱是唯一的找回凭据**：注册时邮箱随建号一起验证；老空间绑定账号后也会立刻
  走一遍邮箱验证。恢复码机制已经下架，`accounts.recovery_hash` 只作为废弃列保留，
  新账号写空串，代码不再读写它。
- 邮箱验证码：6 位数字，10 分钟有效，错误 5 次作废，一次性。
  - 同一账号发验证码：每小时最多 5 封
  - 同一邮箱发重置码：每小时最多 3 封（超了静默返回，不暴露）
  - `/account/password/forgot` 对不存在的邮箱也返回同一句，防邮箱枚举
- 登录失败：同一用户名 5 次锁 15 分钟；同一 IP 30 次锁 1 小时。
  用户名不存在时也照样跑一遍 PBKDF2，避免「响应快 = 这个名字没注册」的枚举。

### 专业版订阅（自己搭的人可以整段忽略）

官方服务器按订阅收费；**自己部署的不受影响**：不配 `SUBSCRIPTION_ENFORCE`
就完全不拦同步，`subscriptions` 表里没有行也照常用。

状态全由 `expires_at` 推出来（不存 status 列，避免状态和时间打架）：

| 距到期 | 状态 | 能拉 | 能推 |
|---|---|---|---|
| 未到期 | `trial` / `active` | ✅ | ✅ |
| 过期 0–7 天 | `grace` | ✅ | ❌ |
| 过期 7 天以上 | `expired` | ✅ | ❌ |

- **注册不送任何天数**：新账号默认 `expired`，本机功能照常，云同步要等
  兑换码或付费订单写入订阅
- **拉取永远不拦**：到期后用户仍然能把数据全部导出去，这是不被骂的底线
- 推送被拒时返回 **402**，body 里有 `expiresAt` 和一句给用户看的人话
- 迁移脚本会给**所有存量空间补 90 天**（`source = 'grandfather'`），
  不做这一步的话，打开拦截的那一刻就是全员断供

生成朋友兑换码（一个码只能用一次，用掉即作废）：

```powershell
cd todo/worker
powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Days 30 -Note "给老王"
powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Days 365 -Note "年付"
powershell -ExecutionPolicy Bypass -File new-gift.ps1 -Permanent -Note "给家人"
```

服务端只存 SHA-256，**脚本跑完就看不到明文了**。用户在 App 的
「设置 → 云同步」里输入，剩余天数往后顺延（还没到期就续不会吞掉剩下的天数）。
永久码写成 2100-01-01，App 显示「专业版 · 永久」；已永久的账号再兑不叠加。

上线顺序（从零部署时按这个来；官方实例已经走完这几步，现在是开着的）：

1. `npm run db:migrate:subs`
2. `npx wrangler deploy` —— 这一版**先别配** `SUBSCRIPTION_ENFORCE`
3. 观察一两天，确认 `/sync/status` 里每个人都有 `subscription`
4. 配上 `SUBSCRIPTION_ENFORCE = "1"` 再部署一次

上线顺序不照做的话，最坏情况是存量用户集体断供：先跑迁移（里面有 90 天
补丁），部署时先别开 `SUBSCRIPTION_ENFORCE`，观察一两天再打开。

**2026-12-03 起官方实例的现状**：注册不送天数 + `SUBSCRIPTION_ENFORCE=1`，
新注册账号只能本地用，push 和图片上传返回 402（文案是「账号还没开通云同步」），
pull 和图片下载仍然放行。

### 扫码付费（可选，自己搭的人可以整段忽略）

个人收款码**没有支付回调**，所以这里走半自动闭环：

```
下单 → 用户付款时把 6 位短码填进备注 → 点「我已付款」
     → 你核对到账，跑一条命令核销 → 订阅自动加天数
```

App 里「设置 → 云同步 → 开通 / 续费」就是这个流程；用户付完钱回页面
点一下，购买页会自己轮询到你核销为止。

要配三个东西（都可以不配，不配就走默认）：

```toml
[vars]
# 收款码图片地址（https）。App 购买页直接显示它，换码不用发新版 App。
PAY_QR_URL = "https://你的图床/pay-qr.png"

# 价格（分）。默认月付 500 = ¥5，年付 5000 = ¥50。
PRICE_MONTH_CENTS = "500"
PRICE_YEAR_CENTS = "5000"
```

管理密钥必须用 secret 存（**不配的话核销接口直接 503**，不会变成人人可核销）：

```bash
npx wrangler secret put ADMIN_TOKEN
```

日常操作：

```powershell
cd todo/worker
$env:ADMIN_TOKEN = "你配的那个密钥"

# 看近 48 小时待核销的订单
powershell -ExecutionPolicy Bypass -File confirm-order.ps1 -List

# 按用户付款备注里的短码核销（也可以直接给订单 uuid）
powershell -ExecutionPolicy Bypass -File confirm-order.ps1 -Order AB12CD
```

核销是幂等的：同一笔重复执行只会提示「之前已经核销过」，不会重复加天数。

新增接口：

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/billing/config` | 价格档位、收款码、提示语 |
| POST | `/billing/order` | 下单（同一空间只保留一张未支付的单） |
| GET | `/billing/order/:id` | 查订单状态（App 轮询用） |
| POST | `/billing/order/:id/submit` | 用户点「我已付款」 |
| POST | `/billing/order/:id/reopen` | 用户点错了「我已付款」：撤回提交，退回待付款并重新计时 30 分钟 |
| GET | `/billing/orders` | 订单列表（需 `x-admin-token`）。可带 `hours=` 和 `status=open/pending/submitted/paid/all` |
| POST | `/billing/confirm` | 核销并开通（需 `x-admin-token`） |
| GET | `/billing/accounts` | 按用户名 / 邮箱 / 空间 id 查账号和订阅（需 `x-admin-token`） |
| POST | `/billing/grant` | 手动加天数 / 设永久，`source = manual`（需 `x-admin-token`） |
| POST | `/billing/gift` | 生成兑换码并写库，明文只在响应里出现一次（需 `x-admin-token`） |
| GET | `/billing/overview` | 待核销数、今日收入、近 30 天收入、有效订阅数（需 `x-admin-token`） |
| POST | `/billing/notify` | 第三方平台回调，**现在是 501 占位** |

> 所有 JSON 响应都带 `access-control-allow-origin: *`，`OPTIONS` 的允许头里
> 包含 `x-admin-token`。这是给浏览器里的 `admin.html` 用的：App 是原生请求
> 本来就不看 CORS，没有这个头时网页会调不通。

> 以后要接第三方聚合支付：在 `/billing/notify` 里补验签、把平台订单号写进
> `orders.external_id`（唯一索引挡住重复回调），然后复用 `confirm` 那套
> 「条件更新 + 加天数」。订单模型和 App 界面都不用动。

### 管理入口

日常的核销 / 加天数 / 发兑换码，用根目录的 `sync-admin/` 本地面板
（双击 `启动云同步管理.cmd`）：它直接读写 D1，不经过 Worker，也不用部署，
每一下都有二次确认。

下面这几个 `/billing/*` 管理接口是给「以后想远程或手机上管理」准备的，
目前没有页面在用；`confirm-order.ps1` / `new-gift.ps1` 也仍然可用 ——
面板打不开时，命令还是最可靠的兜底。

### 注销账号（删除同步空间）

一个账号对应一个同步空间，所以「注销账号」就是唯一能销毁同步空间的入口：

```bash
curl -X POST https://sync.example.com/account/delete \
  -H "Authorization: Bearer <token>" \
  -H "Content-Type: application/json" \
  -d '{"password":"demo-password"}'
```

- **要密码**：只有 token 不够，避免拿到设备的人一键删库；忘了密码先用绑定邮箱重设。
- **只删自己的**：所有 DELETE 都限定在当前 token 的 `space_id` / 账号 id 上，
  别的空间一行都不动。
- **删什么**：`spaces`、`accounts`、`tokens`、`records`、`changes`、`devices`、
  `pair_codes`、这个账号的 `email_codes`；`login_attempts` 只清这个用户名自己的
  失败计数（`ip:*` 是多人共用的，不动）。已经兑换掉的兑换码保留记录（`used_at`），
  不会因为注销又变回可用。
- **不可恢复**：没有回收站。跑之前确认 D1 有备份（`npx wrangler d1 export`）。
- 注销后用户名立刻释放，可以重新注册同名账号；其他设备上的 token 同时失效，
  会提示同步码不正确，需要重新登录。
- 老式手填同步码、还没绑账号的空间会返回 409，用 App 里的「断开连接」即可。

### 冲突怎么处理

服务端**不做合并**，只裁决并回传：

- 推上来的 `rev` 比库里新 → 接受
- 不比库里新 → 放进 `conflicts`，把服务端那份原样回给客户端

客户端拿到后覆盖本地。这样「谁后改谁赢」（LWW），而且合并策略以后想升级（字段级、op-log）只用改客户端，服务端不用动。

## 数据隔离

`spaces` 表一行 = 一份独立数据，一个账号对应一个 space。所有业务表都带 `space_id`，每条查询都按它过滤。

想给家人单独一份数据：让对方自己注册一个账号即可，不需要手工建空间。

## 成本与 CPU

| 项目 | 免费额度 | 个人用量 |
|---|---|---|
| Workers 请求 | 100,000/天 | 几十次 |
| Workers CPU | **10 ms/次** | 同步 1–3 ms；**登录约几毫秒到十几毫秒** |
| D1 存储 | 500 MB | 几 MB |
| D1 写 | 100,000 行/天 | 几百行 |
| Cron | 免费 | 1 次/天 |

**注册 / 登录会吃 CPU**：PBKDF2 十万次迭代在免费计划的 10 ms 预算里可能吃紧。
上线前先在真实计划上量一下登录耗时；超了就：

1. 把 `PASSWORD_ITERATIONS` 调到 50000（安全性会降一档，仍比单轮 SHA-256 强得多）；
2. 或者升级到 Workers 付费计划（$5/月，CPU 预算 30s），这是更推荐的做法。

## 账号体系的上限（已知）

- **一个账号一个空间**。想「工作 / 生活」两份数据，目前就注册两个账号。
  要支持一对多，把 `accounts.space_id` 拆成 `memberships` 表即可，接口不用改。
- **删账号走 `POST /account/delete`**（App 里「账号安全 → 注销账号」，要密码确认）。
  确实要绕过 App 直接清库时：
  ```sql
  DELETE FROM email_codes WHERE account_id IN (SELECT id FROM accounts WHERE space_id = '<spaceId>');
  DELETE FROM pair_codes WHERE space_id = '<spaceId>';
  DELETE FROM spaces WHERE id = '<spaceId>';
  DELETE FROM records WHERE space_id = '<spaceId>';
  DELETE FROM changes WHERE space_id = '<spaceId>';
  DELETE FROM devices WHERE space_id = '<spaceId>';
  DELETE FROM tokens  WHERE space_id = '<spaceId>';
  DELETE FROM accounts WHERE space_id = '<spaceId>';
  ```
- **注册必须带邮箱验证**：0.16.22 起注册和绑定老空间都要求先收邮箱 6 位码，
  邮箱是唯一的找回凭据；恢复码机制已停用，服务端不再生成。

## 常见问题

**Q：`wrangler deploy` 报 `zone not found`？**
域名的 NS 还没切到 Cloudflare，或者域名在另一个账号下。`nslookup -type=ns example.com` 确认。

**Q：App 里提示「用户名或密码不正确」？**
统一文案，不区分「没这个用户」和「密码错」——这是刻意的，防用户名枚举。

**Q：App 里提示「密码错太多次，N 分钟后再试」？**
撞到登录限流了。等锁过期，或者让另一个 IP 试。

**Q：App 里提示「服务地址不对：找不到同步接口」？**
返回了 404。确认地址填的是 `https://sync.example.com`，不是 `.../sync`。

**Q：老设备升级后还能同步吗？**
能。认证保留了对旧 `spaces.token_hash` 的回退。进云同步页点「绑定账号」即可转正，
转正之后旧同步码就不能单独吊销的问题也一并解决了。

**Q：忘记密码又收不到邮箱验证码？**
先确认绑的是常用邮箱 —— 只有它能找回密码。还有设备登录着的话，直接进
「账号安全」改密码或换绑邮箱；设备全掉线、邮箱也收不到信，就真的找不回了
（服务端只有密码哈希，没有明文，也没有恢复码了）。

**Q：旧版本 App 里的「恢复码」还能用吗？**
不能，接口已经停用并固定返回 410。升级到新版本后用绑定邮箱找回密码。

**Q：邮箱验证码收不到？**
1. 先看垃圾箱；
2. 确认 `RESEND_API_KEY` 和 `MAIL_FROM` 配了，且域名在 Resend 里验证通过；
3. 看 Workers 日志里有没有 `resend failed 4xx`；
4. 本地调试可以设 `MAIL_DEV_LOG=1`，验证码会直接打在 wrangler 日志里。

**Q：图片会同步吗？**
会（App 0.17.0 起）。图片本体存在 R2 里，key 是
`s/<space_id>/<attachment_id>.jpg`；笔记正文里的 `![](attachments/<id>.jpg)`
就是清单，客户端按需取，不需要额外同步元数据。

首次启用要做三件事（R2 免费额度也要先在 Dashboard 里激活）：

```powershell
npx wrangler r2 bucket create qingdan-attachments
npx wrangler d1 execute qingdan-sync --remote --file=schema.sql   # 建 blob_gc / blob_purge
npx wrangler deploy
```

删图是延迟的：彻底删除任务 / 删掉正文里的图片引用只登记，7 天后才真删
（给还没同步到的设备留下载窗口）；重新上传同一张图会撤销登记。
注销账号时会在同一个事务里登记整空间清理，cron 按前缀删干净。

**Q：国内访问慢？**
免费版没有中国大陆节点，请求会落到香港/新加坡/日本/美西。实测单项 0.2–1 秒。
App 端已经做了超时和重试，后台同步可以接受。
