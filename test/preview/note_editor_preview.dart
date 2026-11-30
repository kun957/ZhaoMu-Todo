// 设计稿：待办备注改成 Markdown 笔记之后，界面大概长什么样。
//
//   flutter test test/preview/note_editor_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/note_*.png。
//
// 注意：这里**没有**动 lib/ 下的产品代码。下面几个页面是照着现有主题
// （AppTheme、NotoSansSC、Material 3 圆角规范）手搭的样张，只为了让方案
// 讨论有个具体的视觉参照：
//   note_01_now_sheet        现状——点开待办弹底部面板，备注框只有两三行高
//   note_02_detail_read      未来——全屏详情页，笔记以渲染后的样子呈现
//   note_03_detail_edit      未来——同一页切到编辑态，源码 + 语法标记压灰
//   note_04_insert_image     未来——点工具条「图片」后的三个来源
//   note_05_tile_compare     列表卡片：不处理 Markdown 与剥掉语法之后
//   note_06_detail_read_dark 深色下的渲染态
import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_editor_sheet.dart';
import 'package:todo/features/tasks/widgets/task_tile.dart';

final DateTime _today = DateTime(2026, 11, 19);

/// 笔记里贴的那张图。用 docs 里现成的截图，看着比灰方块真实。
Uint8List? _photo;

Future<void> _loadFonts() async {
  final loader = FontLoader(kAppFontFamily);
  for (final path in [
    'assets/fonts/NotoSansSC-Regular.ttf',
    'assets/fonts/NotoSansSC-Medium.ttf',
    'assets/fonts/NotoSansSC-SemiBold.ttf',
  ]) {
    final bytes = await File(path).readAsBytes();
    loader.addFont(
      Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
    );
  }
  await loader.load();
}

Future<ByteData?> _loadIconsFromSdk() async {
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    final file = File(
      '${dir.path}/bin/cache/artifacts/material_fonts/'
      'materialicons-regular.otf',
    );
    if (file.existsSync()) {
      final bytes = await file.readAsBytes();
      return ByteData.view(Uint8List.fromList(bytes).buffer);
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}

Future<void> _loadMaterialIcons() async {
  ByteData? data;
  for (final asset in const [
    'fonts/MaterialIcons-Regular.otf',
    'packages/material_ui/fonts/MaterialIcons-Regular.otf',
  ]) {
    try {
      data = await rootBundle.load(asset);
      break;
    } catch (_) {
      continue;
    }
  }
  data ??= await _loadIconsFromSdk();
  if (data == null) return;

  final loader = FontLoader('MaterialIcons');
  loader.addFont(Future.value(data));
  await loader.load();
}

Task _task({
  required String id,
  required String title,
  required String notes,
  DateTime? due,
  int priority = 1,
  bool done = false,
  double sortOrder = 1000,
  String recurrence = '',
}) {
  return Task(
    id: id,
    title: title,
    notes: notes,
    dueAt: due,
    priority: priority,
    done: done,
    deleted: false,
    sortOrder: sortOrder,
    createdAt: _today,
    updatedAt: _today,
    completedAt: done ? _today : null,
    recurrence: recurrence,
  );
}

/// 样张里用的那条笔记的 Markdown 原文。
///
/// 特意把笔记类应用真会写的语法都用上：小标题、粗体、行内代码、勾选清单、
/// 无序列表、图片、引用。
const String _noteSource = '''
## 现象

R3 机器在 **10:09 之前**会先掉到 40fps，然后才开始真正卡住；`trace` 里能看到主线程被 `binder` 阻塞。

- [x] 抓 trace
- [ ] 换回 R2 的固件对比
- [ ] 确认是不是低电量模式触发的

![trace 截图](attachments/6f2a.jpg)

> 结论先记着：跟滑窗大小无关，问题在特征点算子的降采样。
''';

/// 现状图里那条「老备注」——纯文本，没有 Markdown。
const String _plainNote = '''
帧率掉到 40fps，先抓 trace
10:09 之前必现，换固件再试''';

// ---------------------------------------------------------------------------
// 未来：全屏任务详情页（样张）
// ---------------------------------------------------------------------------

/// 全屏详情页的样张。
///
/// 结构就是方案里提的那套：大标题 + 一行元信息胶囊 + 占满剩余高度的笔记区，
/// 编辑态时底部多一条格式工具条。
class _NoteDetailPage extends StatelessWidget {
  const _NoteDetailPage({required this.task, required this.editing});

  final Task task;
  final bool editing;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        // 备注在弹层里，这一页只放笔记：标题写清楚，别和任务标题混在一起
        title: const Text('笔记'),
        leading: IconButton(
          onPressed: () {},
          icon: const Icon(Icons.arrow_back),
          tooltip: '返回',
        ),
        actions: [
          IconButton(
            onPressed: () {},
            icon: Icon(
              editing ? Icons.visibility_outlined : Icons.edit_outlined,
            ),
            tooltip: editing ? '预览' : '编辑',
          ),
          IconButton(
            onPressed: () {},
            icon: const Icon(Icons.more_horiz),
            tooltip: '更多',
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                _MetaRow(task: task),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Expanded(
            child: editing ? const _NoteEditor() : const _NoteRendered(),
          ),
          if (editing) const _FormatToolbar(),
        ],
      ),
    );
  }
}

/// 标题下面那排胶囊：日期、优先级、重复。点一下直接改，不必先进编辑态。
class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        const _Chip(
          icon: Icons.event_available_outlined,
          label: '今天',
        ),
        _Chip(
          dot: priorityColor(task.priority),
          label: '中优先级',
        ),
        const _Chip(
          icon: Icons.repeat,
          label: '每天',
        ),
        const _Chip(
          icon: Icons.checklist_rtl,
          label: '3 个子项',
          muted: true,
        ),
      ],
    );
  }
}

/// 小胶囊。背景用 surfaceContainerHighest 的半透明，和 App 里选择类控件一致。
class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    this.icon,
    this.dot,
    this.muted = false,
  });

  final String label;
  final IconData? icon;
  final Color? dot;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = muted ? scheme.onSurfaceVariant : scheme.onSurface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
            ),
          if (icon != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(icon, size: 14, color: fg),
            ),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              color: fg,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// 渲染态的笔记：只把样张要用的那几种块手搭出来。
class _NoteRendered extends StatelessWidget {
  const _NoteRendered();

  static const TextStyle _body = TextStyle(fontSize: 15, height: 1.6);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = _body.copyWith(color: scheme.onSurface);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ## 现象
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
              '现象',
              style: theme.textTheme.titleMedium?.copyWith(fontSize: 17),
            ),
          ),

          // 段落：粗体 + 两处行内代码
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'R3 机器在 '),
                TextSpan(
                  text: '10:09 之前',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const TextSpan(text: '会先掉到 40fps，然后才开始真正卡住；'),
                _code('trace', scheme),
                const TextSpan(text: ' 里能看到主线程被 '),
                _code('binder', scheme),
                const TextSpan(text: ' 阻塞。'),
              ],
            ),
            style: body,
          ),
          const SizedBox(height: 14),

          // 勾选清单
          _CheckLine(text: '抓 trace', done: true, style: body),
          _CheckLine(text: '换回 R2 的固件对比', done: false, style: body),
          _CheckLine(text: '确认是不是低电量模式触发的', done: false, style: body),
          const SizedBox(height: 16),

          // 图片：圆角、按宽度铺满、高度封顶。真实现里这里还要
          // cacheWidth + 点击全屏 + 加载/失败占位。
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.9),
                width: 0.8,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: _photo == null
                  ? Container(
                      height: 160,
                      color: scheme.surfaceContainerHighest,
                      alignment: Alignment.center,
                      child: const Text('图片'),
                    )
                  : Image.memory(
                      _photo!,
                      height: 160,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'trace 截图',
            style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
          ),
          const SizedBox(height: 16),

          // 引用块
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
              border: Border(left: BorderSide(color: scheme.primary, width: 3)),
              borderRadius:
                  const BorderRadius.horizontal(right: Radius.circular(8)),
            ),
            child: Text(
              '结论先记着：跟滑窗大小无关，问题在特征点算子的降采样。',
              style: body.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  static TextSpan _code(String text, ColorScheme scheme) => TextSpan(
        text: text,
        // 不用 monospace：中文 App 里等宽西文和汉字混排会很跳，而且测试环境
        // 没有这个字体族，会渲染成方块。用主题字体 + 底色区分就够清楚了。
        // 底色叠在 onSurface 上（而不是 surfaceContainerHighest），浅色/深色
        // 主题下都能看出层次。
        style: TextStyle(
          fontSize: 14,
          letterSpacing: 0.3,
          color: scheme.onSurfaceVariant,
          backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
        ),
      );
}

/// 一行勾选清单：方框 + 文字，勾掉的整体压灰并划线。
class _CheckLine extends StatelessWidget {
  const _CheckLine({
    required this.text,
    required this.done,
    required this.style,
  });

  final String text;
  final bool done;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2, right: 10),
            child: Icon(
              done ? Icons.check_box : Icons.check_box_outline_blank,
              size: 19,
              color: done ? scheme.primary : scheme.outline,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: style.copyWith(
                color: done ? scheme.onSurfaceVariant : scheme.onSurface,
                decoration: done ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 编辑态的笔记区：源码 + 语法标记压灰。
class _NoteEditor extends StatefulWidget {
  const _NoteEditor();

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final _MarkdownController _controller =
      _MarkdownController(text: _noteSource);
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        style: const TextStyle(fontSize: 15, height: 1.6),
        cursorColor: Theme.of(context).colorScheme.primary,
        decoration: const InputDecoration(
          hintText: '写点什么…支持 **粗体**、- [ ] 清单、![](图片)',
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          contentPadding: EdgeInsets.zero,
          isDense: true,
        ),
      ),
    );
  }
}

/// 源码着色：把 `**`、`#`、`- [ ]`、`` ` ``、`![]()` 这些标记压灰，
/// 正文保持正常色，`**粗体**` 里的字真的加粗。
///
/// 这是整个方案里最关键的一块——它决定了「源码模式」好不好看。真实现时
/// 这层会放进 lib/，并且必须处理中文输入法的 composing region（见下）。
class _MarkdownController extends TextEditingController {
  _MarkdownController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    // 输入法正在组合（打拼音还没上屏）时退回框架默认渲染：
    // 组合区本身带下划线，硬套语法正则会把拼音染成标记色，还会错位。
    // 宁可这几百毫秒没有着色，也不能让中文输入出问题。
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mark = base.copyWith(color: scheme.outline.withValues(alpha: 0.85));

    final spans = <InlineSpan>[];
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) spans.add(TextSpan(text: '\n', style: base));
      spans.addAll(_lineSpans(lines[i], base, mark, scheme));
    }
    return TextSpan(style: base, children: spans);
  }

  /// 一行：先认行首标记（标题 / 列表 / 引用），再扫行内的粗体、代码、图片、链接。
  List<InlineSpan> _lineSpans(
    String line,
    TextStyle base,
    TextStyle mark,
    ColorScheme scheme,
  ) {
    final out = <InlineSpan>[];
    var rest = line;
    var body = base;

    final heading = RegExp(r'^(#{1,6} )').firstMatch(rest);
    if (heading != null) {
      out.add(TextSpan(text: heading.group(1), style: mark));
      rest = rest.substring(heading.end);
      body = base.copyWith(
        fontWeight: FontWeight.w600,
        fontSize: (base.fontSize ?? 15) + 2,
      );
      _inline(rest, body, mark, scheme, out);
      return out;
    }

    final bullet =
        RegExp(r'^(\s*- \[[ xX]\] |\s*[-*+] |\s*\d+\. |>\s?)').firstMatch(rest);
    if (bullet != null) {
      out.add(TextSpan(text: bullet.group(1), style: mark));
      rest = rest.substring(bullet.end);
    }

    _inline(rest, body, mark, scheme, out);
    return out;
  }

  /// 行内：`**粗**`、`` `码` ``、`![](图)`、`[字](链)`。
  void _inline(
    String text,
    TextStyle base,
    TextStyle mark,
    ColorScheme scheme,
    List<InlineSpan> out,
  ) {
    final re = RegExp(
      r'\*\*(.+?)\*\*|`([^`]+)`|!\[([^\]]*)\]\(([^)]*)\)|\[([^\]]+)\]\(([^)]*)\)',
    );
    var last = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > last) {
        out.add(TextSpan(text: text.substring(last, m.start), style: base));
      }
      if (m.group(1) != null) {
        out.add(TextSpan(text: '**', style: mark));
        out.add(
          TextSpan(
            text: m.group(1),
            style: base.copyWith(fontWeight: FontWeight.w600),
          ),
        );
        out.add(TextSpan(text: '**', style: mark));
      } else if (m.group(2) != null) {
        out.add(TextSpan(text: '`', style: mark));
        out.add(
          TextSpan(
            text: m.group(2),
            style: base.copyWith(
              fontSize: (base.fontSize ?? 15) - 1,
              letterSpacing: 0.3,
              color: scheme.onSurfaceVariant,
              backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
            ),
          ),
        );
        out.add(TextSpan(text: '`', style: mark));
      } else if (m.group(3) != null) {
        // 图片在源码态里就是一串路径，整段压灰，别让它抢正文的视线
        out.add(TextSpan(text: m.group(0), style: mark));
      } else {
        out.add(
          TextSpan(
            text: m.group(5),
            style: base.copyWith(
              color: scheme.primary,
              decoration: TextDecoration.underline,
            ),
          ),
        );
      }
      last = m.end;
    }
    if (last < text.length) {
      out.add(TextSpan(text: text.substring(last), style: base));
    }
  }
}

/// 编辑态底部的格式工具条。
class _FormatToolbar extends StatelessWidget {
  const _FormatToolbar();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const items = <(IconData, String)>[
      (Icons.format_bold, '粗体'),
      (Icons.format_italic, '斜体'),
      (Icons.title, '标题'),
      (Icons.format_list_bulleted, '列表'),
      (Icons.checklist, '清单'),
      (Icons.format_quote, '引用'),
      (Icons.code, '代码'),
      (Icons.image_outlined, '图片'),
      (Icons.link, '链接'),
    ];
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant, width: 0.7),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              for (final (icon, label) in items)
                IconButton(
                  onPressed: () {},
                  icon: Icon(icon, size: 21),
                  tooltip: label,
                  visualDensity: VisualDensity.compact,
                  color: scheme.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 点工具条上的「图片」之后弹出来的来源选择。
class _InsertImageSheet extends StatelessWidget {
  const _InsertImageSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget item(IconData icon, String title, String subtitle) => ListTile(
          leading: Icon(icon, color: scheme.onSurfaceVariant),
          title: Text(title, style: const TextStyle(fontSize: 15)),
          subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
          onTap: () {},
        );

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('插入图片', style: theme.textTheme.titleMedium),
            ),
          ),
          item(Icons.photo_camera_outlined, '拍照', '拍完自动压缩再存进笔记'),
          item(Icons.photo_library_outlined, '从相册选', '可多选，长边缩到 1600px'),
          item(Icons.folder_open_outlined, '从文件选', '桌面端拖拽进编辑器也行'),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// main
// ---------------------------------------------------------------------------

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
    await _loadMaterialIcons();
    // 用 App 自己的截图当「笔记里贴的那张图」，比灰方块真实。
    // 挑横版的桌面截图：竖版手机截图按 cover 裁出来只剩一窄条，
    // 看着像笔记里又嵌了一个待办列表，容易误读。
    final file = File('docs/screenshots/windows-home.png');
    if (!file.existsSync()) {
      throw StateError(
        '找不到 ${file.absolute.path}（cwd=${Directory.current.path}）',
      );
    }
    _photo = await file.readAsBytes();
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  Widget wrap(Widget child, {bool dark = false}) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: child,
    );
  }

  Future<void> pumpPage(
    WidgetTester tester,
    Widget child, {
    bool dark = false,
    Size size = const Size(400, 860),
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(wrap(child, dark: dark));
    await tester.pumpAndSettle();
  }

  Future<void> captureGolden(WidgetTester tester, String name) async {
    try {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// 图片解码走的是真实异步调度，`pumpAndSettle` 不会等它——不预先解码
  /// 出来的 golden 里就只有一个占位框。这里用 `runAsync` 把图预热进
  /// ImageCache，后面的 `Image.memory` 用同一个 bytes 实例就能直接命中。
  Future<void> precachePhoto(WidgetTester tester) async {
    final bytes = _photo;
    if (bytes == null) return;
    final ctx = tester.element(find.byType(Scaffold));
    await tester.runAsync(() async {
      await precacheImage(MemoryImage(bytes), ctx);
    });
    await tester.pumpAndSettle();
  }

  Task noteTask() => _task(
        id: 't1',
        title: 'R3 卡顿 10:09 以前',
        notes: _noteSource,
        due: _today,
        priority: 1,
        recurrence: 'daily',
      );

  // ---- 现状：点开待办弹出的底部面板 ----
  testWidgets('preview: 现状——点开待办的面板', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        todayProvider.overrideWith((ref) => _today),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(400 * 2, 860 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final oldTask = _task(
      id: 't0',
      title: 'R3 卡顿 10:09 以前',
      notes: _plainNote,
      due: _today,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: wrap(
          Scaffold(
            appBar: AppBar(title: const Text('待办')),
            body: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final t in [
                  _task(
                    id: 'a',
                    title: '跟踪左右放在系统参数里面',
                    notes: '低敏的那种',
                    due: _today,
                  ),
                  _task(
                    id: 'b',
                    title: '把每台设备都改成滑窗偏移特征点算法',
                    notes: '',
                    due: _today,
                    sortOrder: 2000,
                  ),
                  oldTask,
                ])
                  TaskTile(task: t, onToggle: () {}, onTap: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 真的把产品里的编辑面板弹出来，遮罩、圆角、拖拽条都是真的
    unawaited(
      showModalBottomSheet<void>(
        context: tester.element(find.byType(Scaffold)),
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: SingleChildScrollView(
            child: TaskEditorPanel(task: oldTask),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await captureGolden(tester, 'note_01_now_sheet');
  });

  // ---- 未来：全屏详情页，笔记渲染态 ----
  testWidgets('preview: 全屏详情页——笔记渲染态', (tester) async {
    await pumpPage(tester, _NoteDetailPage(task: noteTask(), editing: false));
    await precachePhoto(tester);
    await captureGolden(tester, 'note_02_detail_read');
  });

  // ---- 未来：同一页的编辑态 ----
  testWidgets('preview: 全屏详情页——笔记编辑态', (tester) async {
    await pumpPage(tester, _NoteDetailPage(task: noteTask(), editing: true));
    await captureGolden(tester, 'note_03_detail_edit');
  });

  // ---- 未来：点「图片」之后 ----
  testWidgets('preview: 插入图片的三种来源', (tester) async {
    await pumpPage(tester, _NoteDetailPage(task: noteTask(), editing: true));
    unawaited(
      showModalBottomSheet<void>(
        context: tester.element(find.byType(Scaffold)),
        showDragHandle: true,
        builder: (_) => const _InsertImageSheet(),
      ),
    );
    await tester.pumpAndSettle();
    await captureGolden(tester, 'note_04_insert_image');
  });

  // ---- 列表卡片：处理 / 不处理 Markdown 的差别 ----
  testWidgets('preview: 列表卡片上不剥离语法会怎样', (tester) async {
    const rawNote = '## 现象\n'
        'R3 机器在 **10:09 之前**会先掉到 40fps，`trace` 里能看到主线程被阻塞。\n'
        '![trace 截图](attachments/6f2a.jpg)';
    final raw = _task(
      id: 'raw',
      title: 'R3 卡顿 10:09 以前',
      notes: rawNote,
      due: _today,
    );
    await pumpPage(
      tester,
      Builder(
        builder: (context) {
          final label = Theme.of(context).textTheme.bodySmall?.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w500,
              );
          return Scaffold(
            appBar: AppBar(title: const Text('列表卡片的备注预览')),
            body: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                  child: Text('现在：原样塞进一行', style: label),
                ),
                TaskTile(task: raw, onToggle: () {}, onTap: () {}),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 26, 4, 8),
                  child: Text('改成：剥掉语法、图片折成标记', style: label),
                ),
                TaskTile(
                  task: _task(
                    id: 'clean',
                    title: raw.title,
                    notes: _NotePreview.strip(rawNote),
                    due: _today,
                  ),
                  onToggle: () {},
                  onTap: () {},
                ),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    '剥完之后存成「现象 R3 机器在 10:09 之前会先掉到 40fps，'
                    'trace 里能看到主线程被阻塞。 [图片]」，卡片第二行就干净了。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    await captureGolden(tester, 'note_05_tile_compare');
  });

  // ---- 深色 ----
  testWidgets('preview: 全屏详情页——渲染态（深色）', (tester) async {
    await pumpPage(
      tester,
      _NoteDetailPage(task: noteTask(), editing: false),
      dark: true,
    );
    await precachePhoto(tester);
    await captureGolden(tester, 'note_06_detail_read_dark');
  });
}

/// 样张里用来演示「剥掉语法」的最小实现，只够画图。
class _NotePreview {
  const _NotePreview._();

  static String strip(String markdown) {
    var text = markdown;
    // 图片折成 [图片]，多张写 [图片×N]
    final images = RegExp(r'!\[[^\]]*\]\([^)]*\)');
    final count = images.allMatches(text).length;
    text = text.replaceAll(images, count > 1 ? ' [图片×$count] ' : ' [图片] ');
    text = text.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]*\)'),
      (m) => m.group(1)!,
    );
    text = text.replaceAll(RegExp(r'^\s*#{1,6}\s+', multiLine: true), '');
    text = text.replaceAll(
      RegExp(r'^\s*[-*+]\s+\[[ xX]\]\s*', multiLine: true),
      '',
    );
    text = text.replaceAll(RegExp(r'^\s*>\s?', multiLine: true), '');
    text = text.replaceAll(RegExp(r'^\s*[-*+]\s+', multiLine: true), '');
    text = text.replaceAll('**', '').replaceAll('~~', '').replaceAll('`', '');
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}
