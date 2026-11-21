# 朝暮Todo（todo）

一款 Flutter 写的跨平台待办事项应用，形态参考 [Todo清单](https://todo.evestudio.cn/)：
手机随手记、电脑上看板，本地优先、离线可用。

当前是 **MVP 版本（单机）**：没有账号，也没有云同步，数据全部存在本机 SQLite 里。

---

## 已实现

- **日期条**：首页顶部一周 7 天，左右滑动翻周、点哪天看哪天，不再局限于「今天/明天」；滑到别的周后左下角浮出「今天」圆钮，一键回到今天
- **日程概览**：月视图网格，左右滑动翻月，每个格子「日期 + 农历 + 任务摘要」，点一下跳回首页那天
- **农历与节气**：格子里的日期下方显示农历（初一显示月份名、闰月标「闰」），节气当天显示节气名并用主色强调
- **法定节假日**：放假日角标「休」（红）、调休上班日角标「班」（蓝灰），数据离线内置 2025–2026 年国务院安排
- **本月概览**：有安排的天数、放假/调休天数、节日、最忙的一天、今天之后待完成、下一个有安排
- **系统日历**：只读叠加手机日历里的日程（格子内左侧色条 + 日期行小圆点），桌面端没有系统日历 API，自动跳过
- **收件箱**：没排日期的任务收在首页右上角，不占列表视线
- **全部待办**：一屏按日期分组看完所有未完成的事，组间留白，不挤成表格
- **跨零点**：应用挂着过夜，「今天」自动滚动到新的一天
- **跨天遗留提醒**：新的一天第一次打开首页，会问一句「昨天有 N 条待办尚未完成」——可一键全部移到今天，也可逐条勾选；每天只问一次，设置里能关掉
- **批量移动**：首页 / 日历页顶栏的「批量移动」里多选日期（可跨月，支持整月 / 本周 / 有待办），按未完成 / 已完成筛选后一次性挪到指定日期
- **重复任务**：每天 / 工作日 / 每周指定几天 / 每月几号，完成时按规则自动生成下一次
- **统计报表**：近 7 天专注时长柱状图 + 完成数，全部从本地库聚合，不联网
- **桌面集成**（Windows/macOS/Linux）：系统托盘、关闭收进托盘、全局快捷键 `Ctrl+Shift+Space` 呼出、开机自启
- **番茄钟**：25 分钟专注 / 5 分钟休息，圆环进度、暂停继续、跳过，完成一轮自动入库
- **到点提醒**：开始专注时就把结束时刻预定进系统闹钟，切后台、锁屏也会响（需通知权限）
- **专注统计**：今日番茄个数与累计专注分钟，随数据库实时刷新
- **任务管理**：右下角圆形「+」打开快速添加面板（标题 + 今天 / 明天 / 收件箱 / 自定义日期，回车即建），编辑（标题 / 备注 / 日期 / 优先级）、勾选完成、软删除
- **拖拽排序**：手机长按拖拽，桌面右侧有拖拽手柄；顺序写入数据库并持久化
- **响应式布局**：宽度 ≥ 900 时自动切成「左侧导航栏 + 右侧列表」，否则用底部导航切换
- **更新日志**：设置页里按版本列出每版改了什么；升级后入口挂「新」徽章，打开即已读
- **深色模式**：跟随系统
- **数据持久化**：drift（SQLite）响应式查询，改一处、界面自动刷新
- **数据视图**：设置里按日期查看任务与专注的可读清单（Markdown），今天 / 本周 / 本月 / 全部或自选范围，可复制或另存为 `.md`
- **备份与迁移**：导出 / 导入只处理单个 `.json` —— 一个文件就能把数据搬到新设备或重装后的空库

## 验证结果（本机构建于 2026-11-16）

| 检查项 | 结果 |
|---|---|
| `flutter analyze` | No issues found |
| `flutter test` | 12 个用例全部通过（含番茄钟状态机 7 例） |
| `flutter build apk --debug` | 成功，产物 159 MB |
| APK 元数据 | 包名 `cn.lighttodo.todo`，应用名「朝暮Todo」，minSdk 24，targetSdk 36 |

> 本机 Android 模拟器起不来（提示需要 WHPX 虚拟化支持），所以没有截图；
> 装到真机或开启 Hyper-V 平台的机器上即可运行。

## 界面预览

在 Android 17（API 37，x86_64）模拟器上实拍：

| 首页（日期条） | 日程概览 | 统计 |
|---|---|---|
| ![首页](docs/screenshots/11-home.png) | ![日程概览](docs/screenshots/12-calendar.png) | ![统计](docs/screenshots/14-stats.png) |

跨天遗留提醒（同一台模拟器实拍，为演示先往库里放了几条「昨天」的待办）：

| 首页的提醒卡片 | 逐条勾选要移到今天 |
|---|---|
| ![遗留提醒](docs/screenshots/32-catch-up-prompt.png) | ![勾选移到今天](docs/screenshots/33-catch-up-picker.png) |

Windows 桌面版（宽度 ≥ 900 时自动切成左侧导航栏，同一套页面代码）：

![Windows 桌面版](docs/screenshots/10-windows.png)

## 应用图标

品牌墨绿底 + 一圈「晨昏环」+ 白色圆头对勾。

- 底色是主题色墨绿 `#1F6F5C` 向深绿黑（`#081C16`）压下去的一层斜向渐变，
  和 App 界面同一色系——早先试过偏蓝的夜色 `#0F1D21`，摆进墨绿界面里像块外来冷色方块
- 环的颜色从右上的晨光橙，经奶油高光过渡到左侧的薄荷青；环是「一天」，勾是「完成」
- 所有笔画宽度 ≥ 图标宽度的 5%，缩到桌面 48px 仍能认出
- 环和勾一起放在 Android 自适应图标的前景层，系统做视觉差时两者不会分离
  （`adaptive_icon_foreground_inset: 0`，让 63% 的外环正好落在 66% 安全区内）
- 源图：`assets/icon/app_icon.png`（1024×1024），由 `tool/gen_icon.py` 用 Pillow 生成
- 生成配置：`flutter_launcher_icons.yaml`
- 改完图标重新铺开：

```powershell
python tool/gen_icon.py            # 重新画源图
dart run flutter_launcher_icons    # 生成各平台尺寸
```

> 国内网络下 `dart run` 会现去拉依赖，先设 `PUB_HOSTED_URL=https://pub.flutter-io.cn`
> 和 `FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn`，否则会卡在 pub get。

它会一次性铺开 Android（含 8.0+ 自适应图标的前景/背景两层）、iOS、macOS、Web 的尺寸。
Windows 的 `.ico` 由 `tool/gen_icon.py` 直接写成多尺寸（16~256）并切了 22% 圆角，
插件的 `windows.generate` 因此关掉了——插件只出一张 256 直角图，
标题栏那枚 16px 小图标会被缩放糊掉，而且系统不会帮忙裁圆角。
`web/favicon.png` 同样不由插件更新，改图标时记得一起重画。

应用里还有两处会显示图标，换图时别漏：

- 侧边栏 32px logo：`assets/icon/app_logo.png`，是同一套元素的「加粗版」（环占 76%、环宽 10%）。
  直接拿 1024 主图缩到 32px，环会细到看不见。
- 系统托盘：`assets/icon/app_icon.ico`

设计过程留档在 `design/icon_candidates/`：6 个候选方案、总览图、
模拟各 Android 启动器裁切形状的 `adaptive_preview.png`、以及 32px logo 的对比图。

## 数据存在哪

| 平台 | 文件路径 |
|---|---|
| Android | `/data/data/cn.lighttodo.todo/app_flutter/qingdan.sqlite` |
| iOS | 应用沙盒内 `Documents/qingdan.sqlite` |
| macOS / Linux / Windows | 用户「文档」目录下的 `qingdan.sqlite` |

**卸载 App 会连数据库一起删掉**，所以数据安全靠两层：

1. **自动备份到公共目录（主保险）**：数据一改就自动写一份 `qingdan-autosave.json` 到
   卸载不会删的位置 —— Android 是 `文档/朝暮Todo/`，桌面端是用户「文档」下的
   `朝暮Todo/`，iOS 是沙盒 `Documents/朝暮Todo/`（配合 Info.plist 的文件共享，
   能在「文件」App 里拷到 iCloud 云盘）。切到后台时还会强制补写一次，保证卸载前
   最后一次改动也在里面。

   Android 上有两条写入通道，**优先用第一条**：

   - **SAF 目录授权**：用户在设置页（或重装后的恢复弹窗里）把「文档」授权给 App 一次，
     App 就能用 `DocumentsContract` 直接管理整个「朝暮Todo」文件夹 —— 覆盖同名文件、
     删掉系统改名出来的 `qingdan-autosave (1).json`，目录里永远只留一份。
   - **`MediaStore.Files`（未授权时的兜底）**：不需要任何权限，但受系统限制，
     卸载重装后归属登记会被清空，新安装既读不回、也删不掉旧文件，会越堆越多。

   **重装后怎么找回**：Android 11+ 在卸载时会把公共文件里登记的归属包名清成 NULL，
   重装后的新安装（uid 也变了）被 MediaStore 挡在外面 —— 这是系统安全模型，App 绕不过去。
   所以重装后第一次打开会提示「**授权目录并恢复**」，把「文档」授权一次后即可读回备份，
   并且从此走上 SAF 通道，不会再堆积文件。Android 10 及以下、桌面端不受这个限制，
   可以直接自动读回并询问是否恢复。

   写入 MediaStore 时**不能用** `MediaStore.Downloads`：那个集合强制顶层目录是
   `Download/`，写 `Documents/...` 会被系统拒绝，表现为备份永远失败、卸载后数据全丢。

   实现见 [`lib/data/auto_backup.dart`](lib/data/auto_backup.dart) 与
   [`lib/data/public_backup_exporter.dart`](lib/data/public_backup_exporter.dart)。
   设置页有「自动备份」开关（默认开）、「上次备份距今多久」和「备份目录」授权状态。

   手动备份与迁移只走一个 `.json`（[`lib/data/backup_service.dart`](lib/data/backup_service.dart)）：
   导出只产出 json，导入也只认 json。给人看的 Markdown 是独立的「数据视图」
   （[`lib/features/settings/data_view_page.dart`](lib/features/settings/data_view_page.dart)），
   按日期生成，不参与备份，也不会被当成恢复数据源。
2. **系统级的「保留数据」询问（补保险）**：[`AndroidManifest.xml`](android/app/src/main/AndroidManifest.xml)
   声明了 `android:hasFragileUserData="true"`，Android 10+ 卸载时系统会询问是否保留
   应用数据。实测部分国产 ROM（如 vivo）不弹这个框，所以它只能当补充，
   不能当唯一保障。

- 引擎是 SQLite，原生库由 `sqlite3_flutter_libs` 提供；ORM 是 drift，表定义在
  [`lib/data/database.dart`](lib/data/database.dart)，结构快照在 `drift_schemas/`。
- 数据库操作跑在独立 isolate（`NativeDatabase.createBackgroundConnection`），不阻塞 UI。
- 明文存储、不加密，靠系统沙箱隔离；release 包没有申请 INTERNET 权限，数据不会离开设备。
- 当前 `driftDatabase(name: 'qingdan')` 用的是 `getApplicationDocumentsDirectory`，
  桌面端会落在「文档」根目录；更规范的做法是换成 `getApplicationSupportDirectory`
  （见 `DriftNativeOptions.databaseDirectory`），换目录时需要做一次旧文件迁移。

## 字体与图标

**字体：全平台统一 Noto Sans SC（思源黑体，SIL OFL 1.1，免费商用）**

- 字族在 [`core/theme.dart`](lib/core/theme.dart) 的 `kAppFontFamily` 里固定为 `NotoSansSC`，
  桌面端和手机端看到的是同一套字
- 选择依据是逐字比对：把第三方待办 App 的截图和候选字族放在一起放大看，
  「跟」的足字旁、「统」的绞丝旁、「面」的内部结构和思源黑体完全一致；
  它的字面更宽、横画平直，比 MiSans 的瘦长字形更接近「印刷体」
- 用的是 `Regular / Medium / SemiBold` 三个字重，都是真字体，不是引擎合成粗体
- 字体文件从 `NotoSansSC-VF.ttf`（可变字体，Windows 自带）按 wght 轴实例化成三个静态字重，
  再子集化到 7.2 MB/个；缺字（✓ ★ → 等）由系统字体逐字回退，不会出现豆腐块
- 许可：SIL Open Font License 1.1，可随应用分发；设置页「关于 → 字体」已注明

重新子集化（先实例化，再裁字集）：

```powershell
python -c "from fontTools.ttLib import TTFont; from fontTools.varLib.instancer import instantiateVariableFont; f=TTFont(r'C:\Windows\Fonts\NotoSansSC-VF.ttf'); instantiateVariableFont(f,{'wght':400},updateFontNames=False).save(r'%TEMP%\NotoSC-Regular.ttf')"
python -m fontTools.subset %TEMP%\NotoSC-Regular.ttf ^
  --unicodes="U+0020-007E,U+00A0-00FF,U+2000-206F,U+3000-303F,U+4E00-9FFF,U+FF00-FFEF" ^
  --output-file=assets/fonts/NotoSansSC-Regular.ttf --no-hinting
```

**图标：晨昏环 + 勾**

- 深夜底色上一圈斜向渐变的环：右上晨光橙 → 奶油高光 → 左侧青绿夜色
- 含义：环是「一天」，勾是「完成」，合起来就是「今天的事做完了」
- 元素收敛到一个环 + 一个勾，没有文字，缩到 48px 仍然清楚
- 源图由 `tool/gen_icon.py` 用 Pillow 画，`dart run flutter_launcher_icons` 铺开五个平台

## 设计原则

视觉上参考了 Things 3、Todoist、滴答清单、Microsoft To Do 这几家的通行做法，
按 Material 3 规范落到这几条（都写在 [`core/theme.dart`](lib/core/theme.dart) 里）：

1. **动态取色（Material You）**：Android 12+ 用壁纸取色，其他平台回落到品牌绿。
   桌面端必须禁用——`dynamic_color` 在 Windows 上会拿系统强调色（通常是蓝色）把品牌色冲掉。
2. **靠色差分层次，不靠阴影**：背景浅灰绿 `#F5F7F6`，卡片纯白，
   卡片只用 1px 极淡描边兜边，不用 shadow——投影一多就显脏。
3. **强调色只给可交互元素**：品牌绿只出现在选中态、主按钮、进度环上，
   不做大面积铺色。
4. **字号拉开三级**：大标题 30（字重 700、字距 -0.8）/ 正文 16（行高 1.45）/ 次要 11–12。
5. **圆角分两档**：卡片 14、输入类与按钮 28（胶囊），中间值一律不用。

已完成的条目整块降饱和度 + 删除线，配色用 220ms 缓动过渡；
新建任务收进右下角的圆形悬浮按钮，列表版面留给内容，要记东西再点开。

## 技术栈

| 层 | 选型 | 说明 |
|---|---|---|
| UI | Flutter 3.50 + Material 3 | 一套代码覆盖 Android / iOS / Windows / macOS / Linux / Web |
| 状态 | flutter_riverpod 2.x | `StreamProvider` 直接订阅数据库流 |
| 数据 | drift + sqlite3 | 类型安全 SQL，编译期检查 |
| 模型 | 纯 Dart 类（drift 生成） | 无 JSON 序列化负担 |

> 注意：Flutter 3.47 起 `package:flutter/material.dart` 已废弃，
> Material 组件拆到了独立的 `material_ui` 包，本项目已按新方式引入。

## 目录结构

```
lib/
├── main.dart                     入口，挂载 ProviderScope
├── app.dart                      MaterialApp 与主题
├── core/
│   ├── changelog.dart            版本号、更新日志数据与已读状态
│   ├── catch_up.dart             跨天遗留提醒的规则与偏好
│   ├── day.dart                  自然日工具（今天/明天/逾期判定）
│   ├── recurrence_rule.dart      重复规则解析与下次日期（纯函数）
│   ├── lunar_calendar.dart       农历与二十四节气（离线查表，`tool/gen_lunar.py` 生成）
│   ├── holidays.dart             法定节假日与调休（2025–2026 年国务院安排）
│   └── theme.dart                配色、优先级颜色
├── data/
│   ├── database.dart             drift 表定义（含同步预留字段）
│   ├── database.g.dart           build_runner 生成
│   ├── task_repository.dart      任务读写收口
│   ├── focus_repository.dart     专注记录写入与今日汇总
│   ├── backup_service.dart       导出 / 导入单个 .json（数据迁移）
│   ├── auto_backup.dart          数据一改就自动写公共目录
│   ├── public_backup_exporter.dart  写「文档/朝暮Todo」（卸载不丢）
│   └── markdown_renderer.dart    数据视图的 Markdown 渲染（纯函数，可按日期筛选）
└── features/
    ├── focus/
    │   ├── focus_page.dart       番茄钟界面（圆环 + 控制 + 统计）
    │   ├── pomodoro_engine.dart  纯逻辑状态机，不碰时钟，可直接单测
    │   ├── pomodoro_controller.dart  接真实时钟、写库、发提醒
    │   └── focus_providers.dart
    ├── tasks/
    │   ├── home_shell.dart       窄屏/宽屏两套外壳，4 个入口
    │   ├── day_page.dart         首页：日期条 + 当天任务
    │   ├── date_strip.dart       顶部一周日期条
    │   ├── inbox_page.dart       收件箱（无日期任务）
    │   ├── task_providers.dart   riverpod 数据源
    │   └── widgets/              任务卡片、快速添加、编辑面板、列表、跨天遗留提醒
    ├── calendar/
    │   └── calendar_page.dart    日程概览月视图
    └── settings/
        ├── settings_page.dart    设置页（备份、数据视图入口、外观）
        ├── data_view_page.dart   数据视图：按日期看 Markdown 清单
        ├── changelog_page.dart   更新日志
        └── widgets/markdown_view.dart  轻量 Markdown 预览渲染
```

## 运行

环境已在本机配置好（Flutter 3.50.0 / JDK 21 / Android SDK）。

```powershell
cd D:\android_studio\project\TODO\todo
flutter run -d windows      # 桌面调试（需要 Visual Studio C++ 工具链）
flutter run                 # 连上手机/模拟器后调试 Android
flutter devices             # 查看可用设备
```

### 构建

```powershell
flutter build apk --release          # Android（只出 arm64 单架构包，约 36 MB）
flutter build windows --release      # Windows（需安装 VS「使用 C++ 的桌面开发」）
flutter build macos --release        # 只能在 macOS 上执行
flutter build ios --release          # 只能在 macOS + Xcode 上执行
flutter build linux --release        # 只能在 Linux 上执行
flutter build web --release          # 产物在 build/web
```

产物位置：`build\app\outputs\flutter-apk\app-release.apk`

> **Android 只出 arm64 单架构包。** `android\app\build.gradle.kts` 的
> `packaging.jniLibs.excludes` 会在打包阶段排掉 `armeabi-v7a` / `x86` / `x86_64`，
> 所以直接跑上面的命令即可（不用额外加 `--target-platform`），包体从全架构的
> 79 MB 降到 36 MB。代价是 x86_64 模拟器上装不了，只能装 arm64 真机。

### 改了数据库表结构之后

drift 的 `.g.dart` 是生成代码，改完 `lib/data/database.dart` 必须重新生成：

```powershell
dart run build_runner build
```

改表结构同时要加 `schemaVersion` 迁移，否则老用户升级会崩（MVP 阶段可直接卸载重装）。

## 跨平台相关的坑（本机已踩过）

1. **国内镜像**：`PUB_HOSTED_URL=https://pub.flutter-io.cn`、
   `FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn`，否则 `pub get` 会卡。
2. **Gradle 发行包**：`services.gradle.org` 国内基本下不动，已把
   `android/gradle/wrapper/gradle-wrapper.properties` 的 `distributionUrl`
   换成腾讯云镜像 `https://mirrors.cloud.tencent.com/gradle/`。
3. **JDK 版本**：Android Gradle Plugin 对 JDK 25 支持不稳，已下载
   `D:\jdk\jdk-21.0.13+9` 并执行 `flutter config --jdk-dir` 锁定。
4. **Windows 开发者模式**：Flutter 给插件建符号链接需要该权限，
   否则 `flutter pub get` 会报 "Building with plugins requires symlink support"。
5. **iOS / macOS 必须用 Mac 构建**，Windows 上无解；可用 GitHub Actions 云打包。
6. **Windows 版要开「开发者模式」**：Flutter 给插件建符号链接需要该权限，   否则 `flutter build windows` 会直接报 symlink 失败（Android 构建不受影响）。
7. **Windows 的 C++ 源文件里写中文必须存成 UTF-8 with BOM**：
   MSVC 默认按系统代码页（中文环境是 936/GBK）解析源码，
   `main.cpp` 里的 `L"朝暮Todo"` 会被读成乱码并报 `error C2001: 常量中有换行符`。
8. **flutter_local_notifications 需要 desugaring**：`android/app/build.gradle.kts` 里要开
   `isCoreLibraryDesugaringEnabled = true` 并加
   `coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")`，否则编译期直接报错。
9. **device_calendar 的 Kotlin 增量编译在本机会写坏缓存**
   （`Could not close incremental caches`），`kotlin.incremental=false` 后稳定。
10. **window_manager 0.7 的关闭拦截对 Windows runner 不生效**：最终是在
    `windows/runner/win32_window.cpp` 里把 `WM_CLOSE` 改成 `ShowWindow(hwnd, SW_HIDE)`，
    让关闭按钮隐藏窗口而不是销毁进程。改这个 C++ 文件同样要注意 UTF-8 BOM。
11. **tray_manager / window_manager / hotkey_manager 的 0.9/0.7/0.4 都迁到了 nativeapi**，
    旧 API 收在 `*/legacy.dart` 里。项目暂时用 legacy 兼容层，文件头加了
    `// ignore_for_file: deprecated_member_use`。

## 后续路线

- [x] 番茄钟（计时、专注统计）
- [ ] 后台通知：换成 `flutter_local_notifications` + `zonedSchedule`，锁屏/切后台也能按时响
  （当前用系统提示音 + 震动，App 在前台时有效）
- [ ] 重复任务（每天 / 每周 / 工作日）
- [ ] 账号 + 云同步：`updated_at` + 墓碑字段已预留，按「推送本地变更 → 拉取增量 → 字段级 LWW 合并」实现
- [ ] 桌面增强：托盘、开机自启、全局快捷键（`tray_manager` / `launch_at_startup` / `hotkey_manager`）
- [ ] 本地通知提醒（`flutter_local_notifications` + `timezone`）
- [ ] 归档与回收站
