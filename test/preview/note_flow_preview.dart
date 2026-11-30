// 设计稿（第二轮）：按「保留弹层 + 需要的人才展开进笔记页」重画的样张。
//
//   flutter test test/preview/note_flow_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/note_1*.png。
//
// 仍然**没有动 lib/ 下的产品代码**，全部是照现有主题手搭的样张。
//
//   note_11_sheet_plain    弹层：只有备注，右下角一个「写笔记」
//   note_12_sheet_with_note 弹层：备注照旧，下面多一条「笔记」入口（两者并存）
//   note_13_live_split     实时预览（手机）：上面写、下面同时变
//   note_14_live_wide      实时预览（桌面宽屏）：左边写、右边同时变
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';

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

const String _noteSource = '''
## 现象

R3 机器在 **10:09 之前**会先掉到 40fps，然后才开始真正卡住；`trace` 里能看到主线程被 `binder` 阻塞。

- [x] 抓 trace
- [ ] 换回 R2 的固件对比
- [ ] 确认是不是低电量模式触发的

![trace 截图](attachments/6f2a.jpg)

> 结论先记着：跟滑窗大小无关，问题在特征点算子的降采样。
''';

// ---------------------------------------------------------------------------
// 弹层 v2
// ---------------------------------------------------------------------------

/// 编辑弹层的样子。
///
/// [hasNote] 为 false 时备注就是个普通输入框，右下角多一个「展开为笔记」；
/// 为 true 时说明这条已经有 Markdown 笔记，输入框换成摘要卡片，
/// 免得把 `##`、`![](attachments/...)` 这些源码糊到用户脸上。
class _SheetV2 extends StatelessWidget {
  const _SheetV2({required this.hasNote});

  final bool hasNote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            decoration: const InputDecoration(hintText: '要做什么？'),
            style: theme.textTheme.titleMedium,
            controller: TextEditingController(text: 'R3 卡顿 10:09 以前'),
          ),
          const SizedBox(height: 12),
          // 备注永远在，而且是纯文本：它和笔记是两回事，有笔记也不代表备注没了。
          TextField(
            minLines: 2,
            maxLines: 4,
            controller: TextEditingController(text: '帧率掉到 40fps，先抓 trace'),
            decoration: const InputDecoration(hintText: '备注（可选）'),
          ),
          const SizedBox(height: 4),
          _NoteEntry(hasNote: hasNote),
          const SizedBox(height: 14),
          Text('日期', style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('今天'),
                selected: true,
                onSelected: (_) {},
              ),
              ChoiceChip(
                label: const Text('明天'),
                selected: false,
                onSelected: (_) {},
              ),
              ChoiceChip(
                label: const Text('收集箱'),
                selected: false,
                onSelected: (_) {},
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text('重复', style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('不重复'),
                selected: false,
                onSelected: (_) {},
              ),
              ChoiceChip(
                label: const Text('每天'),
                selected: true,
                onSelected: (_) {},
              ),
              ChoiceChip(
                label: const Text('工作日'),
                selected: false,
                onSelected: (_) {},
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              TextButton.icon(
                onPressed: () {},
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('删除'),
                style: TextButton.styleFrom(foregroundColor: scheme.error),
              ),
              const Spacer(),
              FilledButton(onPressed: () {}, child: const Text('保存')),
            ],
          ),
        ],
      ),
    );
  }
}

/// 笔记入口。
///
/// 没有笔记时是右下角一个「写笔记」的小按钮；已经有笔记时换成一条浅底的行，
/// 说明这条写过笔记（还带图 / 待勾的数量），点进去看。
///
/// 它和上面的备注框是**并列**的两个东西，不是二选一——有笔记不会把备注挤掉。
class _NoteEntry extends StatelessWidget {
  const _NoteEntry({required this.hasNote});

  final bool hasNote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (!hasNote) {
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () {},
          icon: const Icon(Icons.edit_note, size: 18),
          label: const Text(
            '写笔记',
            // 不能只靠 styleFrom(textStyle:) 改字号：那会整体替换 TextStyle，
            // 把主题里的 fontFamily 一起丢掉，中文就渲染成方块了。
            style: TextStyle(fontSize: 12.5, fontFamily: kAppFontFamily),
          ),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(0, 30),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      );
    }

    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: () {},
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
          child: Row(
            children: [
              Icon(Icons.description_outlined, size: 16, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                '笔记',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '1 张图 · 3 个待勾',
                  style: theme.textTheme.labelSmall?.copyWith(fontSize: 11),
                ),
              ),
              Icon(
                Icons.chevron_right,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 实时预览：编辑区和预览区同屏
// ---------------------------------------------------------------------------

/// 手机竖屏：上写、下看。上半是源码（带语法着色），下半是同步渲染的结果。
class _LiveSplitPage extends StatelessWidget {
  const _LiveSplitPage();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        leading: IconButton(
          onPressed: () {},
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          IconButton(
            onPressed: () {},
            icon: const Icon(Icons.more_horiz),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
            child: Text(
              'R3 卡顿 10:09 以前',
              style: theme.textTheme.headlineSmall,
            ),
          ),
          const SizedBox(height: 12),
          // 上半：源码
          Expanded(
            flex: 55,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: TextField(
                controller: _MarkdownController(text: _noteSource),
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(fontSize: 15, height: 1.6),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                  isDense: true,
                ),
              ),
            ),
          ),
          // 分割带，标明下半是预览
          Container(
            height: 26,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
              border: Border.symmetric(
                horizontal: BorderSide(
                  color: scheme.outlineVariant,
                  width: 0.6,
                ),
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 20),
                Icon(Icons.visibility_outlined,
                    size: 13, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(
                  '实时预览',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          // 下半：渲染结果
          Expanded(
            flex: 45,
            child: _MiniMarkdown(
              source: _noteSource,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              dense: true,
            ),
          ),
          const _FormatToolbar(),
        ],
      ),
    );
  }
}

/// 桌面宽屏：左边写、右边看。
class _LiveWidePage extends StatelessWidget {
  const _LiveWidePage();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () {},
                    icon: const Icon(Icons.arrow_back),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'R3 卡顿 10:09 以前',
                    style: theme.textTheme.titleMedium?.copyWith(fontSize: 18),
                  ),
                  const Spacer(),
                  Text(
                    '实时预览',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 左：源码
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 4, 12, 16),
                      child: TextField(
                        controller: _MarkdownController(text: _noteSource),
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        style: const TextStyle(fontSize: 15, height: 1.6),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.zero,
                          isDense: true,
                        ),
                      ),
                    ),
                  ),
                  // 中间竖线
                  VerticalDivider(
                    width: 1,
                    thickness: 0.8,
                    color: scheme.outlineVariant,
                  ),
                  // 右：渲染
                  Expanded(
                    child: _MiniMarkdown(
                      source: _noteSource,
                      padding: const EdgeInsets.fromLTRB(20, 4, 24, 16),
                    ),
                  ),
                ],
              ),
            ),
            const _FormatToolbar(),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 极简 Markdown 渲染（够画图用，不是产品实现）
// ---------------------------------------------------------------------------

/// 把 [source] 按行拆成块渲染出来。只支持样张里出现的语法。
class _MiniMarkdown extends StatelessWidget {
  const _MiniMarkdown({
    required this.source,
    required this.padding,
    this.dense = false,
  });

  final String source;
  final EdgeInsets padding;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = dense
        ? const TextStyle(fontSize: 13.5, height: 1.55)
        : const TextStyle(fontSize: 15, height: 1.6);
    final body = base.copyWith(color: scheme.onSurface);
    final gap = SizedBox(height: dense ? 7 : 12);

    final blocks = <Widget>[];
    for (final raw in source.split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        blocks.add(gap);
        continue;
      }
      if (line.trimLeft().startsWith('![')) {
        blocks.add(_image(scheme));
        continue;
      }
      if (line.trimLeft().startsWith('#')) {
        final level = line.trimLeft().split(' ').first.length;
        final text = line.trimLeft().substring(level).trim();
        blocks.add(Text(
          text,
          style: theme.textTheme.titleMedium?.copyWith(
            fontSize: (dense ? 14.5 : 17) + (level == 1 ? 2 : 0),
          ),
        ));
        continue;
      }
      if (line.trimLeft().startsWith('- [')) {
        final m = RegExp(r'^\s*-\s+\[([ xX])\]\s*(.*)$').firstMatch(line);
        if (m != null) {
          final done = m.group(1)!.toLowerCase() == 'x';
          blocks.add(_checkLine(m.group(2)!, done, body, scheme));
          continue;
        }
      }
      if (line.trimLeft().startsWith('- ')) {
        blocks.add(Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('·  ', style: body),
            Expanded(child: Text.rich(_inline(text: line.trimLeft().substring(2), base: body, scheme: scheme))),
          ],
        ));
        continue;
      }
      if (line.trimLeft().startsWith('>')) {
        blocks.add(Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            border: Border(left: BorderSide(color: scheme.primary, width: 3)),
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(6)),
          ),
          child: Text.rich(
            _inline(
              text: line.trimLeft().substring(1).trim(),
              base: body.copyWith(color: scheme.onSurfaceVariant),
              scheme: scheme,
            ),
          ),
        ));
        continue;
      }
      blocks.add(Text.rich(_inline(text: line, base: body, scheme: scheme)));
    }

    return SingleChildScrollView(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: blocks,
      ),
    );
  }

  Widget _image(ColorScheme scheme) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: _photo == null
              ? Container(
                  height: dense ? 76 : 150,
                  color: scheme.surfaceContainerHighest,
                )
              // 窄屏（分屏预览）固定高度留空间；宽屏按原始比例铺满，
              // 不然 16:9 的截图塞进 150 高的框里会被裁成一条。
              : dense
                  ? Image.memory(
                      _photo!,
                      height: 76,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    )
                  : Image.memory(
                      _photo!,
                      width: double.infinity,
                      fit: BoxFit.fitWidth,
                    ),
        ),
      );

  Widget _checkLine(
    String text,
    bool done,
    TextStyle body,
    ColorScheme scheme,
  ) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 8),
              child: Icon(
                done ? Icons.check_box : Icons.check_box_outline_blank,
                size: 17,
                color: done ? scheme.primary : scheme.outline,
              ),
            ),
            Expanded(
              child: Text(
                text,
                style: body.copyWith(
                  color: done ? scheme.onSurfaceVariant : scheme.onSurface,
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
          ],
        ),
      );

  /// 行内：`**粗**` 和 `` `码` ``。
  TextSpan _inline({
    required String text,
    required TextStyle base,
    required ColorScheme scheme,
  }) {
    final spans = <InlineSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
    var last = 0;
    for (final m in re.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(text: text.substring(last, m.start)));
      }
      if (m.group(1) != null) {
        spans.add(TextSpan(
          text: m.group(1),
          style: base.copyWith(fontWeight: FontWeight.w600),
        ));
      } else {
        spans.add(TextSpan(
          text: m.group(2),
          style: base.copyWith(
            color: scheme.onSurfaceVariant,
            backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
          ),
        ));
      }
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return TextSpan(style: base, children: spans);
  }
}

/// 源码着色，和第一轮那张编辑态一致。
class _MarkdownController extends TextEditingController {
  _MarkdownController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final mark = base.copyWith(color: scheme.outline.withValues(alpha: 0.85));

    final spans = <InlineSpan>[];
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) spans.add(TextSpan(text: '\n', style: base));
      spans.addAll(_lineSpans(lines[i], base, mark, scheme));
    }
    return TextSpan(style: base, children: spans);
  }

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
        out.add(TextSpan(
          text: m.group(1),
          style: base.copyWith(fontWeight: FontWeight.w600),
        ));
        out.add(TextSpan(text: '**', style: mark));
      } else if (m.group(2) != null) {
        out.add(TextSpan(text: '`', style: mark));
        out.add(TextSpan(
          text: m.group(2),
          style: base.copyWith(
            fontSize: (base.fontSize ?? 15) - 1,
            color: scheme.onSurfaceVariant,
            backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
          ),
        ));
        out.add(TextSpan(text: '`', style: mark));
      } else if (m.group(3) != null) {
        out.add(TextSpan(text: m.group(0), style: mark));
      } else {
        out.add(TextSpan(
          text: m.group(5),
          style: base.copyWith(
            color: scheme.primary,
            decoration: TextDecoration.underline,
          ),
        ));
      }
      last = m.end;
    }
    if (last < text.length) {
      out.add(TextSpan(text: text.substring(last), style: base));
    }
  }
}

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
        // 窄屏放不下 9 个图标就横向滚；宽屏让它们居中，不要贴着左边。
        child: Center(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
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

  Future<void> precachePhoto(WidgetTester tester) async {
    final bytes = _photo;
    if (bytes == null) return;
    final ctx = tester.element(find.byType(Scaffold).first);
    await tester.runAsync(() async {
      await precacheImage(MemoryImage(bytes), ctx);
    });
    await tester.pumpAndSettle();
  }

  // ---- 弹层：还没有笔记 ----
  testWidgets('preview: 弹层——只有备注，右下角「写笔记」', (tester) async {
    await pumpPage(
      tester,
      Scaffold(
        appBar: AppBar(title: const Text('待办')),
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            _fakeTile(
              title: '跟踪左右放在系统参数里面',
              notes: '低敏的那种',
            ),
            _fakeTile(title: '把每台设备都改成滑窗偏移特征点算法', notes: ''),
            _fakeTile(
              title: 'R3 卡顿 10:09 以前',
              notes: '帧率掉到 40fps，先抓 trace',
            ),
          ],
        ),
      ),
    );
    await _openSheet(tester, const _SheetV2(hasNote: false));
    await captureGolden(tester, 'note_11_sheet_plain');
  });

  // ---- 弹层：已经有笔记 ----
  testWidgets('preview: 弹层——备注照旧，下面多一条笔记入口', (tester) async {
    await pumpPage(
      tester,
      Scaffold(
        appBar: AppBar(title: const Text('待办')),
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            _fakeTile(
              title: '跟踪左右放在系统参数里面',
              notes: '低敏的那种',
            ),
            _fakeTile(
              title: 'R3 卡顿 10:09 以前',
              notes: 'R3 机器在 10:09 之前会先掉到 40fps…',
            ),
          ],
        ),
      ),
    );
    await _openSheet(tester, const _SheetV2(hasNote: true));
    await captureGolden(tester, 'note_12_sheet_with_note');
  });

  // ---- 实时预览：手机上下分屏 ----
  testWidgets('preview: 实时预览——手机上下分屏', (tester) async {
    await pumpPage(tester, const _LiveSplitPage());
    await precachePhoto(tester);
    await captureGolden(tester, 'note_13_live_split');
  });

  // ---- 实时预览：桌面左右分栏 ----
  testWidgets('preview: 实时预览——桌面左右分栏', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpPage(
      tester,
      const _LiveWidePage(),
      size: const Size(1080, 720),
    );
    await precachePhoto(tester);
    await captureGolden(tester, 'note_14_live_wide');
  });
}

/// 背景里那种「已经存在的待办卡片」，只为让弹层的上下文看着真。
Widget _fakeTile({required String title, required String notes}) {
  return Builder(
    builder: (context) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(kRadius),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 12, top: 1),
              child: Icon(
                Icons.radio_button_unchecked,
                size: 20,
                color: scheme.outline,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (notes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        notes,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

Future<void> _openSheet(WidgetTester tester, Widget content) async {
  final context = tester.element(find.byType(Scaffold));
  // showModalBottomSheet 返回的 Future 要等弹层关掉才完成，
  // 这里只负责把它打开并等动画走完，不能 await 整个 Future。
  unawaited(
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SingleChildScrollView(child: content),
    ),
  );
  await tester.pumpAndSettle();
}
