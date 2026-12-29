import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 编辑源码时用的「假装是笔记」控制器。
///
/// 它不做实时渲染（那是另一套东西），只把 Markdown 的标记字符压成浅灰、
/// 让 `**粗体**` 里的字真的加粗、把标题行放大一点。这样写的时候不用对着
/// 一堆纯文本，但斜杠星号都还在，排版语义一眼能看出来。
class MarkdownHighlightingController extends TextEditingController {
  MarkdownHighlightingController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    // 中文输入法正在组合（拼音还没上屏）时退回框架默认渲染：
    // 组合区自带下划线，硬套语法正则会把拼音染成标记色，还会错位。
    // 宁可这几百毫秒没有着色，也不能让中文输入出问题。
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
        // 链接：`[文字](地址)` 整段都要出现在 span 里，只把文字上色。
        // 之前这里只保留了文字、丢掉方括号和地址，span 比正文短一截，
        // 光标从链接处开始整体错位——打字看着正常，回车/删除却插错地方。
        final full = m.group(0)!;
        final label = m.group(5)!;
        out.add(TextSpan(text: '[', style: mark));
        out.add(
          TextSpan(
            text: label,
            style: base.copyWith(
              color: scheme.primary,
              decoration: TextDecoration.underline,
            ),
          ),
        );
        out.add(TextSpan(text: full.substring(label.length + 1), style: mark));
      }
      last = m.end;
    }
    if (last < text.length) {
      out.add(TextSpan(text: text.substring(last), style: base));
    }
  }
}

/// 对 [TextEditingController] 做 Markdown 编辑动作。
///
/// 全是纯字符串 + selection 操作：点一下按钮就在光标处包一层语法，
/// 不依赖富文本引擎，行为完全可预测。
class MarkdownEditing {
  const MarkdownEditing._();

  /// 任务清单行：可选缩进 + 列表标记 + `[ ]` / `[x]`。
  static final RegExp _taskItem =
      RegExp(r'^([ \t]*(?:[-*+]|\d+[.)])[ \t]+)\[([ xX])\]');

  /// 把正文里第 [occurrence] 个（从 0 数）任务清单项的勾选状态翻一下。
  ///
  /// 返回新的正文；序号越界或没找到时返回 null。编号方式和 `NoteView`
  /// 一致：按正文顺序数，只有真的是 `- [ ]` / `- [x]` 的行才占号，
  /// 这样预览里点第几颗框、改的就是源码里第几行。
  static String? toggleChecklist(String source, int occurrence) {
    final lines = source.split('\n');
    var seen = 0;
    for (var i = 0; i < lines.length; i++) {
      final match = _taskItem.matchAsPrefix(lines[i]);
      if (match == null) continue;
      if (seen++ != occurrence) continue;
      final checked = match.group(2)!.toLowerCase() == 'x';
      // matchAsPrefix 从行首匹配，start 恒为 0；前缀原样保留（含缩进）。
      lines[i] = '${match.group(1)}[${checked ? ' ' : 'x'}]'
          '${lines[i].substring(match.end)}';
      return lines.join('\n');
    }
    return null;
  }

  /// 用 [before] / [after] 包住选区（没选区就插入一对空标记，光标落中间）。
  static void wrap(TextEditingController c, String before, String after) {
    final value = c.value;
    final sel = value.selection;

    if (!sel.isValid) {
      final text = value.text;
      c.value = value.copyWith(
        text: '$text$before$after',
        selection: TextSelection.collapsed(offset: text.length + before.length),
        composing: TextRange.empty,
      );
      return;
    }

    final selected = sel.textInside(value.text);
    final newText = value.text.replaceRange(
      sel.start,
      sel.end,
      '$before$selected$after',
    );
    c.value = value.copyWith(
      text: newText,
      selection: selected.isEmpty
          ? TextSelection.collapsed(offset: sel.start + before.length)
          : TextSelection(
              baseOffset: sel.start + before.length,
              extentOffset: sel.start + before.length + selected.length,
            ),
      composing: TextRange.empty,
    );
  }

  /// 给光标所在行加 / 去一个行首标记（标题、列表、清单、引用都走它）。
  static void toggleLinePrefix(TextEditingController c, String prefix) {
    final value = c.value;
    final text = value.text;
    final sel = value.selection;
    final caret = sel.isValid ? sel.start : text.length;

    final start = _lineStartAt(text, caret);
    final end = _lineEndAt(text, caret);
    final line = text.substring(start, end);

    final String newLine;
    final int delta;
    if (line.startsWith(prefix)) {
      newLine = line.substring(prefix.length);
      delta = -prefix.length;
    } else {
      newLine = '$prefix$line';
      delta = prefix.length;
    }

    final newText = text.replaceRange(start, end, newLine);
    c.value = value.copyWith(
      text: newText,
      selection: TextSelection.collapsed(
        offset: math.max(start, caret + delta),
      ),
      composing: TextRange.empty,
    );
  }

  /// 在光标处插入一段文字，光标落到插入内容之后。
  static void insert(TextEditingController c, String text) {
    final value = c.value;
    final sel = value.selection;

    if (!sel.isValid) {
      c.value = value.copyWith(
        text: '${value.text}$text',
        selection:
            TextSelection.collapsed(offset: value.text.length + text.length),
        composing: TextRange.empty,
      );
      return;
    }

    final newText = value.text.replaceRange(sel.start, sel.end, text);
    c.value = value.copyWith(
      text: newText,
      selection: TextSelection.collapsed(offset: sel.start + text.length),
      composing: TextRange.empty,
    );
  }

  static int _lineStartAt(String text, int offset) {
    if (offset <= 0) return 0;
    final index = text.lastIndexOf('\n', offset - 1);
    return index < 0 ? 0 : index + 1;
  }

  static int _lineEndAt(String text, int offset) {
    final index = text.indexOf('\n', offset);
    return index < 0 ? text.length : index;
  }
}

/// 编辑态的笔记区：一个填满剩余高度的多行输入框。
class NoteSourceEditor extends StatelessWidget {
  const NoteSourceEditor({
    super.key,
    required this.controller,
    required this.focusNode,
    this.scrollController,
    this.hintText = '写点什么…支持 # 标题、**粗体**、- [ ] 清单、![](图片)',
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// 外部接管的滚动控制器。
  ///
  /// 笔记页在编辑 ↔ 预览之间切换时靠它恢复滚动位置：`TextField` 自己新建
  /// 一个内部控制器的话，一换回来就停在顶部了。
  final ScrollController? scrollController;

  final String hintText;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        scrollController: scrollController,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        keyboardType: TextInputType.multiline,
        // 显式点名「回车 = 换行」。不写的话部分安卓输入法会按默认动作把
        // 回车当成「完成/提交」，键盘上不显示换行键，按下去也不插换行。
        textInputAction: TextInputAction.newline,
        // 兜底：万一某个输入法仍把回车当提交发过来（这种动作不会插入
        // \n，只会让输入框失焦），这里补一个换行并保持焦点，
        // 让「回车换行」在任何输入法下都成立。
        onSubmitted: (_) {
          MarkdownEditing.insert(controller, '\n');
          focusNode.requestFocus();
        },
        style: const TextStyle(fontSize: 15, height: 1.6),
        cursorColor: Theme.of(context).colorScheme.primary,
        decoration: InputDecoration(
          hintText: hintText,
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

/// 编辑态底部的格式工具条。
class NoteFormatToolbar extends StatelessWidget {
  const NoteFormatToolbar({
    super.key,
    required this.controller,
    this.onInsertImage,
    this.enabled = true,
  });

  final TextEditingController controller;

  /// 点「图片」。为 null 时按钮置灰。
  final VoidCallback? onInsertImage;

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget button(IconData icon, String tooltip, VoidCallback onPressed) {
      return IconButton(
        onPressed: enabled ? onPressed : null,
        icon: Icon(icon, size: 21),
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        color: scheme.onSurfaceVariant,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant, width: 0.7),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                button(
                  Icons.format_bold,
                  '粗体',
                  () => MarkdownEditing.wrap(controller, '**', '**'),
                ),
                button(
                  Icons.format_italic,
                  '斜体',
                  () => MarkdownEditing.wrap(controller, '*', '*'),
                ),
                button(
                  Icons.title,
                  '标题',
                  () => MarkdownEditing.toggleLinePrefix(controller, '## '),
                ),
                button(
                  Icons.format_list_bulleted,
                  '列表',
                  () => MarkdownEditing.toggleLinePrefix(controller, '- '),
                ),
                button(
                  Icons.checklist,
                  '清单',
                  () => MarkdownEditing.toggleLinePrefix(controller, '- [ ] '),
                ),
                button(
                  Icons.format_quote,
                  '引用',
                  () => MarkdownEditing.toggleLinePrefix(controller, '> '),
                ),
                button(
                  Icons.code,
                  '行内代码',
                  () => MarkdownEditing.wrap(controller, '`', '`'),
                ),
                IconButton(
                  onPressed: enabled && onInsertImage != null
                      ? onInsertImage
                      : null,
                  icon: const Icon(Icons.image_outlined, size: 21),
                  tooltip: '插入图片',
                  visualDensity: VisualDensity.compact,
                  color: scheme.onSurfaceVariant,
                ),
                button(
                  Icons.link,
                  '链接',
                  () => MarkdownEditing.wrap(controller, '[', '](https://)'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
