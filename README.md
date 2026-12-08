<div align="center">

<img src="assets/icon/app_icon_512.png" width="104" alt="朝暮Todo">

<h1>朝暮Todo</h1>

<p><strong>本地优先、云同步可选的跨平台待办与专注应用</strong><br>
手机随手记，电脑上看板。数据默认存在自己的设备里，需要多设备时再开云同步。</p>

<p>
  <img src="https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white" alt="Flutter">
  <img src="https://img.shields.io/badge/Dart-3.6+-0175C2?logo=dart&logoColor=white" alt="Dart">
  <img src="https://img.shields.io/badge/Android%20%7C%20Windows-verified-2E7D6B" alt="Platform">
  <img src="https://img.shields.io/badge/version-0.19.33-2E7D6B" alt="Version">
  <img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPL-3.0">
  <a href="https://github.com/kun957/ZhaoMu-Todo/releases/latest"><img src="https://img.shields.io/badge/Download-APK-2E7D6B?logo=android&logoColor=white" alt="下载 APK"></a>
</p>

</div>

<p align="center">
  <a href="https://github.com/kun957/ZhaoMu-Todo/releases/download/v0.17.8/zhaomu-promo-720p.mp4"><img src="docs/video/zhaomu-promo-preview.gif" width="640" alt="朝暮Todo 演示：开场、首页、笔记、云同步、收尾"></a>
</p>

## 下载

- **官网**：[ykp957.xyz](https://ykp957.xyz) — 下载页、云同步收费说明、隐私政策与更新日志都在这里
- **Android 安装包**：[zhaomu-todo-0.19.33.apk](https://github.com/kun957/ZhaoMu-Todo/releases/download/v0.19.33/zhaomu-todo-0.19.33.apk) — arm64 单架构，约 45 MB，可直接覆盖安装旧版本，装好后的应用名是「朝暮Todo」
- **Windows 安装包**：[zhaomu-todo-0.19.33-windows-setup.exe](https://github.com/kun957/ZhaoMu-Todo/releases/download/v0.19.33/zhaomu-todo-0.19.33-windows-setup.exe) — 64 位安装程序，约 33 MB，装完带开始菜单和桌面快捷方式；数据库和备份都在「文档」目录，覆盖升级不会动数据
- **完整演示视频**：[zhaomu-promo-720p.mp4](https://github.com/kun957/ZhaoMu-Todo/releases/download/v0.17.8/zhaomu-promo-720p.mp4) — 68 秒 / 720p / 带声音 / 约 5.2 MB
- **历史版本**：[Releases](https://github.com/kun957/ZhaoMu-Todo/releases)

## 这是什么

朝暮Todo 是一款参考「Todo清单」形态的待办应用：日期条管今天的事，月视图管这个月的事，番茄钟管专注，统计管回顾，每一条待办里还能写一整页 Markdown 笔记。

它默认不依赖服务器：任务、笔记、专注记录都写在本机 SQLite 里，不登录、不联网也能完整使用。从 0.16.4 起多了一个**可选的云同步**——注册一个账号（或在「连接设置」里填入自己部署的服务地址），手机和电脑就能共用一份待办；后来还支持直接用自己的网盘，不必开服务器。0.17.0 起笔记里的图片也会一起同步。登录账号并开启加密后，云端内容端到端加密、服务器只存密文（0.19.22 起支持、0.19.32 起默认开启）。不开云同步，它和纯单机版没有区别。

多设备同步走官方服务器时，服务端是一个独立的 Cloudflare Worker，代码在 [`worker/`](worker/) 里，也可以自己部署；不想用就去「设置 → 云同步」里退出登录，本机数据一条不动。用网盘同步则不需要跑服务端。

云同步分三条路：**用自己的网盘、自己部署服务端都完全免费**；用官方服务器则按订阅收费，价格公开，到期后仍能把数据全部下载下来。下面单独说明。

## 云同步与收费

**软件本身不收费。** 朝暮Todo 以 GPL-3.0 开源，待办、笔记、日历、专注、统计这些本地功能全部免费，不注册、不联网也能完整使用，没有广告，也没有「高级版解锁本地功能」这种设计。唯一要付费的是：**用开发者提供的官方同步服务器**。

| | 官方服务器 | 自己的网盘 | 自己部署 |
|---|---|---|---|
| 费用 | 按订阅收费（月付 / 年付），也支持兑换码 | 免费（网盘本身的空间套餐另算） | 完全免费 |
| 需要准备 | 注册一个账号，在线开通 | 一个支持 WebDAV 的网盘账号（地址默认预填坚果云） | 一个 Cloudflare 账号 + 一个已托管到 Cloudflare 的域名 |
| 花多久 | 几分钟 | 几分钟 | 约 10–15 分钟 |
| 谁维护 | 开发者 | 网盘服务商 | 你自己 |
| 适合谁 | 不想折腾、想开箱即用 | 已有网盘、不想再开服务器 | 有域名、愿意自己动手，或想完全掌控数据 |

三条路都支持多设备同步、笔记图片一起走。**端到端加密跟着账号空间走**：账号开启加密后，无论数据放官方服务器还是你自己的网盘，上传的都是密文；不登录账号、直接把网盘当同步盘时则是明文（数据只在你自己的网盘里）。加密 0.19.22 起支持、0.19.32 起默认开启。

### 为什么官方同步要收费

朝暮Todo 是一个个人开发者在做，没有公司、没有投资、也没有广告收入。云同步不是「点一下开关」：它需要一台一直在线的服务器（Cloudflare Workers）、一个数据库（D1）、一个图片存储（R2），还要处理账号、邮箱验证码、数据清理和故障。这些每个月都会产生真实账单，靠「为爱发电」撑不住长期在线，所以官方实例按订阅收费——价格明码标出来，不玩先免费后涨价那一套。

收费的边界很清楚：

- **月付 ¥5 / 年付 ¥50**（默认档位；实际价格以 App 里「设置 → 云同步 → 开通专业版」显示为准，服务端可以调价，调价不用更新 App）
- 也支持**兑换码**：7 天、30 天，或永久；朋友送的码在同一个页面兑换
- **新注册账号不赠送时长**：注册只用邮箱验证码，注册完账号是「未开通」，开通后才能上传。记待办、专注、统计完全不受影响
- 到期后有 **7 天宽限期**：还能把云端数据拉下来，只是不能再上传新的改动
- 到期后**数据不会被扣住**：随时可以下载、导出 JSON，本机数据一直都在；续费后没上传的改动会自动补上
- 自己部署服务端的人**看不到订阅入口，也不受任何限制**——代码里不配订阅开关就完全不拦

### 不想付费：自己搭一个

同步服务端是一个独立的 Cloudflare Worker，代码就在 [`worker/`](worker/) 里，不含任何私有配置，可以部署到你自己的 Cloudflare 账号：

```bash
cd worker
cp wrangler.example.toml wrangler.toml   # 填自己的域名和 D1 id，这个文件不会入库
npm install
npx wrangler d1 create qingdan-sync
npm run db:init
npx wrangler deploy
```

装好 App 后在「设置 → 云同步 → 连接设置」里填你自己的 `https://` 地址即可。详细步骤、迁移和邮件配置见 [`worker/README.md`](worker/README.md)。

> 说实话，自建有两个硬门槛：**需要一个域名**（`*.workers.dev` 在国内经常连不上，必须绑自己的域名），**需要会一点命令行**。所以它是给愿意动手的人准备的；不想折腾，就订阅官方服务器，省下的时间也是成本。

官网的 [云同步与收费](https://ykp957.xyz/sync.html) 页把这两条路、价格和到期规则写在一起，可以发给不想看仓库的人。

## 界面

> 真机截图：手机端是 Android（Pixel 8，1080×2400），桌面端是 Windows。

<p align="center">
  <img src="docs/screenshots/android-home.png" width="236">
  <img src="docs/screenshots/android-quick-add.png" width="236">
  <img src="docs/screenshots/android-note-sheet.png" width="236">
</p>

<p align="center">
  <sub><b>首页</b>　一周日期条与当天任务　·　<b>新建</b>　标题、备注、日期一次填完　·　<b>笔记入口</b>　备注下面的「笔记」</sub>
</p>

<p align="center">
  <img src="docs/screenshots/android-note-view.png" width="236">
  <img src="docs/screenshots/android-note-edit.png" width="236">
  <img src="docs/screenshots/android-calendar.png" width="236">
</p>

<p align="center">
  <sub><b>笔记 · 阅读</b>　Markdown 渲染成可读的一页　·　<b>笔记 · 编辑</b>　源码模式加工具栏　·　<b>日历</b>　农历、节气、节假日</sub>
</p>

<p align="center">
  <img src="docs/screenshots/android-focus.png" width="236">
  <img src="docs/screenshots/android-stats.png" width="236">
  <img src="docs/screenshots/android-data-view.png" width="236">
</p>

<p align="center">
  <sub><b>专注</b>　番茄钟与到点提醒　·　<b>统计</b>　按周回顾　·　<b>数据视图</b>　写周报月报的清单</sub>
</p>

<p align="center">
  <img src="docs/screenshots/android-catch-up.png" width="236">
  <img src="docs/screenshots/android-sync.png" width="236">
  <img src="docs/screenshots/android-dark.png" width="236">
</p>

<p align="center">
  <sub><b>跨天遗留提醒</b>　昨天没做完的一键移到今天　·　<b>云同步（可选）</b>　登录账号，手机电脑共用一份，笔记图片一起走　·　<b>深色模式</b>　跟随系统</sub>
</p>

<p align="center">
  <img src="docs/screenshots/windows-home.png" width="820"><br>
  <sub><b>桌面端（Windows）</b>　宽度 ≥ 900 自动切成「左侧导航栏 + 右侧内容」，和手机端是同一套页面代码</sub>
</p>


## 功能

### 待办

- **日期条**：首页顶部一周 7 天，左右滑动翻周、点哪天看哪天；滑到别的周后左下角浮出「今天」钮，一键回到今天
- **收件箱**：没排日期的任务收在首页右上角，不占列表视线
- **全部待办**：一屏按日期分组看完所有未完成的事
- **边填边存**：右下角「+」打开完整表单——标题、备注、日期、重复、优先级边填边自动保存，写一半直接关掉也不会丢；底部只留一个「完成」负责关面板。打开面板不会自动弹输入法
- **勾选动画**：勾完不是瞬间消失，而是先下沉再淡出，可撤销恢复
- **回收站**：删掉的待办先进回收站，可逐条恢复或一次清空；删除后底部浮出「撤销」，4 秒后自己收掉
- **排序**：时间 / 优先级 / 自定义三种方式，自定义下可长按拖拽（手机）或拖手柄（桌面），顺序写入数据库
- **重复任务**：每天 / 工作日 / 每周指定几天 / 每月几号，完成时按规则生成下一次
- **优先级**：卡片左侧竖线按档位着色；已完成的任务是软删除，可恢复
- **批量移动**：多选日期（可跨月，支持整月 / 本周 / 有待办），按未完成 / 已完成筛选后一次性挪到指定日期
- **跨天遗留提醒**：新的一天第一次打开首页会问「昨天有 N 条待办尚未完成」，可一键全移或逐条勾选，每天只问一次

### 笔记

备注是一条纯文本小框，写不下的时候点「笔记」进独立页面。笔记就是一份 Markdown 文档：

- **入口**：点开待办，备注下面多一行「笔记」，旁边标着图片数和待勾数；写过笔记的卡片右下角带一个小文档图标，列表里一眼能看出来
- **Markdown**：标题、粗体 / 斜体 / 删除线、有序 / 无序列表、勾选清单、表格、引用、代码块、链接、图片都认，渲染按 App 自己的字号和行高层次来
- **先读后改**：进去默认是阅读态，点右上角铅笔才进编辑态；编辑时停手 900ms 自动存一次，返回时再补一次，不用手动点保存
- **插图**：选一张照片或直接拍一张，自动压到长边 1600px、JPEG 质量 85 再落盘，存在私有目录 `attachments/` 下，点图片全屏看大图
- **列表预览**：卡片上只显示笔记开头一小段纯文本（图片折成 `[图片]`），不打开也知道写了什么
- **带走这篇笔记**：右上角「导出」可以复制 Markdown、另存 `.md`，或直接在 App 里排成 A4 的 PDF（标题、清单、表格、代码块、图片都按原样排版，图片一起嵌进去），文件名是「标题-日期」
- **备份**：导出的 `.json` 带笔记正文；图片会自动备份到「文档/朝暮Todo/attachments」，恢复时一起回来
- **图片云同步**：开启云同步后，图片会传到云端，换设备或重装后打开旧笔记能逐张取回；正文先显示、图片后补，不阻塞阅读

### 日程与日历

- **月视图**：每个格子「日期 + 农历 + 任务摘要」，左右滑动翻月；点月份跳到任意年月，月历还能收成一行「周条」，点开某天就在下方直接处理
- **两维筛选**：内容范围（全部 / 待办 / 日程）与优先级（不限 / 低 / 中 / 高）各自独立；点「全部」或「不限优先级」都能一键回到全部待办，优先级只管待办、不连带隐藏系统日程
- **农历与节气**：初一显示月份名、闰月标「闰」；节气当天用主色强调（离线查表，不联网）
- **法定节假日**：内置 2025–2026 年国务院安排，放假标「休」、调休上班标「班」
- **本月概览**：有安排的天数、放假/调休天数、节日、最忙的一天、下一个有安排
- **系统日历叠加**：只读读取手机日历日程（色条 + 日期小圆点），点开看完整时间、所属日历、地点、备注；跨天日程次日标「续」

### 专注

- **番茄钟**：25 分钟专注 / 5 分钟休息，圆环进度、暂停继续、跳过，时长可改
- **关联待办**：轻触选择专注事件，完成后自动记到对应任务上
- **到点提醒**：开始专注时把结束时刻预定进系统闹钟，切后台、锁屏也会响
- **专注统计**：今日番茄个数与累计专注分钟，随数据库实时刷新

### 统计与数据视图

- **按周统计**：每天完成几条、日均多少、哪几天没落下，柱子高低比数字更直观
- **数据视图**：按日期（今天 / 本周 / 本月 / 全部 / 自选）生成 Markdown 清单，可复制或另存 `.md`

### 云同步（可选）

「设置 → 云同步」默认是空的，不登录什么都不发生；要用多设备时：

- **一个账号一份数据**：注册一个账号对应一份同步空间，手机、电脑登录同一个账号，自动对上同一份待办，不用再手抄同步码。注册本身免费，用官方服务器时再开通专业版（见上一节）
- **用自己的网盘**：登录后「云同步」页的「数据去向」可以切到「我的网盘」，地址默认预填坚果云，填入账号密码即可；多设备共用同一份，笔记图片一起走。切换时先把现有数据完整同步一遍再整份写到新位置，原来的那份保留但不再更新。多个账号共用一个网盘会各放独立文件夹，互不干扰；网盘密码和地址只填一次，切账号不用重输（0.19.0 起，0.19.1–0.19.3 补齐多账号目录与地址预填）
- **自动同步**：改完过几秒自动推到云端；打开 App 或切回前台自动拉一次（30 秒内不重复请求），也可以手动点「立即同步」
- **扫码接手**：另一台设备已经连着的，在云同步页点「显示配对二维码」，新设备扫一下就能接手；配对码 5 分钟有效、只能用一次，二维码里不放长期凭据
- **换设备只登录**：重装 App 或换手机，登录同一个账号就能接上；不用恢复码
- **忘记密码**：绑定邮箱后用邮箱验证码重设密码；还有设备登录着的话，也能直接在「账号安全」里改密码
- **账号安全**：绑定 / 更换邮箱、改密码、退出登录、注销账号都在这里；注销会连同云端同步空间一起删除，本机任务不受影响
- **本地永远优先**：任务始终存在这台设备上，云同步只是让另一台设备也能看到同一份；没网、退出登录都不影响已经记下的内容
- **笔记图片也同步**：笔记正文里的图片会传到云端，另一台设备打开同一篇笔记时逐张取回；设置页的「笔记图片」显示还有几张没传上去，也能手动点「立即上传」
- **自己选的服务器**：App 不内置服务地址，在「连接设置」里填自己部署的（服务端代码在 [`worker/`](worker/)，可以部署到自己的 Cloudflare 账号）
- **端到端加密**：0.19.22 起支持、0.19.32 起默认开启并在后台自动完成——待办标题、备注、笔记正文、专注记录和图片先在本机加密再上传，服务端只存密文；新账号自动开，老账号下次登录自动升级，不用再手动找开关。登录只上送密码算出的验证子，密码不出设备。加密跟着账号空间走：账号开了加密，数据放官方服务器或你自己的网盘都是密文；不登录账号、直接把网盘当同步盘时则是明文。忘记密码且设备全丢时数据无法恢复
- **专业版订阅**：只有用官方服务器时才出现。账号卡显示「专业版 · 剩余 N 天」，到期前 7 天变红提醒；「开通 / 续费」里可以扫码付款，或有兑换码直接兑换。新注册不赠送时长，到期后仍能下载数据、只是不能上传。用网盘或自己部署服务端的人看不到这一块，也不受任何限制

> 图片走独立的 blob 通道（R2），任务和专注记录仍走原来的增量同步。老版本 Worker 没有图片路由时，App 会静默关闭图片同步并在设置页说明，不报错。
> 删图是延迟的：彻底删除任务或删掉正文里的引用只做登记，云端 7 天后才真删（给还没同步到的设备留下载窗口）；重新上传同一张图会撤销登记，注销账号会连同整个空间的图片一起清理。

### 数据

- **离线优先**：drift + SQLite，响应式查询，改一处界面自动刷新；数据库操作跑在独立 isolate，不阻塞 UI
- **自动备份**：数据一改就写一份 `qingdan-autosave.json` 到卸载不删的公共目录（Android 走 SAF 或 MediaStore，桌面端写「文档/朝暮Todo」）；切后台时强制补写一次
- **手动迁移**：导出 / 导入单个 `.json`，一个文件搬到新设备
- **本地明文存储**：本机数据库不加密，靠系统沙箱隔离；不想联网就完全不登录，数据不会离开设备
- **云端加密**：登录账号并开启加密后（0.19.32 起默认开启），任务、专注记录与笔记图片加密后再上传，放官方服务器或你自己的网盘都是密文；不登录账号、直接把网盘当同步盘时则是明文。退出登录或注销都能清掉云端副本

### 外观与桌面

- **Material 3**：Android 12+ 动态取色（Material You），其他平台回落品牌墨绿；三套手调配色可切换
- **深色模式**：跟随系统
- **字体**：全平台统一 Noto Sans SC（思源黑体，SIL OFL 1.1），Regular / Medium / SemiBold 三个真字重
- **响应式**：宽度 ≥ 900 自动切成「左侧导航栏 + 右侧列表」，否则底部导航
- **桌面集成**：系统托盘、关闭收进托盘、全局快捷键 <kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>Space</kbd> 呼出、开机自启
- **更新日志**：设置页按版本列出每版改了什么，升级后入口挂「新」徽章

## 平台支持

| 平台 | 状态 | 说明 |
|---|---|---|
| **Android** | ✅ 已验证 | 只出 arm64 单架构包，约 45 MB；minSdk 24 / targetSdk 36 |
| **Windows** | ✅ 已验证 | 需要 Visual Studio「使用 C++ 的桌面开发」；托盘与全局快捷键可用；安装包见 Releases |
| **iOS / macOS** | 🌱 骨架就绪 | 工程目录已生成，需在 Mac + Xcode 上构建，尚未验证 |
| **Linux** | 🌱 骨架就绪 | 工程目录已生成，需在 Linux 上构建，尚未验证 |

> 同一套 `lib/` 代码，平台差异集中在 `*_service` 与条件导入里。

## 技术栈

| 层 | 选型 | 说明 |
|---|---|---|
| UI | Flutter 3.50 + Material 3 | `material_ui` 独立包（3.47 起 Material 从 SDK 拆出） |
| 状态 | flutter_riverpod 2.x | `StreamProvider` 直接订阅数据库流 |
| 数据 | drift + sqlite3 | 类型安全 SQL，编译期检查；后台 isolate 连接 |
| 笔记 | markdown + image | GFM 解析交给 `markdown`，渲染自己写；插图解码 / 压缩在 isolate 里做 |
| 通知 | flutter_local_notifications + timezone | 番茄钟到点提醒 |
| 桌面 | tray_manager / window_manager / hotkey_manager / launch_at_startup | 托盘、关窗拦截、全局快捷键、自启 |
| 日历 | device_calendar | 只读系统日历（含两个 Android 端缺陷的本地修补） |
| 同步 | http + Cloudflare Workers + D1 + R2 | 任务/专注走 D1 增量（服务端 LWW 裁决）；笔记图片走 R2 blob 通道；扫码用 mobile_scanner / qr_flutter |

三个依赖用 `dependency_overrides` 指向 `third_party/` 下的修补副本，原因写在 `pubspec.yaml` 的注释里：`window_manager` 的 Web 编译问题、`device_calendar` 的权限与 NULL 列崩溃、`file_picker` 在 AGP 9+ 下的 Kotlin 插件问题。上游修好后删掉 override 即可。

## 快速开始

环境：Flutter 3.50+ / Dart 3.6+，Android 构建需要 JDK 21 + Android SDK。

```bash
flutter pub get

flutter run -d windows    # 桌面调试
flutter run               # 连上手机/模拟器后调试 Android
flutter devices           # 查看可用设备
```

国内网络建议先设镜像，否则 `pub get` 容易卡住：

```powershell
$env:PUB_HOSTED_URL="https://pub.flutter-io.cn"
$env:FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
```

### 构建

```bash
flutter build apk --release       # Android，arm64 单架构，约 45 MB
flutter build windows --release   # Windows
```

本机有封装脚本，构建完会自动改名成「朝暮Todo.apk」：

```powershell
powershell -ExecutionPolicy Bypass -File tool/build_apk.ps1
```

Windows 安装包用同一套流程：先 `flutter build windows --release`，再用 Inno Setup
打包成 `dist/zhaomu-todo-<版本>-windows-setup.exe`（需要先装 Inno Setup 6）：

```powershell
powershell -ExecutionPolicy Bypass -File tool/build_windows_installer.ps1
```

> Android 只出 arm64 单架构：`android/app/build.gradle.kts` 的 `packaging.jniLibs.excludes`
> 在打包阶段排掉 `armeabi-v7a` / `x86` / `x86_64`，包体从 79 MB 降到 45 MB。
> 代价是 x86_64 模拟器装不上，只能装 arm64 真机。

### 云同步服务端（可选）

不想用现成服务、想自己部署的，代码在 [`worker/`](worker/)，是一个 Cloudflare Worker + D1：

```bash
cd worker
cp wrangler.example.toml wrangler.toml   # 填自己的域名和 D1 id，这个文件不会入库
npm install
npx wrangler d1 create qingdan-sync
npm run db:init                          # 全新库；已部署过的用 npm run db:migrate
npx wrangler deploy
```

部署和接口细节见 [`worker/README.md`](worker/README.md)。编译好的 App 里不内置任何地址，装好后在「设置 → 云同步 → 连接设置」里填你自己的 `https://` 地址即可。

### 验证

```bash
flutter analyze   # No issues found
flutter test      # 全部通过
```

改了 `lib/data/database.dart` 的表结构要重新生成 drift 代码（并加 `schemaVersion` 迁移）：

```bash
dart run build_runner build
```

## 目录结构

```
lib/
├── main.dart                     入口，挂载 ProviderScope
├── app.dart                      MaterialApp 与主题
├── core/
│   ├── changelog.dart            版本号、更新日志数据与已读状态
│   ├── catch_up.dart             跨天遗留提醒的规则与偏好
│   ├── day.dart                  自然日工具（今天/明天/逾期判定）
│   ├── note_text.dart            Markdown 压成列表预览用的纯文本
│   ├── recurrence_rule.dart      重复规则解析与下次日期（纯函数）
│   ├── task_sort.dart            三种排序方式与拖动后的 rank 写回
│   ├── bulk_move.dart            批量移动的选日 / 筛选规则
│   ├── lunar_calendar.dart       农历与二十四节气（离线查表）
│   ├── holidays.dart             法定节假日与调休（2025–2026）
│   ├── notification_service.dart 到点提醒（zonedSchedule）
│   ├── desktop_shell.dart        托盘、全局快捷键、开机自启
│   └── theme*.dart               配色、主题预设与主题控制器
├── data/
│   ├── database.dart             drift 表定义（含同步用的 updatedAt / 墓碑字段）
│   ├── task_repository.dart      任务读写收口
│   ├── focus_repository.dart     专注记录写入与今日汇总
│   ├── note_attachments.dart     笔记插图落盘、压缩与回收
│   ├── backup_service.dart       导出 / 导入单个 .json
│   ├── backup_history.dart       备份记录
│   ├── auto_backup.dart          数据一改就自动写公共目录
│   ├── public_backup_exporter.dart  写「文档/朝暮Todo」（卸载不丢）
│   ├── device_calendar_service.dart 系统日历只读读取
│   ├── markdown_renderer.dart    数据视图的 Markdown 渲染（纯函数）
│   ├── attachment_blob_client.dart  图片上传 / 下载 / 能力探测（字节通道，不复用同步客户端）
│   ├── attachment_sync.dart      图片上传队列、按需下载与统计
│   ├── sync_client.dart          同步 / 账号接口的 HTTP 客户端
│   ├── sync_codec.dart           增量与变更的编解码
│   ├── sync_controller.dart      自动推送、回前台拉取的节奏控制
│   ├── sync_pair.dart            配对二维码的载荷编解码
│   ├── sync_service.dart         同步编排（推本地变更、拉云端增量）
│   └── sync_store.dart           服务地址、令牌、账号信息的本地存储
└── features/
    ├── tasks/                    首页、收件箱、全部待办、日期条、任务卡片、面板与笔记页
    ├── calendar/                 月视图、当日安排、日程详情
    ├── focus/                    番茄钟界面、纯逻辑状态机、控制器
    ├── stats/                    按周的完成统计
    └── settings/                 设置、云同步、账号安全、回收站、数据视图、更新日志
```

测试分两类：`test/` 下是行为测试（重复规则、番茄钟状态机、排序、热力图、笔记渲染与自动保存、同步与账号等），`test/preview/` 是离屏渲染脚本，把页面画成 PNG 存进 `goldens/`。README 顶部的动图由 Remotion 拍的宣传片压出来，压片命令见 [`docs/video/README.md`](docs/video/README.md)。

## 数据存在哪

| 平台 | 数据库路径 |
|---|---|
| Android | `/data/data/cn.lighttodo.todo/app_flutter/qingdan.sqlite` |
| iOS | 沙盒内 `Documents/qingdan.sqlite` |
| Windows / macOS / Linux | 用户「文档」目录下的 `qingdan.sqlite` |

笔记插图的原始文件存在应用私有目录的 `attachments/` 下（Android 是 `.../app_flutter/attachments/`），文件名是 uuid，正文里只写相对路径。

**卸载 App 会连数据库一起删掉**，所以数据安全靠两层：

1. **自动备份到公共目录（主保险）**：数据一改就写 `qingdan-autosave.json` 到卸载不会删的位置。Android 优先走 SAF 目录授权，未授权时用 `MediaStore.Files` 兜底；桌面端写用户「文档/朝暮Todo」。
2. **系统「保留数据」询问（补保险）**：`AndroidManifest.xml` 声明了 `android:hasFragileUserData="true"`，Android 10+ 卸载时系统会问是否保留应用数据。部分国产 ROM 不弹这个框，所以只能当补充。

> Android 11+ 卸载时会把公共文件的归属包名清成 NULL，重装后新安装被 MediaStore 挡在外面。
> 所以重装后第一次打开会提示「授权目录并恢复」，授权一次即可读回备份。

用官方服务器同步时，云端会额外存一份「已推送过的记录 + 变更流」，用来给其他设备拉增量；笔记图片存在 R2 对象存储里（key 是 `s/<space_id>/<attachment_id>.jpg`）。注销账号会把这些一起删掉：账号和记录立即删除，云端图片在同一个事务里登记、由每日任务清理，通常 24 小时内清完。服务端只存令牌的 SHA-256，不存明文同步码；待办、专注记录、笔记正文和图片默认端到端加密（0.19.22 起支持、0.19.32 起默认开启），服务端只存密文，管理员也看不到内容。用网盘或自己搭的服务端时，数据只在你指定的存储里，不经官方服务器。

## 更新日志约定

App 里「设置 → 更新日志」读的是 `lib/core/changelog.dart` 的 `kChangelog`。

对用户可见的改动必须补一条记录，并同步 `kAppVersion`、`kAppBuild` 和 `pubspec.yaml` 的 `version`——`test/changelog_test.dart` 会校验这几处一致，漏改直接测试失败。纯内部重构不用发版本。

## 路线图

- [x] 番茄钟（计时、专注统计、到点提醒）
- [x] 重复任务、批量移动、拖拽排序、跨天遗留提醒
- [x] 农历、节气、法定节假日、系统日历只读叠加
- [x] 自动备份与 `.json` 迁移
- [x] 每条待办的 Markdown 笔记（格式、插图、自动保存）
- [x] 回收站与删除撤销
- [x] 账号 + 云同步：注册 / 登录、扫码配对、邮箱找回密码、账号注销（0.16.4 起）
- [x] 笔记插图同步到云端：R2 blob 通道、按需下载、延迟删除（0.17.0）
- [x] 用自己的网盘同步：WebDAV、多账号独立目录、地址预填与自动上传（0.19.0 起）
- [x] 账号空间端到端加密：0.19.22 起支持、0.19.32 起默认开启；登录密码不出设备
- [x] 日历月历周条、年月跳转与内容 / 优先级两维独立筛选（0.19.x）
- [ ] 一个账号多份空间（工作 / 生活分开）
- [ ] 归档
- [ ] iOS / macOS / Linux 实际构建验证

## 许可

本项目以 **GNU General Public License v3.0** 发布，完整条款见 [LICENSE](LICENSE)。

简单说：你可以自由地使用、修改、分发这份代码，甚至商用；但如果**分发修改后的版本（包括编译好的 App）**，就必须同样以 GPL-3.0 开放源代码，并保留原作者的版权声明。

第三方资源单独授权，不受本项目许可证影响：

| 资源 | 许可证 |
|---|---|
| 字体 Noto Sans SC | SIL Open Font License 1.1 |
| Flutter / drift / riverpod 等依赖 | 各自原许可证（BSD-3 / MIT / Apache-2.0），均与 GPL-3.0 兼容 |
| `third_party/` 下的修补副本 | 沿用上游许可证（MIT / BSD-3） |
