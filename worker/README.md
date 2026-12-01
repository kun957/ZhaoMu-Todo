# 朝暮Todo 云同步服务端

跑在 Cloudflare Workers 上的同步后端，配合 App 的「设置 → 云同步」使用。

- **Workers**：同步 API
- **D1**：SQLite，存快照和变更流
- 每天一次 Cron：压缩变更流

免费额度对个人使用绰绰有余（10 万请求/天，D1 5 GB）。

## 前置

- Cloudflare 账号
- Node.js 18+
- 一个已托管到 Cloudflare 的域名（**App 必须用自定义域名**，`*.workers.dev` 在国内被 DNS 污染 + SNI 阻断，用不了）

## 一、装依赖

```bash
cd todo/worker
npm install
npx wrangler login
```

## 二、创建 D1 数据库

```bash
npx wrangler d1 create qingdan-sync
```

把输出里的 `database_id` 填进 `wrangler.toml`：

```toml
[[d1_databases]]
binding = "DB"
database_name = "qingdan-sync"
database_id = "刚才那个 id"
```

## 三、建表

```bash
npx wrangler d1 execute qingdan-sync --remote --file=./schema.sql
```

## 四、生成一个同步空间

```powershell
powershell -ExecutionPolicy Bypass -File new-space.ps1 -Name "我的待办"
```

它会打印：

1. 一串 **同步码**（只显示一次，存好）
2. 一条 `INSERT INTO spaces ...` 语句

把那条 INSERT 拿到 D1 上执行：

```bash
npx wrangler d1 execute qingdan-sync --remote --command "INSERT INTO spaces (id, name, token_hash, created_at) VALUES ('...', '我的待办', '...', 1764547200);"
```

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
# 不带同步码：应该 401
curl https://sync.example.com/sync/status

# 带上同步码：应该返回 records/changes/devices/lastSeq
curl -H "Authorization: Bearer <同步码>" https://sync.example.com/sync/status
```

## 八、在 App 里配置

「设置 → 云同步」：

- **服务地址**：`https://sync.example.com`（不用带结尾斜杠）
- **同步码**：第 4 步生成的那串

点「保存并测试」，看到「连接正常：云端有 0 条记录」就通了。

第二台设备填**同一个地址 + 同一个同步码**，就是同一个人的数据。

## 接口

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/sync/pull?since=<seq>&limit=<n>` | 拉增量，返回 `changes` / `nextSeq` / `hasMore` |
| POST | `/sync/push` | 推本地变更，返回 `accepted` / `conflicts` / `lastSeq` |
| GET | `/sync/status` | 云端规模，测试连接用 |

鉴权统一用 `Authorization: Bearer <同步码>`。

### 冲突怎么处理

服务端**不做合并**，只裁决并回传：

- 推上来的 `rev` 比库里新 → 接受
- 不比库里新 → 放进 `conflicts`，把服务端那份原样回给客户端

客户端拿到后覆盖本地。这样「谁后改谁赢」（LWW），而且合并策略以后想升级（字段级、op-log）只用改客户端，服务端不用动。

### 为什么用 `rev` 而不是时间戳

`rev` 是客户端生成的 HLC（混合逻辑时钟），格式 `00000179...-00000-node`，定长所以字典序就是时间序。设备时钟不准也不会判断错先后。

## 数据隔离

`spaces` 表一行 = 一份独立数据。所有业务表都带 `space_id`，每条查询都按它过滤。

一个同步码对应一个 space。想给家人单独一份数据，就再跑一次 `new-space.ps1`。

## 成本

| 项目 | 免费额度 | 个人用量 |
|---|---|---|
| Workers 请求 | 100,000/天 | 几十次 |
| Workers CPU | 10 ms/次 | 1–3 ms |
| D1 存储 | 5 GB | 几 MB |
| D1 写 | 100,000 行/天 | 几百行 |
| Cron | 免费 | 1 次/天 |

**唯一要留意的是 10 ms CPU 上限**：一次 push 最多 100 条，远在该限制内。

## 常见问题

**Q：`wrangler deploy` 报 `zone not found`？**
域名的 NS 还没切到 Cloudflare，或者域名在另一个账号下。`nslookup -type=ns example.com` 确认一下。

**Q：App 里提示「同步码不正确或已失效」？**
服务端返回了 401。检查 `spaces` 表里有没有那行、`token_hash` 是不是按 SHA-256 算的。

**Q：App 里提示「服务地址不对：找不到同步接口」？**
返回了 404。确认地址填的是 `https://sync.example.com`，不是 `.../sync`。

**Q：国内访问慢？**
免费版没有中国大陆节点，请求会落到香港/新加坡/日本/美西。实测单项 0.2–1 秒。App 端已经做了超时和重试，后台同步可以接受。

**Q：图片会同步吗？**
暂不。当前版本只同步任务和专注记录，笔记里的图片仍走原来的本地备份。要同步图片需要加 R2 存储，接口已经预留了位置。
