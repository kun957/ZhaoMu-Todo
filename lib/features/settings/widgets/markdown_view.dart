import 'package:material_ui/material_ui.dart';

/// 轻量 Markdown 只读渲染器，给「数据视图」做预览。
///
/// 只覆盖数据视图自己产出的语法：一级到三级标题、引用、任务/无序列表、
/// 表格、分隔线，以及行内 `**粗体**` 与 `` `代码` ``。不是通用 Markdown
/// 实现（不支持图片、链接、嵌套列表），也不提供编辑能力。
class MarkdownView extends StatelessWidget {
  const MarkdownView({super.key, required this.markdown});

  final String markdown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blocks = _parseBlocks(markdown);
    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      if (i > 0) children.add(const SizedBox(height: 8));
      children.add(_renderBlock(blocks[i], theme));
    }
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _renderBlock(_Block block, ThemeData theme) {
    final scheme = theme.colorScheme;
    switch (block) {
      case _Heading(:final level, :final text):
        // 原先 2 级用 titleLarge（22sp）、3 级用 titleMedium，一个「任务清单」
        // 就吃掉近一屏的 1/10。压一档之后层级仍然清楚：章节标题深色 16sp，
        // 日期分组 14sp 偏灰，正文 14sp。
        final style = switch (level) {
          1 => theme.textTheme.headlineSmall,
          2 => theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          3 => theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          _ => theme.textTheme.titleSmall,
        };
        return Padding(
          padding: EdgeInsets.only(top: level == 1 ? 4 : 6, bottom: 2),
          child: Text.rich(
            TextSpan(children: _inlineSpans(text, style, theme)),
          ),
        );
      case _Paragraph(:final text):
        return Text.rich(
          TextSpan(
            children: _inlineSpans(text, theme.textTheme.bodyMedium, theme),
          ),
        );
      case _Quote(:final text):
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            border: Border(left: BorderSide(color: scheme.primary, width: 3)),
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(6)),
          ),
          child: Text.rich(
            TextSpan(
              children: _inlineSpans(
                text,
                theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
                theme,
              ),
            ),
          ),
        );
      case _Bullet(:final text, :final done):
        final style = theme.textTheme.bodyMedium;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1, right: 8),
              child: done == null
                  ? Text('•', style: style)
                  : Icon(
                      done ? Icons.check_box : Icons.check_box_outline_blank,
                      size: 18,
                      color: done ? scheme.primary : scheme.outline,
                    ),
            ),
            Expanded(
              child: Text.rich(
                TextSpan(children: _inlineSpans(text, style, theme)),
              ),
            ),
          ],
        );
      case _Rule():
        return const Divider(height: 16);
      case _Table(:final header, :final rows):
        return _buildTable(header, rows, theme);
    }
  }

  Widget _buildTable(
    List<String> header,
    List<List<String>> rows,
    ThemeData theme,
  ) {
    final scheme = theme.colorScheme;
    final bodyStyle = theme.textTheme.bodySmall;
    final headStyle = bodyStyle?.copyWith(fontWeight: FontWeight.w600);

    Widget cell(String text, TextStyle? style) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Text.rich(
            TextSpan(children: _inlineSpans(text, style, theme)),
          ),
        );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder.all(
          color: scheme.outlineVariant,
          width: 0.7,
        ),
        children: [
          TableRow(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
            ),
            children: [for (final text in header) cell(text, headStyle)],
          ),
          for (final row in rows)
            TableRow(
              children: [
                for (var i = 0; i < header.length; i++)
                  cell(i < row.length ? row[i] : '', bodyStyle),
              ],
            ),
        ],
      ),
    );
  }
}

// ---- 解析 ----

sealed class _Block {
  const _Block();
}

class _Heading extends _Block {
  const _Heading(this.level, this.text);
  final int level;
  final String text;
}

class _Paragraph extends _Block {
  const _Paragraph(this.text);
  final String text;
}

class _Quote extends _Block {
  const _Quote(this.text);
  final String text;
}

class _Bullet extends _Block {
  const _Bullet(this.text, {this.done});
  final String text;

  /// null 表示普通列表项；true / false 表示任务勾选状态。
  final bool? done;
}

class _Rule extends _Block {
  const _Rule();
}

class _Table extends _Block {
  const _Table(this.header, this.rows);
  final List<String> header;
  final List<List<String>> rows;
}

final RegExp _separatorCell = RegExp(r'^:?-{3,}:?$');

List<String> _splitRow(String line) {
  var text = line.trim();
  if (text.startsWith('|')) text = text.substring(1);
  if (text.endsWith('|')) text = text.substring(0, text.length - 1);
  return [for (final cell in text.split('|')) cell.trim()];
}

bool _isSeparator(List<String> cells) =>
    cells.isNotEmpty && cells.every((cell) => _separatorCell.hasMatch(cell));

List<_Block> _parseBlocks(String source) {
  final blocks = <_Block>[];
  final paragraph = <String>[];
  final quote = <String>[];
  List<String>? tableHeader;
  final tableRows = <List<String>>[];

  void flushParagraph() {
    if (paragraph.isEmpty) return;
    blocks.add(_Paragraph(paragraph.join('\n')));
    paragraph.clear();
  }

  void flushQuote() {
    if (quote.isEmpty) return;
    blocks.add(_Quote(quote.join('\n')));
    quote.clear();
  }

  void flushTable() {
    final header = tableHeader;
    if (header == null) return;
    blocks.add(_Table(header, List<List<String>>.of(tableRows)));
    tableHeader = null;
    tableRows.clear();
  }

  for (final raw in source.split('\n')) {
    final line = raw.trimRight();
    final trimmed = line.trim();

    if (trimmed.isEmpty) {
      flushParagraph();
      flushQuote();
      flushTable();
      continue;
    }

    // 表格块内的续行
    if (tableHeader != null) {
      if (trimmed.startsWith('|')) {
        final cells = _splitRow(trimmed);
        if (!_isSeparator(cells)) tableRows.add(cells);
        continue;
      }
      flushTable();
    }

    if (trimmed.startsWith('#')) {
      flushParagraph();
      flushQuote();
      var level = 0;
      while (level < trimmed.length && trimmed[level] == '#') {
        level++;
      }
      blocks.add(_Heading(level, trimmed.substring(level).trim()));
      continue;
    }

    if (trimmed == '---' || trimmed == '***' || trimmed == '___') {
      flushParagraph();
      flushQuote();
      blocks.add(const _Rule());
      continue;
    }

    if (trimmed.startsWith('|')) {
      flushParagraph();
      flushQuote();
      tableHeader = _splitRow(trimmed);
      tableRows.clear();
      // 下一行如果是 `| --- |` 分隔线，解析时直接跳过
      continue;
    }

    if (trimmed.startsWith('>')) {
      flushParagraph();
      quote.add(trimmed.substring(1).trim());
      continue;
    }

    flushQuote();

    if (trimmed.startsWith('- ')) {
      flushParagraph();
      final body = trimmed.substring(2).trim();
      final match = RegExp(r'^\[([ xX])\]\s*').firstMatch(body);
      if (match != null) {
        blocks.add(
          _Bullet(
            body.substring(match.end),
            done: match.group(1)!.toLowerCase() == 'x',
          ),
        );
      } else {
        blocks.add(_Bullet(body));
      }
      continue;
    }

    paragraph.add(trimmed);
  }

  flushParagraph();
  flushQuote();
  flushTable();
  return blocks;
}

// ---- 行内样式 ----

List<InlineSpan> _inlineSpans(
  String text,
  TextStyle? base,
  ThemeData theme,
) {
  final TextStyle style =
      base ?? theme.textTheme.bodyMedium ?? const TextStyle();
  final spans = <InlineSpan>[];
  final buffer = StringBuffer();

  void flush() {
    if (buffer.isEmpty) return;
    spans.add(TextSpan(text: buffer.toString(), style: style));
    buffer.clear();
  }

  var i = 0;
  while (i < text.length) {
    // 渲染器把方括号转义成 `\[` `\]`，这里还原成普通字符
    if (text.startsWith(r'\[', i)) {
      buffer.write('[');
      i += 2;
      continue;
    }
    if (text.startsWith(r'\]', i)) {
      buffer.write(']');
      i += 2;
      continue;
    }
    if (text.startsWith('**', i)) {
      final end = text.indexOf('**', i + 2);
      if (end > i + 2) {
        flush();
        spans.add(
          TextSpan(
            text: text.substring(i + 2, end),
            style: style.copyWith(fontWeight: FontWeight.w600),
          ),
        );
        i = end + 2;
        continue;
      }
    }
    if (text[i] == '`') {
      final end = text.indexOf('`', i + 1);
      if (end > i + 1) {
        flush();
        spans.add(
          TextSpan(
            text: text.substring(i + 1, end),
            style: style.copyWith(
              fontFamily: 'monospace',
              backgroundColor: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.8),
            ),
          ),
        );
        i = end + 1;
        continue;
      }
    }
    buffer.write(text[i]);
    i++;
  }
  flush();
  return spans;
}
