import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme_controller.dart';

/// 应用版本号。
///
/// Dart 代码读不到 pubspec，所以这里单独放一份；`test/changelog_test.dart`
/// 会读 pubspec 校验两者一致，发版时忘了同步会直接测试失败。
const String kAppVersion = '0.19.57';

/// 构建号（pubspec 里 `+` 后面那个数）。
const int kAppBuild = 138;

/// 一条更新内容的类型。
///
/// [label] 同时用作 App 内更新日志的分组标题和发版脚本的 `## 新功能`：
/// 两处措辞一致，用户在 App 里和 Release 页上看到的是同一套分类。
enum ChangeKind {
  /// 新功能
  feature('新功能'),

  /// 已有功能的调整
  improve('优化'),

  /// 问题修复
  fix('修复');

  const ChangeKind(this.label);

  /// 分组标题，也是发版脚本用的段名。
  final String label;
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
    version: '0.19.57',
    date: '2026-12-19',
    title: '标签分组又能长按拖动排序了',
    summary: '修复分组多到超出一屏时组头拖不动的问题，拖到屏幕上下边缘列表还会自动滚动。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复标签分组的组头长按无法拖动排序的问题：分组多于一个屏幕、有的组在屏幕外时，'
        '现在也能正常按住组头拖动调整分组顺序。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '长按组头拖动排序时，手指移到屏幕顶部或底部边缘，列表会自动向上 / 向下滚动，'
        '可以把分组一直拖到屏幕外的位置，松手即落在新的顺序。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.56',
    date: '2026-12-19',
    title: '桌面小组件的「新建标签」弹窗更好看了',
    summary: '小组件里新建标签不再用系统默认的朴素输入框，排版和编辑待办弹窗统一了。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '优化桌面小组件「新建标签」弹窗的样式：改成和编辑待办一致的排版——'
        '大标题加一句说明、输入框放进浅色圆角块、按钮改成底部「取消 / 确定」，'
        '配色跟随小组件外观，深色模式也协调。留空时直接提示填写标签名，回车即可确定。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.55',
    date: '2026-12-18',
    title: '拖动排序时的卡片样式更清爽了',
    summary: '拖起待办时不再套一圈白色直角框，改成跟卡片一致的圆角 + 柔和阴影。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '优化长按拖动待办时的视觉效果：被拖起的卡片不再出现一圈白色直角边框，'
        '而是保留卡片本身的圆角，配一层柔和阴影轻轻浮起，和列表里的样子更一致。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.54',
    date: '2026-12-18',
    title: '按标签分组 + 紧急程度排序时，组内也能拖排序了',
    summary: '开着「按标签分组」再按紧急程度排序时，同一个标签里相同优先级的待办现在可以长按拖动调整先后。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复「按标签分组」+「按紧急程度排序」下同一个标签组内拖不动的问题：'
        '现在同一标签里优先级相同的待办可以长按拖动调整顺序，跨优先级不会打乱分组；'
        '拖好的顺序和首页、收件箱、「全部待办」共用。首页、收件箱和「全部待办」页都已修复。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.53',
    date: '2026-12-18',
    title: '修复分组拖动时其它分组跳动、松手不换位置的问题',
    summary: '各分组待办数量差别较大时，长按组头拖动排序更稳，不再跳动，松手后顺序也能正确保留。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复按标签分组时长按组头拖动排序的错位：当一个分组待办很多、另一个很少时，'
        '拖动会让旁边的分组跳动，松手后有时顺序不会改变；现在拖动更平稳，'
        '落点准确，排好的顺序会正常保存。首页、收件箱和「全部待办」页都已修复。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.52',
    date: '2026-12-18',
    title: '全部待办页的紧急程度分组内也能拖排序了',
    summary: '按紧急程度排序时，同一优先级组里的待办现在可以长按拖动调整先后，顺序和首页、收件箱通用。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '「全部待办」按紧急程度排序时，同一优先级组内的待办可以长按拖动调整顺序了；'
        '拖好的顺序与首页、收件箱共用，不影响其它优先级组和按天排的顺序。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.51',
    date: '2026-12-18',
    title: '数据视图可以按标签筛选了',
    summary: '在数据视图顶部选一个标签，只看这一组待办和专注记录；复制或导出 Markdown 也保持同样的筛选。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '数据视图新增标签筛选：点顶部「全部标签」、某个标签或「未分类」，'
        '任务清单、总览统计和专注记录都只看所选标签的内容。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '复制和另存为的 Markdown 跟着当前标签筛选走，文档头部会标明所选标签，'
        '保存的文件名也带上标签名。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.50',
    date: '2026-12-18',
    title: '待办可以贴标签、按标签分组了',
    summary: '给每条待办选一个标签（如工作、日常），列表可以按标签分组，组内继续按时间、紧急程度或自定义排序。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '每条待办可以设置一个标签（如「工作」「日常」）：在新建或编辑待办的'
        '「标签」里输入名字新建并选中，卡片上会显示标签。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '列表右上角新增「按标签分组」开关：打开后按标签分组显示，组内继续'
        '按当前排序方式（时间 / 紧急程度 / 自定义）排；没有设置标签的待办'
        '统一归入最后的「未分类」组，不会被隐藏。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '按标签分组时可以长按分组标题拖动，自定义各分组的显示顺序'
        '（未分类固定在最后）；拖好的顺序会记住，App 和桌面小组件共用。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '桌面小组件新建或编辑待办时也能选标签（已有标签、未分类或新建标签）；'
        '小组件会跟随 App 的「按标签分组」设置，按同样的分组和顺序显示，'
        '组头不显示条目数量。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '标签由你自己管理：在标签选择面板点「管理」可以重命名或删除标签；'
        '删除标签不会删待办，带这个标签的待办会回到「未分类」。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '按标签分组且排序选「自定义」时，可以在每个标签组内长按拖动排序，'
        '各组顺序互不影响。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.49',
    date: '2026-12-17',
    title: '全屏闹钟界面能稳定弹出了',
    summary: '闹钟到点会稳定显示带「关闭闹钟」按钮的全屏界面，并提示补开手机的弹出与自启动权限。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复了闹钟到点全屏闹钟界面一闪而过、只剩通知栏的问题，现在会稳定'
        '显示「关闭闹钟」界面。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '设「闹钟」提醒时补充提示：除「全屏通知」外，若手机里关掉了本应用的'
        '「锁屏显示」「自启动」或「后台弹出界面」，也请一并打开，否则息屏时'
        '可能只响铃、不弹闹钟界面。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.48',
    date: '2026-12-17',
    title: '息屏也会准时响闹钟',
    summary: '闹钟改用系统闹钟级别的定时方式，手机息屏休眠时也不会被推迟到亮屏才响。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复了手机息屏后闹钟提醒被系统推迟、要亮屏才响的问题：闹钟改用'
        '系统闹钟级别的定时方式，息屏状态下也会准时唤醒并弹出闹钟界面。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.47',
    date: '2026-12-17',
    title: '闹钟提醒有了关闭界面',
    summary: '到点全屏弹出闹钟页，一个大按钮关掉；通知栏也能直接点「关闭闹钟」。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '闹钟提醒到点会全屏弹出专门的闹钟界面（锁屏也能亮屏显示），显示'
        '待办标题和时间，点「关闭闹钟」即可停止响铃。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '闹钟通知上也加了「关闭闹钟」按钮，不用进 App、也不用划掉整条通知'
        '才能停。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修复了闹钟提醒没有任何提示界面、只能划掉通知栏才停的问题；'
        '选「闹钟」时如果还没开启系统「全屏通知」，会弹窗说明并可直接去开启。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.46',
    date: '2026-12-17',
    title: '闹钟提醒真的会响铃了',
    summary: '选「闹钟」的待办到点会用系统闹钟铃声持续响铃，锁屏也能全屏弹出。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复了提醒方式选「闹钟」后到点只有通知栏、不响铃的问题：现在会使用'
        '系统闹钟铃声并按闹钟音量持续响铃，直到你点掉或划掉通知。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '选「闹钟」提醒时会引导你开启系统的「全屏通知」权限，到点在锁屏上'
        '直接弹出提醒；如果手机里关掉了本应用的锁屏显示，也需要在系统通知'
        '设置里打开。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.45',
    date: '2026-12-17',
    title: '提醒时间改成滚动选择',
    summary: '设提醒不用再手动敲时间，时在左、分在右，手指一滑就选好。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '设提醒的时间新增了时 / 分两列滚轮：左右滑动分别选几点、几分，'
        '中间高亮显示当前选中的时刻，不用再手动敲时间。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修复了设好待办提醒到点却不弹出通知的问题：正式版打包压缩代码时'
        '破坏了定时通知依赖的数据，现在已保留必要信息，设好的提醒会按时弹出。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.44',
    date: '2026-12-17',
    title: '提醒时间自己直接填',
    summary: '设提醒不再绕快捷选项和转盘：选好日期，自己填 HH:mm 就行。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '设提醒更直接了：去掉了快捷时间胶囊和时间转盘，在「设置提醒」里选好日期'
        '（今天 / 明天 / 选日期），在输入框里自己填时间（如 09:30）点确定即可。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修复了提醒方式「通知栏 / 闹钟」选中后高亮和图标挤在一起、看起来重叠的问题，'
        '两个选项各自占一块，选中状态一目了然。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.43',
    date: '2026-12-16',
    title: '待办可以设置定时提醒了',
    summary: '给需要的待办挑好时间，到点提醒你；可选通知栏或闹钟，不需要的待办保持安静。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '编辑待办时多了一个「提醒」入口：提供「30 分钟后 / 明天早上九点」等'
        '快捷选项，一键即选；要精确时间也能选具体日期和时分。'
        '到点会提醒你，即使 App 没打开也能收到。只有设了提醒的待办会响。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '提醒方式可选「通知栏」或「闹钟」：闹钟会在锁屏时全屏弹出并响铃，'
        '适合「九点吃药」这类不能错过的事（锁屏弹出需系统允许本应用的全屏通知权限）。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '提醒可以单独取消，改时间、改方式或改完待办内容后通知会自动跟着更新，'
        '不用手动去重设。重复任务的下一次会沿用同一时刻和方式。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '选提醒时间不用再连开两个弹窗：常用的时间点一键就能选，'
        '要精确到具体日期和时分时再单独去选。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修复了部分情况下设好提醒到点却不响的问题。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.42',
    date: '2026-12-16',
    title: '修复桌面小组件待办间距过大的问题',
    summary: '部分手机上待办之间空出一大截，现在行距恢复正常。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复部分手机（如小米）上桌面小组件里待办之间间距过大的问题：'
        '待办现在按统一的高度排列，不再出现一行文字隔着一大段空白的情况。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.41',
    date: '2026-12-15',
    title: '调色盘更好用，桌面上也能调出自选颜色',
    summary: '调色盘界面收紧、颜色格子看得全；桌面小组件外观面板新增取色盘入口。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '调色盘界面收紧：色值只显示一次，颜色格子缩小后排得更密，'
        '「跟随系统 / 品牌绿」并进常用颜色里，底部只留取消和确定，'
        '不必再滚动就能看全所有预设色。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '桌面小组件的外观面板（点卡片右上角齿轮弹出）也能调出自选颜色了：'
        '卡片底色和强调色的色板末尾多了一个彩虹色入口，点开就是和 App 里一样的取色盘，'
        '拖选颜色、输入色值都能用，选完桌面卡片立刻跟着变。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '桌面上「编辑待办」的优先级那一行，色点和「低 / 中 / 高」文字挨得更近，不再隔着一大段空白。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.40',
    date: '2026-12-15',
    title: '小组件外观改成底部小面板，调透明度能直接看到桌面变化',
    summary: '面板只占屏幕下半截，界面重排成和 App 设置页一致的样子，拖动滑块时桌面卡片同步重画。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '桌面上弹出的「小组件外观」不再铺满整屏：改成贴底的小面板，上半屏露出桌面，'
        '拖不透明度 / 字号滑块时，桌面上的卡片跟着实时变化，不用关掉面板再确认。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '面板顶部多了一根把手：按住上下拖动可以调整面板高度，点一下收起成一条标题栏，'
        '小组件在屏幕下方时也能把面板拉低腾出位置；点面板上方的桌面或「完成」就收起。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '面板界面重排成 App 里「桌面小组件」页的样式：壁纸渐变上的迷你预览卡片、'
        '圆角分组卡片配图标与说明文字，底色 / 强调色用圆点色板，不透明度与字号用品牌绿滑块，'
        '「显示内容」「点开后」改用开关列表，和 App 里看到的是同一套。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.39',
    date: '2026-12-15',
    title: '小组件设置不用打开 App，编辑待办更好看',
    summary: '齿轮改成在桌面上直接弹面板，调色板点哪算哪，编辑表单也重新排了。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '小组件右上角的齿轮不再打开 App：点一下就在桌面上弹出外观面板，'
        '卡片底色、不透明度、文字大小、强调色、显示哪些内容都能当场调，'
        '面板顶部有一张跟着变的迷你卡片，调完立刻应用到桌面上的所有卡片。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '调色板修好了：颜色格子、明暗面板和色相条点一下就生效，不用按住再拖，'
        '手指稍微偏一点也不会点空；当前选中的颜色会亮起一圈，'
        '选纯黑、纯白或灰色之后色相条不再突然跳回红色。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '桌面上「新建 / 编辑待办」的弹窗重新排版：标题单独放大并用一条细分隔线隔开，'
        '备注换成独立输入区，日期和优先级改成一组分段选项（选中的一档直接填色），'
        '优先级带高 / 中 / 低色点，底部的「打开详情 / 取消 / 保存」和上面内容对齐，不再散成一行。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.38',
    date: '2026-12-15',
    title: '桌面上就能打开小组件设置',
    summary: '卡片右上角多了一颗齿轮，点它直接回到外观设置，调完返回桌面已生效。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '小组件右上角新增设置按钮（齿轮）：在桌面上点一下，App 会起来并直接停在'
        '「桌面小组件」这一页，不用再从「设置」里一层层找进去。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '外观设置里的「显示哪些内容」多了「设置按钮」一项，不想在卡片上看到齿轮就能关掉，'
        '其余入口（设置 → 桌面小组件）照旧可用。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.37',
    date: '2026-12-15',
    title: '桌面小组件的外观可以自己调了',
    summary: '底色、透明度、文字大小、强调色和显示内容都能改，面板上有实时预览。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '在「设置 → 桌面小组件」里就能换外观：卡片底色可以从色板里挑（也能跟随系统深浅色），'
        '背景能调成半透明让桌面壁纸透出来，文字大小在 85%–130% 之间调，'
        '行高会跟着一起放大，不会把字裁掉。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '强调色（清单名、排序按钮和右上角＋）可以直接在调色板上选，'
        '支持预设色、拖动色相和明暗、输入色值，深色浅色卡片上的字会自动反过来保证看得清。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '能决定卡片上显示哪些内容：清单名、排序按钮、日期与条数、右上角＋、'
        '行尾日期标签、空清单提示，六项各自开关；四项全关时顶部那一行会整行收起来，不占位置。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '从桌面点开的弹窗（改期、选清单、编辑待办）也能换配色：默认跟着卡片走，'
        '也能单独指定弹窗底色和强调色。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '设置页顶上有实时预览：拖滑块、换颜色马上能看到效果，不用回桌面确认。'
        '外观是全局一份，桌面上放几张卡片，改一次全都跟着变。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.36',
    date: '2026-12-14',
    title: '桌面小组件可以写图文笔记了',
    summary: '点备注旁的「记笔记」，就能在独立小窗里排版、插图和预览。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '在桌面新建或编辑待办时，可以用和应用内一样的 Markdown 工具栏写笔记，'
        '拍照或从相册插入图片，预览后点「完成」，再随待办一起保存。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.35',
    date: '2026-12-14',
    title: '在桌面上就能新建待办、改期和撤销完成',
    summary: 'Android 桌面小组件支持切换清单，今天的安排和收件箱可以分开放。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '点桌面小组件的＋新建待办，标题下方就能写备注和多行笔记，支持 Markdown。'
        '点任务标题可以继续编辑，也能改日期、调优先级。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '点左上角切换今天（含逾期）、明天、未来 7 天、逾期、收件箱、高优先级、'
        '全部待办或今天已完成。每张卡片都能记住自己的选择。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '勾错了可以切到「今天已完成」，再点一下对勾就能恢复待办。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '从明天、收件箱或高优先级卡片新建时，自动带上相应的日期或优先级。'
        '同一张卡片里有多天的待办时，右侧会标出日期。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.34',
    date: '2026-12-09',
    title: '专注页排版更舒展了',
    summary: '专注页的内容重新排布：计时器更居中、更大气，页面底部不再留一大片空白。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '专注页的内容随屏幕高度均匀摊开：标题和关联事件贴顶、今日统计贴底，'
        '计时器和按钮落在页面中间，底部不再堆一大片空白。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '计时圆环稍微放大了一档；专注中「暂停」和「放弃」改到页面正中，'
        '不再偏向左边。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.33',
    date: '2026-12-08',
    title: '登录账号后笔记图片能正常同步了',
    summary: '修掉一个登录账号后才出现的图片失踪问题：图在这台设备上好好的，'
        '同步到服务器、再到另一台设备就变成「图片缺失」。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '登录账号后，笔记里的图片会跟着账号走：在一台设备上插的图，'
        '另一台设备打开同一条笔记就能看到，不用再自己拷来拷去。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '以前登录账号后插进笔记的图片，既传不上服务器、也取不回来，'
        '换台设备打开就是「图片缺失」；现在上传和下载都用对了目录。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '以前没传成功的图片，只要这台设备上还留着一份，打开 App 就会自动补传一遍，'
        '另一台设备重新打开那条笔记就能看到图。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '退出登录后会回到干净的本地空间，不再自动跳到「网盘同步」上；'
        '想继续用网盘的话，手动切回去一次就行。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '另一台设备刚补传上去的图，这边重新打开笔记就能取到，'
        '不用再重启 App 才看得到。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '电脑上笔记里的图片不再铺满整个窗口宽度（最多占三分之二左右），'
        '一张手机截图放大到满屏、字大得没法看的问题没有了；手机上显示不变。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '云同步页不再在图片其实没上云时写「已同步到云端」；'
        '「立即上传」在队列为空时也能点，会先把本地还没上云的图都找出来传一遍，'
        '不再只看待上传队列。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修掉 Windows 端偶发的闪退：托盘图标和窗口事件用的底层库升到新版本，'
        '之前同一处越界访问在启动几分钟内会让程序直接消失。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.32',
    date: '2026-12-07',
    title: '云端数据默认加密，不用再手动开启',
    summary: '数据加密改成默认开启、后台自动完成：注册和登录时自动把待办和图片'
        '加密后再上传，设置里不再需要自己找开关。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '待办内容和笔记图片现在一律端到端加密后再上传，服务器只存密文；'
        '以前手动开加密的开关从「账号安全」里去掉了 —— 默认就开，不用也不会关。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '老账号原本是明文同步的，现在下次登录时会自动在后台升级成加密，'
        '无需任何手动操作，已有的任务和图片会重新以密文上传一遍。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.31',
    date: '2026-12-07',
    title: '登录可以用邮箱，忘了用户名也能进',
    summary: '登录页那一栏改成「账号或邮箱」：用户名记不住时，'
        '直接填注册时用的邮箱和同一个密码就行。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '登录时可以填用户名，也可以填注册时绑定的邮箱，密码是同一个；'
        '只记得邮箱、忘了用户名也能直接进来，不用绕去「忘记密码」。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '注册时如果把邮箱填进了「用户名」那一栏，会直接提示改填到下面的'
        '「邮箱」，不用等服务器报错再猜哪里错了。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.30',
    date: '2026-12-07',
    title: '日历筛选随时能回到全部待办',
    summary: '「全部 / 待办 / 日程」和优先级拆成两件独立的事，'
        '点过优先级也不必一直挑某一档看。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '日历点过优先级之后看不了全部待办：现在前三个筛选胶囊始终亮着其中一个，'
        '点「全部」或下拉里的「不限优先级」就立刻回到全部待办，'
        '再点一次当前优先级档也能取消筛选。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '按优先级筛选不再把系统日程一起藏掉：优先级只管待办，日程照常显示；'
        '在「日程」里选优先级会自动切到「待办」，不会点了却只剩会议。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.29',
    date: '2026-12-06',
    title: '颜色只按优先级，日历筛选能挑级别了',
    summary: '待办颜色固定三档：低、中、高各一色，不再自选；'
        '日历上「只看高优先级」扩成低 / 中 / 高随便挑一档。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '颜色不再自选：待办只按优先级显示三种颜色（低灰绿、中橙、高红），'
        '月历的色条和清单左边的竖线是同一套；新建、编辑面板里的'
        '「颜色」一排色块都去掉了。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '日历的筛选不再只有「高优先级」：点「优先级」能挑低 / 中 / 高任意一档，'
        '只看那一档的待办，胶囊后面的数字就是这一档有多少条。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.28',
    date: '2026-12-06',
    title: '月历自适应行数，整月刚好铺满',
    summary: '只要 5 行的月份不再多挂一行灰色日期，省下的高度全给格子，'
        '一天能多看一条安排。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '月历现在按月份实际需要的行数自适应：5 行就够的月份不再多挂一行'
        '「4 5 6 7」这样的灰日期，整月正好铺满屏幕；格子分到的高度更多，'
        '一天能摊开三四条安排。6 行的月份也照常完整显示。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.27',
    date: '2026-12-06',
    title: '日历格子再高一点，一天能看三条',
    summary: '每一行比上一版高，日期下面能排下三条安排；'
        '格子里的标题也不再被系统字体挤成一两个字。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '月历每行都放高了：一天至少摊得开三条安排，放不下的照旧折成「+N」。'
        '屏幕矮的机器上整块月历可以上下滚一点，不再为了塞下整月把每天压成一条颜色。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '格子里的标题露出的字数变多了：日期、农历和标题不再跟着系统字体一路放大，'
        '格子左右留白也收窄，同样一条「整理评审问题清单」现在能看到「整理评…」。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.26',
    date: '2026-12-06',
    title: '日历回到整月，点某天进那一天',
    summary: '月历重新占满一屏、格子高到放得下带颜色的安排；'
        '点某一天就进那一天自己的页面，看完返回还停在月历上。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '日历页回到整月：格子比以前高，一天能摊开几条带颜色的安排，'
        '放不下的折成「+N」；左右滑翻月，点月份标题能直接跳到任意年月。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '点某一天进入那一天自己的页面：待办和系统日程都在，能直接勾完成、改内容、'
        '加新的一条；左右滑就能看前后几天，看完返回还停在月历上。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '月历不再和议程挤在同一屏：整月占满一屏，一天的事进那一天看，'
        '「看全局」和「做事情」彻底分开，格子也因此放得下内容。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '标记色现在铺在整月的格子里：工作一色、生活一色，'
        '翻月时不用读字就知道这个月被什么占满。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.25',
    date: '2026-12-06',
    title: '日历页试了新形态：一行周条 + 当天议程，待办可以上色了',
    summary: '月历收成一行周条，省下的高度全给了当天议程；'
        '待办能选一个颜色，月历、周条、清单按同一套色铺开。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '待办可以选颜色了：编辑面板里「颜色」有一排色块，'
        '拿颜色分开工作、生活、学习；不想选就留「不指定」，仍按优先级显示。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '日历页右上角新增「月」按钮：点开是整屏月视图，'
        '一天能摊开几条带颜色的安排，点某一天回到那天的议程。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '同一套颜色贯穿到底：格子的色条、周条的条子、清单左边那条竖线，'
        '都是这条待办的颜色；重复任务生成的下一次也沿用同一个颜色。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '去掉了月历上下拖拽折叠：以前往上推月历和往下滚内容抢同一个手势，'
        '怎么推都别扭；现在日历页只有「左右滑换周」和「上下滚议程」。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.24',
    date: '2026-12-06',
    title: '日历页补上选年月和筛选，翻月不再白一下',
    summary: '点一下月份就能跳到任意年月；上面多了一排筛选，'
        '只想看某类安排时不必在满格子里找。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '点月份标题（现在是「2026年11月 ⌄」）会弹出年月面板，'
        '选哪个月直接跳过去，翻一年不用再滑十二次；面板里还有「今年」一键回来。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '日历页上方新增筛选：全部 / 待办 / 日程 / 高优先级，'
        '名字后面的数字就是这个月有多少条。格子、议程、本月小结会一起跟着筛。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '翻月不再先白一下：前后一个月会提前读好，滑过去当场就有内容。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '议程里待办排到系统日程前面 —— 以前会议多的一天，'
        '任务全被挤到屏幕外，得先滚下去才看得见。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '收起 / 展开的按钮换成「月」「周」两个小日历图标，'
        '一眼能看出点它是换形态，而不是翻页。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.23',
    date: '2026-12-06',
    title: '日历页焕新：月历能收起来，当天的安排留在原地',
    summary: '点某一天不再被弹回首页——下面的议程直接换成那一天的安排，'
        '勾完成、改内容、加新待办都在这页做完。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '点日期不再跳回首页，下面的议程当场换成那一天的安排；想去当天页，'
        '点议程右上角的「进入这一天」。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '议程里能直接勾完成、点开修改，不用再绕回列表；日历页上长按某一天'
        '的空白处，就能在那天新建待办。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '月历可以收起成一行周条：上下拖月历，或点页头最左边的收起按钮；'
        '收起后的样子会记住，窗口太矮时自动收起。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '格子里的内容按高度自动取舍：忙的那天显示标题加「+N」，'
        '不再是一排谁也读不清的小字；点「+N」直接在下方展开全部。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「本月概览」从占一大块的长卡片收成底部一行小结，点开还是完整数据；'
        '「最忙的一天」「下一个有安排」现在可以直接点过去。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '页头三个按钮挪到月份同一行，窄屏上不再折成两排，月份也不会被截成'
        '「2026年…」。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.22',
    date: '2026-12-06',
    title: '云端数据端到端加密：服务器也看不到你的待办',
    summary: '待办和笔记图片现在先在设备上加密再上传，服务器只存一堆看不懂的'
        '密文 —— 服务端管理员、数据库备份都看不到里面写了什么。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '新增数据加密：账号空间里的待办标题、备注、笔记正文和图片会先在这台'
        '设备上加密，服务器只存密文，连管理员也看不到内容。'
        '入口在「设置 → 账号安全 → 数据加密」。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '新注册的账号自动开启加密；老账号点一下「开启」即可，已有的待办和'
        '图片会自动以密文重新上传一遍。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '登录改成「密码不出手机」：只上送由密码算出的验证指纹，服务器能确认'
        '是本人，但拿不到密码，也就解不开云端数据。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '在另一台设备登录同一个账号，输一次密码就能解开加密数据；'
        '改密码时会把密钥用新密码重新锁好，已登录的设备不受影响。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '开启加密后，旧版本 App 无法再往这个账号上传数据（会提示升级），'
        '避免明文又混进去。忘记密码且所有设备都丢了时数据无法恢复，'
        '开启页已写明这一点。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.21',
    date: '2026-12-06',
    title: '更新弹窗多了「忽略此版本」',
    summary: '不想更新的那一版，现在点一下就能彻底安静：不再每天弹窗、'
        '不挂横幅、红点也收掉。等下一版发布，又会正常提醒。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '更新弹窗新增「忽略此版本」：不想更新这一版就点它，之后这一版'
        '不再主动提醒 —— 不弹更新窗、不挂首页横幅、设置上的红点和绿字'
        '也一起收掉；只对这一版有效，下次发新版照常提醒。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「关于」页里被忽略的版本改显示灰色的「已忽略新版本」，'
        '不再挂「新」徽章催更新；手动「检查更新」不受忽略影响，'
        '点下去仍会如实报告，想装随时能装。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.20',
    date: '2026-12-06',
    title: '「关于」页的检查更新图标不再偏上',
    summary: '「检查更新」那行有两行副标题时，左边的图标一直贴着标题那行，'
        '和右边的文字块对不齐；现在改回和整块文字垂直居中。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '「关于」页「检查更新」一行左边的图标改为与整块文字垂直居中'
        '（以前显示两行副标题时图标偏上），右侧的箭头也一起对齐。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.19',
    date: '2026-12-06',
    title: '下载更新可以切到后台了，进度条在通知栏',
    summary: '以前点「立即更新」就得盯着弹窗等，切去别的 App 下载就断了。'
        '现在可以放心去干别的：下载继续，进度条显示在通知栏，'
        '下完通知变成「点此安装」，回到应用也会自动弹出安装界面。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '点「立即更新」后切到后台，下载不会中断：进度条挂在通知栏，'
        '能看到已下载大小和百分比；下完通知变成「点此安装」，'
        '点它直接打开系统安装界面，回到应用里也会自动弹出。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '更新弹窗的按钮说清楚了各自的作用：下载中主按钮是「去后台下载」'
        '（关掉窗口但下载继续），旁边才是「取消下载」；'
        '包下好后可以直接点「安装」，不用等自动弹。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '下载中的提示从「请保持应用在前台」改成「可以放心切到后台」——'
        '这句以前是限制，现在不是了。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.18',
    date: '2026-12-06',
    title: '更新日志的分组图标换了，和每条内容不再撞脸',
    summary: '「新功能 / 优化 / 修复」那行小标题和下面每一条以前用的是同一个图标，'
        '一屏里同一个形状重复好几次，反而看不出哪儿是分组。'
        '现在小标题换成带底色的方框图标，和条目彻底分开。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「更新日志」里「新功能」「优化」「修复」那行小标题换成了带底色的方形小图标'
        '（火箭 / 调节滑块 / 虫子），和下面每条前面的图标彻底分开：'
        '哪一行是分组、哪一条是具体改动，扫一眼就分得清。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '每条前面的小图标照旧：亮点是新增、上升箭头是变好、扳手是修好，'
        '只是不再和分组标题撞在一起。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.17',
    date: '2026-12-06',
    title: '更新不用再去浏览器了：应用内下载，下完直接装',
    summary: '点「立即更新」之后安装包直接在应用里下载，有进度条、大小和速度，'
        '下完自动调起系统安装界面，点一次「安装」就完成，不用再跳浏览器、'
        '也不用去下载列表里翻那个安装包。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '点「立即更新」不再跳到浏览器：安装包在应用内下载，能看到进度条、'
        '已下载大小和当前速度，下完自动调起系统安装界面，点一次「安装」就完成。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '第一次更新时会引导你打开「允许安装未知应用」。这是 Android 对侧载应用的'
        '规定，同一个开关只需打开一次，之后每次更新都直接下载安装。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '下载中途断了不用从头再来：重新进入更新会从断掉的地方接着下，'
        '已经下过的部分不会白费。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '安装包改为经自家的服务器中转下载。以前是直连 GitHub，国内网络下经常'
        '只有几十 KB/s、下到一半断流；现在走的链路和同步一样，稳定得多。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '更新失败时能看清是哪一步出的问题——没网、存储空间不足、还是被系统拦了，'
        '每种情况给的提示和下一步操作都不一样，也都能一键改走浏览器下载。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.16',
    date: '2026-12-06',
    title: '更新日志也按新功能、优化、修复分组了',
    summary: '和 GitHub 上那篇 Release 说明一样：每一版先按「新功能」「优化」「修复」'
        '分成几组，再逐条列，每条前面的小图标都还在。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '「更新日志」里每一版都按「新功能」「优化」「修复」分成几组，每组前面有一行'
        '小标题；改得多的时候也能分清哪条是新加的、哪条只是顺手调了调。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '整份列表都一起重排了，不只从这一版往后：往下翻到以前任何一版，看到的都是'
        '同样的分组，不用新旧两种读法来回切。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '每条前面的小图标照旧保留（新功能是亮点、优化是上升箭头、修复是扳手），'
        '分组标题用的也是同一套图标，扫一眼就知道下面几条属于哪一类。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.15',
    date: '2026-12-06',
    title: '「关于」页更清爽：只留版本号，去掉开源许可',
    summary: '关于页的版本号后面不再跟着「构建 90」这类内部编号，'
        '底下的「开源许可」入口也拿掉了，这一页只留版本号、检查更新和更新日志。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「关于朝暮Todo」页图标下面只显示版本号（形如 v0.19.15），'
        '去掉了后面的构建号。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「关于」页不再有「开源许可」这一行，页面只留检查更新和更新日志两件事。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.14',
    date: '2026-12-06',
    title: '更新窗里能直接读完整说明，往下滑就行',
    summary: '以前更新窗只列五条摘要，想看全得点开链接跳浏览器。'
        '现在整篇说明都放进窗里，按「新功能 / 优化 / 修复」分好组，往下滑就能读完。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '更新窗里能看到这一版的全部改动，不再只有五条摘要；'
        '按「新功能」「优化」「修复」分组，每组前面有标题，多的时候也能分得清。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '说明直接在窗里往下滑就能看完，不用再点链接跳到浏览器重新找；'
        '滑到一半时底部会淡下去一层，看得出下面还有内容。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '标题右边会写「共 N 项」，一眼知道这一版一共改了多少处、要滑多久。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.13',
    date: '2026-12-06',
    title: '有新版本时直接弹窗，改了什么一眼能看到',
    summary: '新版提醒不再只是页顶一条细横幅：打开 App 看到新版本时，'
        '会弹出一个更新窗，把这一版改了什么列清楚，再让你决定装不装。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '打开 App 发现有新版本时会弹出一个更新窗：最上面是新版本号，'
        '中间逐条列出这一版改了什么，底下是「立即更新」「稍后更新」'
        '「今天不再提醒」。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '自己点「检查更新」查到新版本时也会弹这个窗，但不出现「今天不再提醒」——'
        '这次是你主动问的，没必要再给一个把提醒关掉的开关。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「稍后更新」只压住这一次，下次打开还会再提醒；'
        '「今天不再提醒」按天算，到第二天零点自动恢复。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '更新窗里多了「查看完整更新说明」，点一下能到网页上看这一版的全部内容。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '更新说明从最多三条变成五条，改得多的时候不用再去翻网页。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.12',
    date: '2026-12-06',
    title: '「关于」单独成页，检查更新更好找',
    summary: '设置最后那两行搬进了一个正经的「关于」页：图标、版本号、检查更新、'
        '更新日志都在里面；有新版本时，底部「设置」上会亮一个小红点。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '设置 →「关于朝暮Todo」现在是一整页：上面是图标和版本号'
        '（形如 v0.19.12 · 构建 88），下面依次是检查更新、更新日志、开源许可。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '设置列表底部的「关于」收成了一行入口，副标题直接写当前版本，'
        '不用再滚到最底才知道自己装的是哪一版。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '有新版本时，底部「设置」图标上会亮一个小红点——'
        '首页横幅关掉之后，也还能发现该更新了。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '「关于」里多了「开源许可」，能看到这个 App 用到的开源库和各自的许可证。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.11',
    date: '2026-12-06',
    title: '收款码点一下就能付，不用先截图',
    summary: '开通专业版那一屏的收款码现在点一下或长按就能存进相册，并把微信扫一扫直接打开，'
        '少了自己截图、再翻相册找图这两步。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '开通专业版的收款码支持点一下或长按：弹出来的选项里「存到相册并打开微信扫一扫」'
        '会一步做到两件事，进扫码页点右上角「相册」选刚存的那张就能付。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '收款码下面多了一行提示「长按这里」，不用再自己猜能不能点；'
        '存下的图固定叫「朝暮Todo收款码」，在相册里一眼能认出来。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '弹窗里还能直接复制订单备注，付款时粘到「添加备注」里，不用再手抄那一串短码。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.10',
    date: '2026-12-06',
    title: '「检查更新」点一下就是真的去查',
    summary: '设置里这一行现在会告诉你是查过了、还是没查成：查成了就明说已是最新，'
        '有新版本就列出改了什么、包多大；没查成也会说清是没网还是服务器没响应。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '设置 →「检查更新」点一下就会重新问一次服务器，哪怕几分钟前刚自动查过也一样：'
        '有新版本先让你看改了什么、安装包多大，再决定下不下。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '这一行下面多了一句「上次检查：3 分钟前」，能确认后台的自动检查还在正常跑。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '没查成时不再只写一句「没查成功」：没连上网络、服务器没响应分开说，'
        '并且可以直接点「重试」。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '断网时如果之前查到过新版，仍然会把那个版本列出来，只是注明是上次查到的，'
        '不会让你以为刚查过。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.9',
    date: '2026-12-06',
    title: 'App 自己会查新版本了',
    summary: '不用再去官网翻有没有新版：打开 App 就知道，点一下直接下载覆盖安装，'
        '任务和专注记录都还在。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '首页顶部会出现一条「有新版本」的提示，写着这一版改了什么；'
        '点「去更新」直接打开下载页，不想看就点右边的叉，这一版不再打扰你。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '设置 →「检查更新」可以随时手动查一次：有新版会先告诉你改了什么、'
        '安装包多大，再决定下不下；已经是最新版也会明说。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '自动检查最多 6 小时一次，没网或查不到就安静略过，不弹窗、也不拖慢启动。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '查到的结果会存一份：断网时打开 App 也照样看得到「有新版本」，不用等联网。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.8',
    date: '2026-12-05',
    title: '注册不用再填服务器地址了',
    summary: 'App 内置了官方服务器：注册、登录、忘记密码、开通专业版默认都走它，'
        '新用户填个邮箱收验证码就能建号。自己搭过同步服务的，地址仍然能改。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '注册和登录页不再要求先填「服务地址」：默认连官方服务器，填邮箱、收验证码、'
        '设个密码就能建号，开通专业版也在同一台服务器上完成。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '原来那个「服务地址」收成了「服务器」一栏，默认只显示「官方服务器 · 不用改」；'
        '自己部署过同步服务的点开就能换成自己的地址，换完还有一颗「用回官方服务器」。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '界面里不显示那串地址：没换过服务器时，「服务器」一栏只写「官方服务器 · 不用改」，'
        '输入框留空就代表用它；只有自己填过地址才会看到自己那个。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '「忘记密码」也默认走官方服务器，新设备上不会再卡在「请先填写服务地址」这一步。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.7',
    date: '2026-12-05',
    title: '桌面悬浮小窗也能自己选排序了',
    summary: '小窗标题行右边多了一颗排序胶囊，点开在「时间 / 紧急程度 / 自定义」里选，'
        '卡片里的待办当场换顺序，和主窗口的列表用的是同一份设置。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        'Windows 悬浮小窗的标题行右侧多了一颗排序胶囊，上面写着当前用的是哪种排序；'
        '点开可以直接选「时间 / 紧急程度 / 自定义」，每种都带一句怎么排的说明。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '小窗的排序和主窗口列表共用一个设置：在小窗里换成「紧急程度」，回主窗口列表也是'
        '「紧急程度」，不用两处各调一次。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '逾期仍然固定排在今天上面——它们是欠着的；排序作用在「逾期」和「今天」各自内部。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.6',
    date: '2026-12-05',
    title: '桌面小组件可以自己选排序方式了',
    summary: '标题行里多了一颗小小的排序按钮，点一下在「时间 / 紧急 / 自定义」之间换；'
        '卡片上的待办当场按新顺序重排，App 列表用的是同一份排序，两边始终一致。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '桌面小组件标题行里多了一颗排序按钮，写着当前用的是哪种（时间 / 紧急 / 自定义）；'
        '点一下就换下一种，卡片上的待办当场按新的顺序重排，不用进 App 设置。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '在小组件上换了排序，回到 App 时列表也按同一种排序：两处共用一个设置，'
        '不会出现桌面按紧急、列表按时间这种对不上的情况。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '在 App 里点了排序之后，桌面小组件立刻跟着重排，不用等下一次刷新。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「添加小组件」时选择器里的预览也画上了这颗排序按钮，加之前就知道卡片长什么样。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.5',
    date: '2026-12-05',
    title: '设置页重新分组，深浅色能自己选',
    summary: '以前是一长串卡片从头排到尾，找个开关得逐行读；'
        '现在按「外观 / 待办 / 备份 / 设备 / 关于」分组，顶上一行小标题指路。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '设置页按用途分成「外观」「待办」「备份」「设备」「关于」五组，'
        '每组上方有一行小标题，从上往下扫一遍就知道东西在哪儿。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '新增「深浅模式」：可以选跟随系统、一直浅色或一直深色，'
        '不再只能跟着手机切。原来那行点了没反应的「外观」说明已经换掉。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '备份里的「上次备份时间」不再单独占一行，直接写在「导出到文件」下面，'
        '想看备份做得怎么样就看那一行；太久没备份仍会标红提醒。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「关于」里的版本号改成右侧直接显示，「设置 → 关于」下只留版本和更新日志两行。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.4',
    date: '2026-12-05',
    title: '桌面小组件能上下滑了，今天有几条一眼看清',
    summary: '以前一屏只露两三条，多出来的既看不到也翻不到；'
        '现在列表可以上下滑，标题旁直接写出「共 N 条」。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '桌面小组件的待办列表可以上下滑动了：今天和逾期的待办都能翻完，'
        '不再只显示最前面两三条，也不会出现最后一行被裁掉半截。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '小组件标题右侧直接写「共 N 条」，一眼知道今天到底有多少件事，'
        '不会因为一屏只看到两行就以为只有两件。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '点每行左边的圆圈更容易点中了（可点范围比以前大），按住一行时会有淡淡的'
        '高亮，能确认自己点的是哪条。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '在「添加小组件」的列表里，预览换成了卡片的实际样子和用法说明，'
        '加之前就知道它长什么样。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.3',
    date: '2026-12-05',
    title: '登录账号也能用网盘同步了',
    summary: '账号和「数据放哪儿」分开了：登录之后可以选官方服务器，也可以选自己的网盘。'
        '切换时会先把数据完整同步一遍再搬过去，不会漏，原来的那份也会保留。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '登录账号后，「云同步」页多了一行「数据去向」：点它就能在官方服务器和'
        '我的网盘之间切换，不用再翻到最底下的连接设置里找。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '切换同步方式时会先把现有数据完整同步一遍，再整份写到新位置；'
        '原来的那份会保留，但界面上会说明它从此不再更新。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '用账号登录时，网盘里的数据会放进以账号命名的独立文件夹，'
        '几个账号共用一个网盘也互不干扰，不会被别的账号的文件拖慢。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '网盘的地址和账号密码只需填一次：切到别的账号空间也能直接用，'
        '不用重复输入。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修好了「登录账号后用网盘，两台设备互相看不见对方改动」的问题：'
        '以前每台设备给同一个账号算出的网盘标识不一样，同步时会当成别的账号跳过。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.2',
    date: '2026-12-05',
    title: '网盘同步更省事：地址预填，改完很快自动上传',
    summary: '用网盘同步不用再专门跑到设置里点「立即同步」：改完任务十几秒内'
        '就会自己传上去，打开网盘页也会自动拉一次另一端的改动。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「用我的网盘」的地址默认填好坚果云，直接填账号密码就能用；'
        '用 Nextcloud、群晖、Alist 的把地址改掉即可。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '改完任务约十秒就会自动上传（原来要等四十五秒，感觉像没同步），'
        '普通使用不需要手动点「立即同步」。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '打开「用我的网盘」页面时会自动拉一次另一台设备的改动，'
        '页面上的「N 条待上传」也会实时更新。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '自动备份的恢复提示里不再写「这台手机」和「卸载前」：Windows 上会正常说成'
        '「这台设备」，退出账号切到空空间时也会覆盖到。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.1',
    date: '2026-12-05',
    title: '修好网盘同步「提示成功，网盘里却是空的」',
    summary: '之前点完同步会显示「已是最新」，网盘里却只有两个空文件夹，'
        '看不出到底是没传、还是本机没数据。现在本机没有数据也会写一份空文件，'
        '页面上直接写着这次要传多少条、来自哪个空间。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修好网盘同步提示成功、网盘里却没有数据文件的问题：本机一条数据都没有时'
        '也会写一份空的设备文件，网盘上能确认这台设备已经连上。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「用我的网盘」页面新增「这次要上传的数据」：直接显示有几条待办、'
        '几条专注记录，以及它们来自哪个空间。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '当前空间没有数据时会明说「同步只传当前空间的数据，先登录账号再同步」，'
        '不再让人对着空文件夹猜。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「测试连接」改成一步步验证：地址、账号密码、建目录、写文件，'
        '失败时会说清卡在哪一步；账号密码不对时会提示要用网盘的「应用密码」'
        '（坚果云这类网盘不是登录密码）。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '已经在网盘里建好的文件夹不会重复创建，某些网盘会因此误报「没有权限」。',
      ),
      ChangeItem(
        ChangeKind.fix,
        '换到另一个网盘（或换了同步目录）后，第一次同步不会因为「上次传过」'
        '而跳过上传：每次同步都会先确认网盘上还有本机的数据文件。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.19.0',
    date: '2026-12-05',
    title: '新增「用我的网盘同步」，不用再部署服务器',
    summary: '除了登录账号，现在也可以把待办直接存进你自己的网盘：'
        '坚果云、Nextcloud、群晖这类支持 WebDAV 的都行。手机和电脑填同一个'
        '地址就能共用一份，不需要任何服务端。原来的账号同步一点没变，'
        '两种方式在「云同步」页自己选。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '云同步页多了一条「用我的网盘（WebDAV）」：填上网盘地址、账号、密码'
        '和一个目录就能同步，不用登录、也不用部署服务器。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '网盘同步同样会把多台设备的改动合到一起：同一条谁后改听谁的；'
        '彻底删掉的任务不会因为另一台设备还留着旧数据又冒出来。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '笔记里的图片也会跟着传进网盘，换设备打开笔记时自动取回，'
        '不需要重新插一遍图。',
      ),
      ChangeItem(
        ChangeKind.feature,
        '网盘上每台设备各存一个数据文件，互不覆盖；文件是压缩过的，'
        '几千条待办通常只有几十 KB，网盘里好找也好清理。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '两种同步方式可以来回切换：各存各的配置，切回来不用重新登录、'
        '也不用重新填网盘密码。',
      ),
      ChangeItem(
        ChangeKind.improve,
        '网盘同步的自动上传会攒一会儿再传（约 45 秒一次），'
        '不会你每敲一个字就往网盘写一整份文件。',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.18.2',
    date: '2026-12-05',
    title: '修好桌面小组件「点了没反应」和行数不对',
    summary: '部分手机桌面不支持系统的一键添加，之前只提示「点确认」会让人对着'
        '不存在的弹窗干等；现在把手动添加的步骤直接写出来。同时修好了'
        '卡片底部空一大块、行数被裁，以及在桌面上勾掉的任务 App 里不同步的问题。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '点「桌面小组件」时，除了请求系统一键添加，还会直接给出'
        '「长按桌面 → 小组件 → 朝暮Todo」的手动步骤；'
        '小米、华为等桌面不弹确认框时也能照着加上',
      ),
      ChangeItem(
        ChangeKind.fix,
        '小组件按卡片实际高度算行数：不再出现「底下空一大块」或者'
        '「最后一行只露半截」，刷新几次也不会重复叠行',
      ),
      ChangeItem(
        ChangeKind.fix,
        '在桌面上勾掉的任务，回到 App 会立刻同步；之前界面可能还停在勾选前',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.18.1',
    date: '2026-12-05',
    title: '桌面版收缩成置顶小窗，随时看今天的待办',
    summary: '托盘菜单或设置里点一下「悬浮小窗」，窗口就变成一块永远在最前面的小卡片；'
        '点圆圈直接完成，点标题回到那一天。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '桌面版新增「悬浮小窗」：窗口缩成一块小卡片，去掉标题栏、永远置顶、'
        '不占任务栏，可以拖到屏幕任意角落',
      ),
      ChangeItem(
        ChangeKind.feature,
        '卡片里列今天和逾期的待办：点左侧圆圈直接完成，点标题回到主窗口并跳到那一天；'
        '右上角的还原按钮（或托盘菜单里的「打开」）变回正常窗口',
      ),
      ChangeItem(
        ChangeKind.improve,
        '托盘菜单新增「悬浮小窗 / 退出悬浮小窗」，设置页的桌面区块里也加了开关；'
        '按 Ctrl+Shift+F 随时切换',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.18.0',
    date: '2026-12-05',
    title: '桌面小组件：不打开 App 也能看到今天的待办',
    summary: '在「设置 → 桌面小组件」点一下就能添加到桌面；'
        '卡片列出今天和逾期的待办，点圆圈直接完成，点标题打开那一天。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '新增「今日待办」桌面小组件：在桌面上直接看待办，不用先打开 App；'
        '卡片可以拉高，能放几行就显示几行',
      ),
      ChangeItem(
        ChangeKind.feature,
        '在桌面上点左侧圆圈就能完成一条待办；重复任务会在下次回到 App 时'
        '自动补上「下一次」，不会因为是在桌面勾的就断掉',
      ),
      ChangeItem(
        ChangeKind.feature,
        '点小组件里的某条待办，会直接跳到它所在的那一天；'
        '点卡片空白处回到今天的首页',
      ),
      ChangeItem(
        ChangeKind.improve,
        '小组件跟随系统深浅色：逾期任务标红，高/中/低优先级的圆圈颜色'
        '和 App 内一致',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.17',
    date: '2026-12-04',
    title: 'PDF 排版更清爽，文件名也不再带前缀',
    summary: '去掉页眉里重复的任务标题，文件名从「qingdan-note-」简化成'
        '「标题-日期」；正文的行距、间距和长截图也都重新调过。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '导出的 PDF 去掉页眉里的任务标题，第二页起顶部直接接正文；'
        '页码保留在右下角',
      ),
      ChangeItem(
        ChangeKind.improve,
        'PDF 和 Markdown 的文件名简化成「标题-日期.pdf」，不再带 '
        'qingdan-note- 前缀；标题为空时用「笔记」',
      ),
      ChangeItem(
        ChangeKind.improve,
        'PDF 正文行距、段落间距放宽，标题层级更分明，引用、代码块、表格的'
        '内边距更舒展；手机长截图按正文宽度铺满、分页显示，不再缩成小小一条',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.16',
    date: '2026-12-04',
    title: '笔记可以直接导出 PDF 了',
    summary: '以前只能导出 .md，想发 PDF 还得自己找工具转；现在笔记页的「导出」里'
        '多了一项，App 里直接排好版，笔记里的图片也会一起带进去。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '笔记页「导出」菜单新增「导出为 PDF」：A4 版式，标题、日期、段落、'
        '任务清单、表格、代码块、引用都按笔记里的结构排版，图片会嵌进 PDF；'
        '第二页起页眉带任务标题，页脚有页码',
      ),
      ChangeItem(
        ChangeKind.improve,
        'PDF 文件名沿用「qingdan-note-标题-日期.pdf」，和导出的 .md 放在一起好找；'
        '图片缺失时会在原位置留一个占位框，不影响其它内容',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.15',
    date: '2026-12-04',
    title: '回车换行更可靠，链接处打字不再错位',
    summary: '编辑笔记时，个别输入法会把回车当成「完成」，按下去既不换行也不提醒；'
        '这次把「回车 = 换行」明确告诉输入法，并补了一层兜底。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '回车换行更可靠：显式告诉输入法回车就是换行；遇到仍把回车当「完成」的输入法，'
        '会自动补一个换行并保持输入框焦点，不用退出再点一次',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修掉笔记里带链接（`[文字](地址)`）时输入错位的问题：'
        '以前编辑区只给链接文字留位置，后面打字、回车会插到别的地方',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.14',
    date: '2026-12-04',
    title: '笔记能带走了，编辑和预览也不再跳回顶部',
    summary: '以前笔记写好只能留在 App 里，想拿出来只能手动一段段复制；'
        '现在右上角能直接复制 Markdown 或另存为 .md，标题和日期也一并带上。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '笔记页右上角新增「导出」菜单：可以复制 Markdown，也可以另存为 .md 文件；'
        '导出的文档带着任务标题、安排日期、优先级和导出时间，正文原样保留。'
        '笔记里的图片不会跟着导出，存完会提示一句',
      ),
      ChangeItem(
        ChangeKind.fix,
        '在编辑和预览之间来回切换时，会停在刚才看到的位置，不再每次都跳回笔记顶部',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.13',
    date: '2026-12-04',
    title: '换账号不再把两个账号的数据混在一起',
    summary: '以前全机只有一个数据抽屉，退出再登录另一个账号，两边的任务会混在同一个'
        '列表里，没传完的改动还会跟着新账号上传。现在每个账号有自己的抽屉，各存各的。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '新增「空间」：不登录时是本机空间，登录后切到该账号的独立空间；'
        '换账号后只看到这个账号自己的任务、专注记录和笔记',
      ),
      ChangeItem(
        ChangeKind.improve,
        '每个账号的同步配置、自动备份、笔记图片各存各的；'
        '备份目录「文档/朝暮Todo」里按账号分子文件夹，本机数据放在「本机」文件夹',
      ),
      ChangeItem(
        ChangeKind.improve,
        '设置 → 云同步里能看到当前在哪个空间，也能切回之前登录过的账号',
      ),
      ChangeItem(
        ChangeKind.feature,
        '登录一个还没有数据的账号时会先问一句「本机空间的数据要不要带进来」：'
        '先看清有多少条、最近改了哪些，再决定搬不搬；同一条记录不会重复。'
        '设置页里也能随时再搬，并可勾选「搬完清空本机空间」',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修掉「退出登录再登录另一个账号，没上传的改动被推到新账号」的问题：'
        '没传完的改动现在留在这个账号自己的空间里',
      ),
      ChangeItem(
        ChangeKind.improve,
        '老版本升级后数据原地保留；老的自动备份仍然能读回来',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.12',
    date: '2026-12-04',
    title: '专业版不再显示「还剩几天」，直接看到期日',
    summary: '原来「专业版 · 剩余 90 天」这一整天都不动，容易让人以为天数没扣；'
        '现在改成显示具体到期日期，哪天到期一眼就能看到。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '设置页、云同步账号卡、开通专业版页里的「专业版 · 剩余 N 天」'
        '统一改成「专业版 · 有效期至 + 具体日期」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '快到期时账号卡徽章直接显示「03-03 到期」，红色提醒保持不变',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.11',
    date: '2026-12-03',
    title: '付过的款，开通页不再装作没发生过',
    summary: '付完款退出页面再进来，会看到「已付款 · 等待确认」，而不是一片空白加'
        '「账号还没开通」；核销之后进页面也能立刻看到已开通。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「开通专业版」页重新进入时会带回还没结的订单：已经点过「我已付款」的'
        '显示「已付款 · 等待确认」和订单号，还没付的显示待付款短码，'
        '不再一律显示「账号还没开通」',
      ),
      ChangeItem(
        ChangeKind.fix,
        '核销之后进入开通页会主动向服务端对一次状态，'
        '本地缓存还停在「未开通」时也会显示已开通',
      ),
      ChangeItem(
        ChangeKind.improve,
        '已提交的订单不再显示「重新生成订单」按钮，也不会再提示「30 分钟内有效」',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.10',
    date: '2026-12-03',
    title: '删掉的待办，不会再被「一下拉」找回来',
    summary: '之前删完马上同步，云端还留着删除前的旧版本，会把刚删掉的待办写回列表；'
        '现在本地刚做的改动永远优先，等它推上去再说。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修掉「删掉一条待办后立刻下拉同步，这条待办又回到列表」的问题：'
        '同步时不再拿云端的删除前旧版本覆盖本地刚做的删除',
      ),
      ChangeItem(
        ChangeKind.fix,
        '回收站里彻底删除的任务，同步时也不会被云端留下的旧版本带回来',
      ),
      ChangeItem(
        ChangeKind.improve,
        '刚做过的修改还没推上云端时，下拉同步以本地为准；'
        '联网后照常把这次修改传给其他设备',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.9',
    date: '2026-12-03',
    title: '每日遗留提醒，不再被「看不见的首页」偷偷用掉',
    summary: '之前停在日历、专注或别的页面上过夜，第二天的提醒会不声不响地消失；'
        '现在只有首页真的出现在眼前，才算今天提醒过。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修掉「昨天有 N 条待办尚未完成」偶尔整天不出现的问题：'
        '停在日历、专注、统计、设置页（或被别的页面盖住）时，'
        '首页其实还在后台跟着换日期，之前会把当天这次提醒提前用掉',
      ),
      ChangeItem(
        ChangeKind.improve,
        '现在切回首页、或关掉压在上面的页面时，提醒会当场补出来，'
        '并照旧一天只提醒一次',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.8',
    date: '2026-12-03',
    title: '注册不再要邀请码，开通状态一眼看清',
    summary: '注册只用邮箱验证码；新账号默认没开通云同步，但本机待办照常能用。'
        '朋友给的兑换码可以是 7 天、30 天，也可以是永久。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '注册不再需要邀请码：填邮箱、收验证码就能建账号',
      ),
      ChangeItem(
        ChangeKind.improve,
        '新账号默认没有云同步时长，但记待办、专注、统计都不受影响；'
        '设置页和云同步页会写清「账号未开通」，不再误报成败',
      ),
      ChangeItem(
        ChangeKind.feature,
        '兑换码支持永久：兑换后账号卡显示「专业版 · 永久」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '开通入口按状态换文案：没开通过叫「开通专业版」，到期后叫「续费」，'
        '永久账号会提示不用再兑',
      ),
      ChangeItem(
        ChangeKind.improve,
        '未开通的账号点同步时直接写「账号未开通」，不再报成同步失败',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.7',
    date: '2026-12-03',
    title: '设置页只留能改的项',
    summary: '桌面端那两条只能看、不能改的说明删掉了，快捷键提示改放到托盘菜单里。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '设置页桌面端只剩「开机自启」这一个开关，'
        '「全局快捷键」和「关闭窗口」两条纯说明已经去掉',
      ),
      ChangeItem(
        ChangeKind.improve,
        '想不起快捷键时，右键点托盘图标，「打开朝暮Todo」后面就写着 Ctrl+Shift+Space',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.6',
    date: '2026-12-03',
    title: '设置页重新分了组：账号在前，系统集成靠后',
    summary: '把和「这台设备怎么跑」有关的东西往下挪，第一屏只留账号、外观和日常开关。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '设置页自上而下改成：账号、外观和每日提醒、数据备份、系统集成、关于',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「系统日历」「开机自启」「全局快捷键」「关闭窗口」挪到数据之后、关于之前，'
        '平时不用调的东西不用再占着前两屏',
      ),
      ChangeItem(
        ChangeKind.fix,
        '「关闭窗口」的图标原来是一条横线，看着像列表符号，换成了向下的箭头',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.5',
    date: '2026-12-03',
    title: '账号挪到了设置页最上面',
    summary: '和大多数 App 一样，进「设置」第一眼就是账号：登录了显示账号名，'
        '没登录就摆一个「登录」，不用再往下滑找云同步。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「设置」页最上面新增账号卡：已登录时显示头像和账号名，'
        '同步中、等待上传、上次同步失败都会直接写在卡片上',
      ),
      ChangeItem(
        ChangeKind.improve,
        '没登录时卡片只留一行「不登录也能离线使用」加一个「登录」按钮，'
        '点一下直接到登录框，不用先进云同步页',
      ),
      ChangeItem(
        ChangeKind.improve,
        '点卡片本身仍然进云同步页；原来排在中间的「云同步」那一项已经合并进这张卡',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.4',
    date: '2026-12-03',
    title: '开通专业版可以直接扫码付款了',
    summary: '以前只有兑换码，还得先找你要码。现在「设置 → 云同步 → 开通 / 续费」'
        '里选月付或年付，直接扫收款码付款，付完回页面点一下就会自动开通。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '新增「开通专业版」页：选月付 / 年付 → 扫码付款 → 填订单号 → 点「我已付款」',
      ),
      ChangeItem(
        ChangeKind.feature,
        '付款后不用反复退出重进：页面会自己盯着订单，确认到账后直接变成「已开通」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '兑换码入口挪到了同一个页面（「有兑换码？」），买单次卡密的人还从这里进',
      ),
      ChangeItem(
        ChangeKind.improve,
        '价格和收款码都由服务端下发：以后调价、换收款码都不用更新 App',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.3',
    date: '2026-12-03',
    title: '用官方同步要订阅了，自己搭服务器照旧免费',
    summary: '云同步分两条路：自己部署同步服务器的人继续免费用，'
        '不想折腾、直接用官方服务器的，注册后先送 14 天，之后按月订阅。'
        '到期也不会锁住你的数据，随时能把待办全部下载下来。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '新注册的账号送 14 天专业版，到期前都能正常同步',
      ),
      ChangeItem(
        ChangeKind.feature,
        '「设置 → 云同步」的账号卡上会显示「专业版 · 剩余 N 天」，'
        '只剩 7 天以内时变成醒目的红色',
      ),
      ChangeItem(
        ChangeKind.feature,
        '账号卡新增「续费 / 兑换码」：买到兑换码后填进去立刻开通，剩余天数往后顺延',
      ),
      ChangeItem(
        ChangeKind.improve,
        '到期后仍然可以下载云端数据、也能导出备份，只是新的改动不再上传；'
        '续费后剩下没上传的改动会自动补上',
      ),
      ChangeItem(
        ChangeKind.improve,
        '自己部署同步服务器的人不受影响：不显示订阅、不限制同步，和以前完全一样',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.2',
    date: '2026-12-02',
    title: '电脑上切回来就能看到另一台设备的改动',
    summary: '之前电脑端只在启动时拉一次，Windows 上从别的程序切回窗口不会触发，'
        '所以手机上删了任务、电脑上怎么切都没反应，非得去设置里点「立即同步」。'
        '现在切回窗口、切换页面都会自动拉一次。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '电脑上从别的程序切回窗口时自动同步，手机上删除或新增的待办切回来就能看到',
      ),
      ChangeItem(
        ChangeKind.improve,
        '切换「首页 / 日历 / 专注 / 统计 / 设置」也会顺手拉一次，窗口一直开着也能跟上另一台设备',
      ),
      ChangeItem(
        ChangeKind.improve,
        '自动拉取的冷却时间从 30 秒缩短到 8 秒，连续切换几次不会再被全部跳过',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.1',
    date: '2026-12-02',
    title: '图片还在路上时，不再说它「缺失」',
    summary: '换设备、重装后打开带图片的笔记，图片要先从云端取回来。'
        '以前取回的过程中会先显示「图片缺失」，看着像图坏了；'
        '现在会说「正在取回图片…」，真取不回来才提示缺失。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '打开带图片的笔记时，图片下载完成前显示「正在取回图片…」和小转圈，不再一上来就写「图片缺失」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '只有确实没取到（云端没有或网络失败）才显示「图片缺失」，一眼能分清是慢了还是真没了',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.17.0',
    date: '2026-12-02',
    title: '笔记里的图片也会跟着云同步了',
    summary: '以前换设备或重装之后，笔记正文回来了、图片却全是「图片缺失」。'
        '现在图片会传到云端，在另一台设备上打开同一篇笔记时逐张取回。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '笔记里的图片会跟着云同步：换设备、重装后打开旧笔记，图片能重新取回来',
      ),
      ChangeItem(
        ChangeKind.feature,
        '设置 → 云同步 新增「笔记图片」：显示还有几张没传上去，也能手动点「立即上传」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '打开笔记时正文立刻显示，图片逐张补上，不用等全部下载完才能看文字',
      ),
      ChangeItem(
        ChangeKind.improve,
        '上传失败会自己退避重试、不弹窗打断；服务端版本较旧时会静默关闭图片同步，不报错',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.23',
    date: '2026-12-02',
    title: '打开 App 就会同步，不用再进设置点',
    summary: '以前只有从后台切回前台才会去拉另一台设备的改动，直接把 App 打开'
        '（冷启动）反而什么都不做，所以总觉得「手机没同步」。现在启动时也会'
        '同步一次，首页还能下拉手动刷新。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '电脑上刚加的待办，手机打开 App 就能看到，不用再进「设置 → 云同步」手动点「立即同步」',
      ),
      ChangeItem(
        ChangeKind.fix,
        '修复冷启动后第一次切回前台不生效的问题：以前要切两次前后台才会拉取',
      ),
      ChangeItem(
        ChangeKind.improve,
        '首页下拉刷新会立刻同步一次：前台一直开着时想看另一台设备的改动，不用切后台',
      ),
      ChangeItem(
        ChangeKind.improve,
        '自动上传从打开 App 起就生效，不用先进一次设置页才开始同步',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.22',
    date: '2026-12-02',
    title: '恢复码取消了，忘记密码只认邮箱',
    summary: '恢复码抄丢了就找不回账号，一直是块心病。这次直接去掉：注册和绑定账号'
        '都要求先绑好邮箱，忘记密码统一用邮箱验证码重设。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「恢复码」正式停用：注册、绑定账号不再生成恢复码，账号安全页也去掉了「重新生成恢复码」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '忘记密码只走邮箱：登录页点「忘记密码」直接进邮箱找回，填邮箱、收验证码、设新密码',
      ),
      ChangeItem(
        ChangeKind.improve,
        '注册和绑定账号都必须填邮箱并验证；没绑上邮箱就真的找不回密码了',
      ),
      ChangeItem(
        ChangeKind.improve,
        '以前存着的恢复码不能再用来重设密码，请改用绑定邮箱；不确定绑没绑，去「账号安全」看一眼',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.21',
    date: '2026-12-02',
    title: '注册时先验证邮箱，建号再绑邮箱',
    summary: '「发送验证码」现在只往邮箱发码，不会提前创建账号或同步空间；'
        '填完邀请码点「注册并开通空间」才建号，验证码通过就顺手把邮箱绑上。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「发送验证码」只发码，不再提前创建账号',
      ),
      ChangeItem(
        ChangeKind.improve,
        '注册成功时自动绑定邮箱；注册失败不会留下任何账号',
      ),
      ChangeItem(
        ChangeKind.improve,
        '邀请码只显示「邀请码」，不再标注用途',
      ),
      ChangeItem(
        ChangeKind.improve,
        '注册页去掉了解释流程的小字，表单更干净',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.20',
    date: '2026-12-02',
    title: '账号可以注销了，云端同步空间一起删掉',
    summary: '以前建了账号就多一份同步空间，却没有入口能把它删掉。现在「账号安全」里'
        '多了一个注销账号：输入密码确认后，账号和它的云端空间一起清掉，本机任务不受影响。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '「设置 → 云同步 → 账号安全」新增「注销账号」：输入账号密码确认后，账号和它的云端同步空间一起删除',
      ),
      ChangeItem(
        ChangeKind.improve,
        '注销只删自己的那份同步空间，别的账号和空间不受影响；本机任务、专注记录都还在，只是不再同步',
      ),
      ChangeItem(
        ChangeKind.improve,
        '注销后用户名立刻释放，可以重新注册同名账号；其他设备会自动退出，需要重新登录',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.19',
    date: '2026-12-02',
    title: '注册改成「填邮箱 → 收验证码 → 完成」',
    summary: '注册页把邮箱改成必填，验证码直接在页面里填，不用再等注册完弹窗验证；'
        '也不会再出现「账号建好了、邮箱却没绑上」的中间状态。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '注册页邮箱改成必填：上面填邮箱，下面就是验证码框和「发送验证码」按钮',
      ),
      ChangeItem(
        ChangeKind.feature,
        '点「发送验证码」会先创建账号，把 6 位码发到邮箱；填好码点「完成注册」即可',
      ),
      ChangeItem(
        ChangeKind.improve,
        '验证码 60 秒内不能重复发送，按钮上直接显示倒计时',
      ),
      ChangeItem(
        ChangeKind.improve,
        '账号创建后用户名和密码会锁定，避免改了之后和已建账号对不上',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.18',
    date: '2026-12-02',
    title: '修好注册时邮箱验证码发不出去',
    summary: '上一版注册时填了邮箱，点「注册」会弹「邮箱验证码没发出去」——'
        '其实账号已经建好了，只是 App 拿旧凭据去请求，验证码那一步被服务端挡了回来。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '注册时填了邮箱、点「注册」却提示邮箱验证码没发出去的问题修好了；'
        '现在注册完会正常弹出输入验证码，验证通过邮箱就绑上了',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.17',
    date: '2026-12-02',
    title: '云同步页去掉图标，排版更干净',
    summary: '上一版这一页有不少圆形图标做点缀，看着反而乱。现在全部换成纯文字：'
        '状态用左侧一条细色条表示，列表项不再带图形，靠字号和留白分层。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '云同步页去掉所有装饰图标：账号卡、状态条、按钮里都只留文字',
      ),
      ChangeItem(
        ChangeKind.improve,
        '同步状态改成卡片左侧一条细色条：绿色正常、红色失败，不靠图标也能一眼分出状态',
      ),
      ChangeItem(
        ChangeKind.improve,
        '卡片改成无投影的浅色分层、圆角统一；同时去掉了原来那圈很重的阴影',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「同步码」的显示/隐藏换成文字按钮，不再是眼睛图标',
      ),
      ChangeItem(
        ChangeKind.improve,
        '注册时的「邀请码」不再标「可选」：服务端开了邀请制就必须填，'
        '一个码只能创建一份同步空间',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.16',
    date: '2026-12-02',
    title: '云同步页只看账号密码',
    summary: '以前一进云同步就是服务地址、同步码、设备名称三个输入框，'
        '看着像在配服务器。现在只剩「登录」和「注册」两个按钮：登录同一个账号，'
        '手机和电脑就是同一份待办。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「设置 → 云同步」改成账号优先：没登录时只有「登录账号」「注册新账号」两个按钮，'
        '不再一上来就要填服务地址和同步码',
      ),
      ChangeItem(
        ChangeKind.improve,
        '登录后这一页就显示你的账号名和同步状态，可以直接点「立即同步」'
        '「账号安全」「退出登录」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '服务地址、同步码、配对二维码都收进了最下面的「连接设置」折叠区，'
        '默认看不见；老用户和自建服务的人照样找得到',
      ),
      ChangeItem(
        ChangeKind.improve,
        '不用再给设备起名字：第一次连接时自动用一个（比如「Android 手机」）',
      ),
      ChangeItem(
        ChangeKind.improve,
        '用旧同步码连着的设备会直接提示「给这台设备绑一个账号」，'
        '绑完换手机就只要登录',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.15',
    date: '2026-12-02',
    title: '服务地址改成自己填',
    summary: '以前的安装包里内置了一个默认服务地址，点开通就能连上。'
        '现在 App 不再带任何地址：在「设置 → 云同步」里填你自己部署的'
        '服务地址，再登录或扫码。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「设置 → 云同步」不再内置默认服务地址，第一次用要先填自己部署的地址',
      ),
      ChangeItem(
        ChangeKind.improve,
        '登录、注册、邮箱找回、扫码加入都会用你填的地址；没填时会提示「请先填写服务地址」',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.14',
    date: '2026-12-02',
    title: '重装后第一次同步不会再报错了',
    summary: '重装或换设备后登录账号，如果本地刚好有一条还没推上去的改动，'
        '第一次「立即同步」会撞上数据库里的待上传队列，弹出一串 '
        'UNIQUE constraint failed。现在同步写库之前先清队列，'
        '触发器也换成了不会撞主键的写法。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复重装、换设备后登录账号，第一次同步报 sync_queue 主键冲突（SqliteException 1555）的问题',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.13',
    date: '2026-12-02',
    title: '删待办的提示会自己收掉了',
    summary:
        '上一版删完待办，底部那条「已移到回收站 · 撤销」会一直挂着不走，得点掉才干净。现在显示 4 秒就自己收起来，想反悔照样能点「撤销」。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '删除待办后的「已移到回收站」提示会在 4 秒后自动消失，不再一直占着屏幕底部；「撤销」按钮仍然可以点',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.12',
    date: '2026-12-01',
    title: '可以用邮箱找回密码了',
    summary: '绑了邮箱之后，忘记密码就用邮箱收验证码重设，不用再手抄恢复码。恢复码仍然保留，当作邮箱不可用时的后路。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '注册或绑定账号时可以填邮箱，验证通过后就能用邮箱找回密码',
      ),
      ChangeItem(
        ChangeKind.feature,
        '「忘记密码」新增「用邮箱验证码找回」：输入邮箱收 6 位码，重设密码并直接登录',
      ),
      ChangeItem(
        ChangeKind.feature,
        '新增「账号安全」页：绑定/更换邮箱、改密码、重新生成恢复码、退出登录都集中在这里',
      ),
      ChangeItem(
        ChangeKind.improve,
        '填了邮箱并验证成功后，注册完不再弹恢复码；没填邮箱才会弹，避免两个概念互相打架',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.11',
    date: '2026-12-01',
    title: '新建待办不用再点保存了',
    summary:
        '以前新建或编辑待办都要点一下底部按钮才存下来，写了一堆才发现一关就没了。现在边写边存：标题、备注、日期、重复、优先级改完就自动进库，直接退出也不会丢。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '新建和编辑待办时不用再点保存：标题、备注、日期、重复、优先级改完就自动保存，底部按钮换成「完成」，只负责关面板',
      ),
      ChangeItem(
        ChangeKind.improve,
        '不小心下滑关掉面板、按了返回键，已经写的内容也会照常保存；面板底部会提示「自动保存中 / 已自动保存」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '新建时第一条内容存下后就能点「写笔记」；把标题清空会把这条自动建出来的待办收回去，点「取消」则整条丢弃，回收站里不留残渣',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.10',
    date: '2026-12-01',
    title: '绑定账号也要输两次密码',
    summary: '以前只有注册和找回密码会让人输两遍，绑定账号只输一遍——可它本质上也是在新建账号，打错一次以后就只能靠恢复码救。现在统一成两次。',
    items: [
      ChangeItem(
        ChangeKind.improve,
        '「绑定账号」时密码要输两次，和注册账号一样，避免手滑打错',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.9',
    date: '2026-12-01',
    title: '恢复码丢了也能救回来',
    summary: '以前恢复码是唯一的后悔药，一丢就找不回账号。现在只要还有一台设备登录着，就能直接改密码、重新生成恢复码。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '云同步页新增「修改密码」：已登录的设备不用旧密码、也不用恢复码，直接设新密码',
      ),
      ChangeItem(
        ChangeKind.feature,
        '云同步页新增「重新生成恢复码」：之前那个没抄下来，点一下补一个新的，旧的同时作废',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「忘记密码」仍然保留：所有设备都掉线时，用注册或绑定时给的恢复码重设',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.8',
    date: '2026-12-01',
    title: '云同步改用账号登录了',
    summary:
        '以前换设备要手抄同步码，一断开就很难找回。现在注册一个账号就等于开通一份同步空间，手机和电脑登录同一个账号就自动对上；忘记密码还有恢复码兜底。',
    items: [
      ChangeItem(
        ChangeKind.feature,
        '「设置 → 云同步」新增账号登录：注册一个账号就是开通一份同步空间，手机、电脑登录同一个账号就同步同一份待办，不用再抄同步码',
      ),
      ChangeItem(
        ChangeKind.feature,
        '注册时会弹出一个恢复码，忘记密码全靠它重设；服务端不留副本，请当场抄下来或点复制',
      ),
      ChangeItem(
        ChangeKind.improve,
        '已经在用同步码的老用户：进云同步页点「绑定账号」，当前空间就归到账号下，本地任务和云端数据都不动',
      ),
      ChangeItem(
        ChangeKind.improve,
        '扫码从「接手同一个同步码」改成「扫码登录」：扫的那台设备会拿到属于自己的凭据，丢一台手机不影响其它设备',
      ),
      ChangeItem(
        ChangeKind.fix,
        '「退出登录」只清这台设备的连接状态，本地任务不受影响；以前断开后同步码找不回来的问题，登录账号就能重新接上',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.7',
    date: '2026-12-01',
    title: '切回 App 就能看到另一端的改动',
    summary: '以前在一台设备上加完任务，另一台必须手动点「立即同步」才拿得到；现在切回前台就会自动拉一次，30 秒内不会重复请求。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '电脑上加了任务，手机切回 App 就能看到，不用再手动点「立即同步」',
      ),
      ChangeItem(
        ChangeKind.improve,
        '回前台同步带 30 秒节流，来回切窗口不会反复发请求；同步失败仍只在设置页提示，不影响记任务',
      ),
    ],
  ),
  ChangelogEntry(
    version: '0.16.6',
    date: '2026-12-01',
    title: '手机上的云同步终于能连上了',
    summary: '之前正式版装到手机上，云同步一点就报「连接失败」——安装包缺了联网权限。现在补上，并且默认服务地址已内置，开通空间时不用再手填。',
    items: [
      ChangeItem(
        ChangeKind.fix,
        '修复手机端云同步一直提示「连接失败」：正式版安装包没有联网权限，装上这个版本就能正常连上',
      ),
      ChangeItem(
        ChangeKind.improve,
        '「设置 → 云同步」内置了默认服务地址，点「创建新的同步空间」不用先手输地址',
      ),
    ],
  ),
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
    summary:
        '之前备份只带笔记正文，卸载或换机后笔记里的图片会变成「图片缺失」。现在图片会自动存到「文档/朝暮Todo/attachments」，恢复时一起回来。',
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
