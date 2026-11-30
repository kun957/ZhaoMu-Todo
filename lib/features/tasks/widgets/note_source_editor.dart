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

/// 对 [TextEditingController] 做 Markdown 编辑动作。
///
/// 全是纯字符串 + selection 操作：点一下按钮就在光标处包一层语法，
/// 不依赖富文本引擎，行为完全可预测。
class MarkdownEditing {
  const MarkdownEditing._();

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
    this.hintText = '写点什么…支持 # 标题、**粗体**、- [ ] 清单、![](图片)',
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        keyboardType: TextInputType.multiline,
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
