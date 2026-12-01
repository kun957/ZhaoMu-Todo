import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme_controller.dart';

/// 应用版本号。
///
/// Dart 代码读不到 pubspec，所以这里单独放一份；`test/changelog_test.dart`
/// 会读 pubspec 校验两者一致，发版时忘了同步会直接测试失败。
const String kAppVersion = '0.16.5';

/// 构建号（pubspec 里 `+` 后面那个数）。
const int kAppBuild = 35;

/// 一条更新内容的类型，只影响图标与配色，不参与排序。
enum ChangeKind {
  /// 新功能
  feature,

  /// 已有功能的调整
  improve,

  /// 问题修复
  fix,
}

/// 更新日志里的一行。
class ChangeItem {
  const ChangeItem(this.kind, this.text);

  final ChangeKind kind;
  final String text;
}

/// 一个版本的更新日志。
class ChangelogEntry {
  const ChangelogEntry({
    required this.version,
    required this.date,
    required this.title,
    required this.items,
    this.summary,
    this.milestone = false,
  });

  /// 版本号，不带 `v` 前缀，例如 `0.10.1`。
  final String version;

  /// 发布日期，`yyyy-MM-dd`。
  final String date;

  /// 一句话概括这一版在做什么，作为版本卡片的标题。
  final String title;

  /// 补充说明，可为空。
  final String? summary;

  /// 逐条变化。
  final List<ChangeItem> items;

  /// 是否是第一个版本，卡片上单独标一下。
  final bool milestone;

  String get label => 'v$version';
}

/// 全部更新日志，**从新到旧**排列。
///
/// 发版时做三件事：在这里补一条、改 [kAppVersion]、改 pubspec 的 `version`。
/// 内容只写「会影响使用」的改动，不记录纯重构和调试过程。
const List<ChangelogEntry> kChangelog = [
  ChangelogEntry(
    version: '0.16.5',
    date: '2026-12-01',
    title: '云同步不用再手抄同步码了',
    summary: '新用户点一下就能开通同步空间，换设备时用二维码扫一下，地址和同步码自动填好。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '「设置 → 云同步」新增「创建新的同步空间」：点一下自动开通并填好同步码，不用再手抄那串字符',
      ),
      ChangeItem(
        ChangeKind.feature,
        '新增「显示配对二维码」：另一台设备对着扫一下，就能加入同一份数据',
      ),
      ChangeItem(
        ChangeKind.feature,
        '手机端点「扫码加入已有的空间」，扫完自动填好服务地址和同步码',
      ),
      ChangeItem(
        ChangeKind.improve,
        '配对码 5 分钟内有效、只能用一次；二维码里不放同步码本身，截图外传也不会泄露长期凭据',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.4',
    date: '2026-12-01',
    title: '手机和电脑开始共用一份待办了',
    summary: '设置里新增「云同步」：填上自己的同步服务地址和同步码，两端的数据就会自动对上。没配置、没联网时一切照旧，本地该记什么记什么。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '设置新增「云同步」：填好服务地址和同步码，手机和电脑就同步到同一份待办',
      ),
      ChangeItem(
        ChangeKind.feature,
        '记完任务不用手动上传：改完过几秒自动推上去；打开 App 或点「立即同步」时再把云端的变化拉下来',
      ),
      ChangeItem(
        ChangeKind.improve,
        '两端数据不一致时以最后修改的那次为准；同步页会写明这次上传了几条、拉下来几条',
      ),
      ChangeItem(
        ChangeKind.improve,
        '删掉的任务会跟着同步：另一台设备上也会进回收站，不会重新冒出来',
      ),
      ChangeItem(
        ChangeKind.improve,
        '同步失败只在设置页提示一句原因，不影响记任务、写笔记和专注计时',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.3',
    date: '2026-11-30',
    title: '删掉的任务能找回来了',
    summary: '左滑或从编辑面板删掉的待办不再直接消失，而是先收进「回收站」，随时能恢复；原来写的笔记和图片也会一起回来。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '设置里新增「回收站」：删掉的待办都收在这里，可以逐条恢复，也能一次清空',
      ),
      ChangeItem(
        ChangeKind.improve,
        '左滑删除、或点编辑面板里的「删除」之后，屏幕下方会弹出「撤销」，点一下立刻把刚才那条放回原处',
      ),
      ChangeItem(
        ChangeKind.improve,
        '回收站里每条都显示原来的日期和删除时间；彻底删除前会再问一次',
      ),
      ChangeItem(
        ChangeKind.improve,
        '回收站不会自动清空，想清理时自己在页面右上角点「清空」',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.2',
    date: '2026-11-30',
    title: '笔记插图能直接拍照了',
    summary: '以前只能从相册里挑图，现在点「插入图片」会先问一句：拍照，还是从相册选。桌面端还是原来的文件选择框。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '手机端笔记里点「插入图片」，会弹出「拍照 / 从相册选择」两个选项，不用先去相机拍好再回来挑',
      ),
      ChangeItem(
        ChangeKind.improve,
        '拍完的照片照样自动压小再存进笔记，点开还能全屏放大',
      ),
      ChangeItem(
        ChangeKind.fix,
        '拍照途中切走 App、系统把应用回收了，回来时刚拍的那张会自动补进笔记，不会白拍',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.1',
    date: '2026-11-30',
    title: '笔记图片跟着备份走了',
    summary: '之前备份只带笔记正文，卸载或换机后笔记里的图片会变成「图片缺失」。现在图片会自动存到「文档/朝暮Todo/attachments」，恢复时一起回来。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修正笔记图片不在备份里的问题：卸载重装或换到新手机后，笔记里的图会全部丢失',
      ),
      ChangeItem(
        ChangeKind.feature,
        '笔记图片会自动备份到「文档/朝暮Todo/attachments」，恢复笔记时图片一起回来；恢复完成的提示里会写清楚恢复了几张',
      ),
      ChangeItem(
        ChangeKind.improve,
        '手动备份只要拷贝整个「文档/朝暮Todo」目录；只拷了 .json 的话，导入时会提示还有几张图片没在备份目录里找到',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.0',
    date: '2026-11-30',
    title: '每条待办都能写笔记了',
    summary: '备注还是那个简单的小框，不够写的时候可以点「写笔记」进独立页面，能写格式、能插图。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '点开待办，备注下面多了一行「写笔记」：进去可以写长笔记，标题、粗体、列表、勾选清单、表格都支持',
      ),
      ChangeItem(
        ChangeKind.feature,
        '笔记里能插图：选一张照片会自动压小再存进来，点图片能全屏放大看',
      ),
      ChangeItem(
        ChangeKind.feature,
        '笔记页打开先是「看」的样子，点右上角铅笔才进入编辑；改动会自动保存，不用手动点',
      ),
      ChangeItem(
        ChangeKind.improve,
        '写过笔记的待办，卡片右下角会有个小文档图标，列表里一眼能看出来；备注还是显示备注，两者互不影响',
      ),
      ChangeItem(
        ChangeKind.improve,
        '备份会带上笔记正文',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.9',
    date: '2026-11-30',
    title: '网页版下线',
    summary: 'Web 端不再维护：浏览器版连同它的 wasm 数据库一起移除，精力收回到 Android 和桌面端。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '移除网页版：web 目录、浏览器端的 wasm 数据库与相关配置一并删除，以后只维护 Android 与 Windows 桌面端',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.8',
    date: '2026-11-24',
    title: '日程点得开了',
    summary: '从系统日历读进来的日程不再只是格子里的一行小字：点一下能看到完整时间、所属日历、地点和备注；跨夜的日程在第二天也能看到。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '点日历格子里的系统日程会弹出详情：完整起止时间、所属日历、地点、备注都能看到；只读，不会改到系统日历',
      ),
      ChangeItem(
        ChangeKind.improve,
        '跨天日程（比如 22:00 到次日 02:00）现在开始日和次日都会显示，次日标「续」，以前只在开始那天出现',
      ),
      ChangeItem(
        ChangeKind.feature,
        '格子里被折叠的「+N」点得开了：弹出当天的完整安排，被折叠的待办和日程都在里面，点其中一条日程还能继续看详情',
      ),
      ChangeItem(
        ChangeKind.improve,
        '本月概览里的「系统日程 N 条」不再把一条跨天日程重复计算',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.7',
    date: '2026-11-24',
    title: '编辑时也不再自己弹键盘',
    summary: '点开已有待办时输入法不再自己冒出来，点一下输入框才开始打字。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '点开一条已有待办查看或修改时，不再自动弹出输入法：可以先看备注、改日期、调优先级和重复，想改标题时点一下输入框才弹',
      ),
      ChangeItem(
        ChangeKind.improve,
        '新建和编辑面板现在一致：都是点了输入框才弹输入法，面板不会被键盘挡住半屏',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.6',
    date: '2026-11-23',
    title: '新建时一次填完',
    summary: '右下角「+」弹出的面板改成完整表单，备注、重复、优先级当场就能填；也不再有输入法自己弹出来。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '新建面板里直接能写备注、选日期、选重复和优先级，填好点「添加」一次建完，不用先建一条再点进去补',
      ),
      ChangeItem(
        ChangeKind.improve,
        '面板打开时不再自动弹出输入法：点一下标题输入框才弹，想先选日期或优先级也不会被键盘挡住',
      ),
      ChangeItem(
        ChangeKind.improve,
        '标题还空着时「添加」按钮是灰的，不会点了没反应；想快一点的话，打完标题直接回车也能添加',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.5',
    date: '2026-11-22',
    title: '恢复也不再瞬间跳走',
    summary: '把已完成的待办放回未完成时，先变回没做完的样子，再向上浮走。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '把已完成的待办取消勾选时，不再一点就瞬间跳回上面的列表：先原地变回没做完的样子（勾选框空掉、划线撤掉、颜色回来）停一下，再往上浮、淡出，把位置让出来',
      ),
      ChangeItem(
        ChangeKind.improve,
        '浮走之后回到未完成区时会淡入，能看清它回到了上面',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.4',
    date: '2026-11-22',
    title: '勾完不再凭空消失',
    summary: '勾掉一条待办时，先看见它被勾上，再看着它沉到列表底部。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '在首页、收件箱勾掉一条待办，不再一按下就瞬间消失：先原地显示成已完成的样子（勾选、划掉、变灰）停一下，再往下沉、淡出，把位置让给下面那条',
      ),
      ChangeItem(
        ChangeKind.improve,
        '沉下去之后落到底部的「已完成」区时会淡入，能看清它去哪儿了',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.3',
    date: '2026-11-21',
    title: '不再一键清空',
    summary: '做完当天所有待办后，顶栏不再冒出「清掉已完成」的图标。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '去掉了全部完成时出现在顶栏的「清掉已完成」图标，不会再有手一滑就把当天已完成待办全删掉的情况',
      ),
      ChangeItem(
        ChangeKind.improve,
        '已完成的待办照旧灰掉沉在列表底部，想删就逐条左滑删除，删除范围由你自己掌控',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.2',
    date: '2026-11-21',
    title: '少一点打扰',
    summary: '切换排序不再弹底部提示。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '切换排序方式时不再弹出底部提示条，菜单里打勾的那一项就是当前用的排序',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.1',
    date: '2026-11-21',
    title: '紧急程度里也能拖了',
    summary: '只在同一个紧急程度内调顺序，优先级分组不会被拖乱。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '按紧急程度排序时，同一优先级内可以拖动调整顺序；高 / 中 / 低之间不能互拖，拖出去会弹回原位',
      ),
      ChangeItem(
        ChangeKind.improve,
        '拖过的组会记住手动顺序，没拖过的组继续按截止日期排；新加的任务按时间插进组里的正确位置',
      ),
      ChangeItem(
        ChangeKind.improve,
        '组内手动顺序单独存一份，不会覆盖「自定义」里按天排好的顺序',
      ),
      ChangeItem(
        ChangeKind.improve,
        '时间排序下不提供拖动：同一天的先后本来就按加入顺序，想自己排请切「自定义」',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.15.0',
    date: '2026-11-21',
    title: '待办可以排序了',
    summary: '按时间、按紧急程度，或者自己拖——首页、收件箱、全部待办都能切。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '首页、收件箱、全部待办新增排序入口，可在「时间 / 紧急程度 / 自定义」之间切换',
      ),
      ChangeItem(
        ChangeKind.feature,
        '按时间：先到期的排在前面，同一天先加的在前；收件箱里没有日期的任务沉到最后',
      ),
      ChangeItem(
        ChangeKind.feature,
        '按紧急程度：高优先级排在前面；全部待办页按高 / 中 / 低分组，并在每条任务上补出截止日期',
      ),
      ChangeItem(
        ChangeKind.improve,
        '自定义排序沿用原来的长按拖动，只有这一种方式下才允许拖，免得拖完又被自动排序挪回去',
      ),
      ChangeItem(
        ChangeKind.improve,
        '排序方式记在本地，三个页面共用一份，切页面不会变',
      ),
      ChangeItem(
        ChangeKind.improve,
        '已完成的任务在任何排序下都留在列表最后，不会因为按紧急程度排就插进未完成中间',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.14.1',
    date: '2026-11-19',
    title: '统计按周翻',
    summary: '统计页一周一页，能往前翻着看；本周的日均只算到今天。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '统计页改成按自然周（周一到周日）显示，左右箭头或左右滑动即可往前翻，翻到历史周点「回到本周」一键返回',
      ),
      ChangeItem(
        ChangeKind.improve,
        '本周的「日均完成」只按已经过去的天数算，还没到的日子不再把数字拉低',
      ),
      ChangeItem(
        ChangeKind.improve,
        '没有完成记录的周也保留汇总卡片，翻页时画面不再上下跳',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.14.0',
    date: '2026-11-19',
    title: '备份只留数据，视图按天看',
    summary: '导入导出只管 .json；想看某一天干了什么，去「数据视图」。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '新增「数据视图」：按日期查看任务与专注的可读清单，支持今天 / 本周 / 本月 / 全部和自选日期范围',
      ),
      ChangeItem(
        ChangeKind.feature,
        '数据视图可复制 Markdown 或另存为 .md，分享、打印、贴进笔记都行',
      ),
      ChangeItem(
        ChangeKind.improve,
        '导出备份只生成一个 .json，不再顺带 .md —— 换机、重装迁移只认这一个文件',
      ),
      ChangeItem(
        ChangeKind.improve,
        '导入只接受 .json；误选 .md 会直接说明它是展示文件、不能恢复数据',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.13.1',
    date: '2026-11-19',
    title: '统计只看完成',
    summary: '统计页回到「勾掉了多少事」，专注数据回归专注页。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '柱状图改成按当天完成的任务数画，不再掺专注分钟数——没跑番茄也不影响看图',
      ),
      ChangeItem(
        ChangeKind.improve,
        '顶部汇总换成「完成任务 / 日均完成 / 有完成的天数」，三项都在说完成',
      ),
      ChangeItem(
        ChangeKind.improve,
        '柱顶直接标出当天的完成数，今天那根用主题色突出',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.13.0',
    date: '2026-11-19',
    title: '批量移动待办',
    summary: '攒下好几天的活儿，多选日期一次挪到想做的日子。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '新增「批量移动」页：在月历上多选日期（可跨月累积），选好目标日期后一次性挪过去',
      ),
      ChangeItem(
        ChangeKind.feature,
        '按完成状态筛选：未完成 / 已完成各自勾选，默认只挪未完成的，再也不会把做完的事一起带走',
      ),
      ChangeItem(
        ChangeKind.improve,
        '快速选择「本周 / 整月 / 有待办」，日期多的时候不用一格一格点；「清空」随时重选',
      ),
      ChangeItem(
        ChangeKind.improve,
        '目标日期可以点「今天 / 明天」，也可以选任意一天；移动前先看到条数和标题预览',
      ),
      ChangeItem(
        ChangeKind.improve,
        '目标日期本身不会被重复移动：把它也选进来源时，那天的待办原地不动',
      ),
      ChangeItem(
        ChangeKind.improve,
        '入口放在首页顶栏和日历页顶栏，按「批量移动」图标即可打开',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.12.0',
    date: '2026-11-19',
    title: '新的一天，先把昨天收个尾',
    summary: '打开 App 先问一句：昨天没做完的，要不要挪到今天。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '每天第一次打开时，首页浮出「昨天有 N 条待办尚未完成」，一键全部移到今天',
      ),
      ChangeItem(
        ChangeKind.feature,
        '「查看详情」可逐条勾选要移到今天的待办，默认全选，也能全不选',
      ),
      ChangeItem(
        ChangeKind.improve,
        '一天只提醒一次；点「今日不再提醒」当天不再出现，跨过零点会重新问',
      ),
      ChangeItem(
        ChangeKind.improve,
        '提醒卡片的三个按钮固定排成一行，字号放大或窄屏时也不会折行',
      ),
      ChangeItem(
        ChangeKind.improve,
        '不只认昨天：更早的逾期任务一起算进来，并标出最早那条拖了几天',
      ),
      ChangeItem(
        ChangeKind.improve,
        '设置页新增「每日遗留提醒」开关，不想被问可以彻底关掉',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.11.2',
    date: '2026-11-18',
    title: '备份真的写得出去了',
    summary: '修掉一个让「自动备份」从头到尾都没生效的 bug。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修正自动备份写入公共目录必定失败的问题（用错了系统集合，写入被拒绝）',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修正重装后认不出自己备份的问题：卸载会清掉文件的归属登记，新安装读不回来',
      ),
      ChangeItem(
        ChangeKind.feature,
        '重装后可「授权目录并恢复」：把「文档」授权给本 App 一次，直接读回备份',
      ),
      ChangeItem(
        ChangeKind.improve,
        '授权目录后自动备份固定覆盖同一个文件，不会再堆出 qingdan-autosave (1)(2)(3)',
      ),
      ChangeItem(
        ChangeKind.improve,
        '首页顶部常驻「备份目录未授权」提醒，点一下就能授权，不用去设置里翻',
      ),
      ChangeItem(
        ChangeKind.improve,
        '首次安装就引导授权备份目录，不必等到重装后才发现',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修正授权过程中 App 切到后台、空库把待恢复的备份覆盖掉的问题',
      ),
      ChangeItem(
        ChangeKind.improve,
        '设置页新增「备份目录」，随时查看或重新授权',
      ),
      ChangeItem(
        ChangeKind.improve,
        '字体统一换成思源黑体（Noto Sans SC）：字形方正饱满，和第三方待办 App 的观感一致',
      ),
      ChangeItem(
        ChangeKind.improve,
        '待办卡片更紧凑：没备注时不再空出一行，优先级圆点并到标题左侧；标题字号改为 15sp / Medium，长标题不再折行',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.11.1',
    date: '2026-11-18',
    title: '卸载重装真的不丢了',
    summary: '上一版还得手动导出才算数，这次改成自动的。',
    items: [
      ChangeItem(ChangeKind.fix, '修正 0.11.0 的备份只在手动导出时触发、挡不住卸载的问题'),
      ChangeItem(ChangeKind.feature, '数据一改就自动写一份到「文档/朝暮Todo」，切到后台再强制补写一次'),
      ChangeItem(ChangeKind.feature, '重装后第一次打开会发现这份备份，直接问你要不要恢复'),
      ChangeItem(ChangeKind.fix, '恢复询问期间冻结自动备份，避免空库把待恢复的备份覆盖掉'),
      ChangeItem(ChangeKind.improve, '设置页新增「自动备份」开关，默认开启'),
    ],
  ),
  ChangelogEntry(
    version: '0.11.0',
    date: '2026-11-18',
    title: '卸载不再丢数据',
    summary: '备份会自动留一份在应用外面，卸载重装也能找回来。',
    items: [
      ChangeItem(ChangeKind.feature, '导出备份时自动往「文档/朝暮Todo」再存一份，卸载 App 不会删'),
      ChangeItem(ChangeKind.feature, '设置页显示上次备份距今多久，超过 7 天变红提醒'),
      ChangeItem(ChangeKind.feature, 'Android 10+ 卸载时系统会询问是否保留应用数据'),
      ChangeItem(ChangeKind.improve, '自动保存成功后不再每次弹「另存为」，写失败时才提示手动保存'),
      ChangeItem(ChangeKind.improve, 'iOS 开启文件共享，可在「文件」App 里把备份拷到 iCloud 网盘'),
    ],
  ),
  ChangelogEntry(
    version: '0.10.1',
    date: '2026-11-18',
    title: '更新日志与图标打磨',
    summary: '设置页现在能直接回看每一版改了什么。',
    items: [
      ChangeItem(ChangeKind.feature, '设置页新增「更新日志」，升级后可回看每一版的改动'),
      ChangeItem(ChangeKind.improve, '应用图标重绘为「晨昏环 + 勾」，各平台尺寸重新铺开'),
      ChangeItem(ChangeKind.improve, '侧边栏改用 32px 专用 logo，小尺寸下环不糊'),
      ChangeItem(ChangeKind.improve, '「关于」里的版本号与安装包同源，不再写死在界面代码里'),
      ChangeItem(ChangeKind.fix, '修正设置页版本号停留在 0.10.0 的问题'),
    ],
  ),
  ChangelogEntry(
    version: '0.10.0',
    date: '2026-11-16',
    title: '更名「朝暮Todo」',
    items: [
      ChangeItem(ChangeKind.feature, '应用更名「朝暮Todo」，六个平台显示名统一'),
      ChangeItem(ChangeKind.improve, '桌面窗口标题、托盘提示同步新名字'),
    ],
  ),
  ChangelogEntry(
    version: '0.9.0',
    date: '2026-11-16',
    title: '全部待办',
    items: [
      ChangeItem(ChangeKind.feature, '全部待办页：按日期分组，一屏看完所有未完成的事'),
      ChangeItem(ChangeKind.improve, '组间留白放大，长列表不再挤成表格'),
    ],
  ),
  ChangelogEntry(
    version: '0.8.0',
    date: '2026-11-16',
    title: 'MiSans 与新图标',
    items: [
      ChangeItem(ChangeKind.feature, '桌面端换用 MiSans（小米科技，免费商用）'),
      ChangeItem(ChangeKind.improve, '按常用字符子集化，单字重从 6MB 压到 4.5MB'),
      ChangeItem(ChangeKind.improve, '重绘应用图标：勾 + 未闭合弧'),
    ],
  ),
  ChangelogEntry(
    version: '0.7.0',
    date: '2026-11-16',
    title: '三套手调配色',
    items: [
      ChangeItem(ChangeKind.feature, '墨绿 / 雾蓝 / 陶土三套主题色，设置页随手切换'),
      ChangeItem(ChangeKind.feature, '主题色选择写入本地，重启后保留'),
      ChangeItem(ChangeKind.improve, '桌面端禁用动态取色，避免被系统强调色冲掉品牌色'),
    ],
  ),
  ChangelogEntry(
    version: '0.6.0',
    date: '2026-11-16',
    title: 'Material 3 改版',
    items: [
      ChangeItem(ChangeKind.feature, 'Android 12+ 跟随壁纸取色（Material You）'),
      ChangeItem(ChangeKind.improve, '大标题、胶囊输入框、形状分级'),
      ChangeItem(ChangeKind.improve, '圆角收敛成「卡片 14 / 输入类 28」两档'),
    ],
  ),
  ChangelogEntry(
    version: '0.5.0',
    date: '2026-11-16',
    title: '视觉统一',
    items: [
      ChangeItem(ChangeKind.improve, '卡片改 1px 淡描边，去掉投影'),
      ChangeItem(ChangeKind.improve, '字号拉开三级，导航选中态统一'),
    ],
  ),
  ChangelogEntry(
    version: '0.4.0',
    date: '2026-11-16',
    title: '统计与桌面集成',
    items: [
      ChangeItem(ChangeKind.feature, '统计页：近 7 天专注柱状图 + 完成数'),
      ChangeItem(ChangeKind.feature, '桌面端托盘、开机自启、全局快捷键 Ctrl+Shift+Space'),
      ChangeItem(ChangeKind.improve, '关闭窗口改为隐藏，进程继续留在托盘'),
    ],
  ),
  ChangelogEntry(
    version: '0.3.0',
    date: '2026-11-16',
    title: '重复任务与日历',
    items: [
      ChangeItem(ChangeKind.feature, '重复任务：每天 / 工作日 / 每周指定几天 / 每月几号'),
      ChangeItem(ChangeKind.improve, '完成一条重复任务时，按规则自动生成下一次'),
      ChangeItem(ChangeKind.feature, '日程概览月视图：农历、节气、法定节假日与调休角标'),
      ChangeItem(ChangeKind.feature, '只读叠加系统日历里的日程，桌面端自动跳过'),
      ChangeItem(ChangeKind.improve, '番茄钟结束时刻预定进系统闹钟，切后台或锁屏也会响'),
    ],
  ),
  ChangelogEntry(
    version: '0.2.0',
    date: '2026-11-16',
    title: '番茄钟',
    items: [
      ChangeItem(ChangeKind.feature, '25 分钟专注 / 5 分钟休息，圆环进度'),
      ChangeItem(ChangeKind.feature, '今日番茄个数与累计专注分钟'),
      ChangeItem(ChangeKind.improve, '支持暂停、继续、跳过，完成一轮自动入库'),
      ChangeItem(ChangeKind.improve, '状态机与时钟解耦，可以直接单测'),
    ],
  ),
  ChangelogEntry(
    version: '0.1.0',
    date: '2026-11-16',
    title: '第一个版本',
    milestone: true,
    summary: '本地优先的轻清单 MVP：没有账号，也没有云同步。',
    items: [
      ChangeItem(ChangeKind.feature, '待办清单：新建、编辑、勾选完成、软删除'),
      ChangeItem(ChangeKind.feature, '日期条翻看「今天 / 明天」，拖拽排序'),
      ChangeItem(ChangeKind.feature, '响应式布局：宽屏侧边导航，窄屏底部导航'),
      ChangeItem(ChangeKind.improve, 'drift（SQLite）本地存储，离线可用，release 包不申请网络权限'),
    ],
  ),
];

/// 用户读到哪一版更新日志。
///
/// 没读过时是 null；[ChangelogSeenController.ensureInitialized] 在 main 里
/// 把首次安装直接记成当前版本，所以「未读」只会出现在升级到新版本之后，
/// 不会第一次装完就顶着一个小红点。
final changelogSeenProvider =
    StateNotifierProvider<ChangelogSeenController, String?>((ref) {
  return ChangelogSeenController(ref.watch(sharedPreferencesProvider));
});

/// 当前版本有没有没读过的更新日志。
final changelogUnreadProvider = Provider<bool>((ref) {
  return ref.watch(changelogSeenProvider) != kAppVersion;
});

class ChangelogSeenController extends StateNotifier<String?> {
  ChangelogSeenController(this._prefs) : super(_prefs.getString(_key));

  final SharedPreferences _prefs;

  static const String _key = 'changelog_seen_version';

  /// 首次安装时把更新日志记为已读，避免第一次打开就提示「有新版本」。
  static Future<void> ensureInitialized(SharedPreferences prefs) async {
    if (prefs.getString(_key) == null) {
      await prefs.setString(_key, kAppVersion);
    }
  }

  /// 打开更新日志时调用：记下「已经读到当前版本」。
  Future<void> markRead() async {
    state = kAppVersion;
    await _prefs.setString(_key, kAppVersion);
  }
}
