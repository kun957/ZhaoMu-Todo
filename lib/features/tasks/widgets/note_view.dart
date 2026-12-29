import 'dart:io';
import 'dart:math' as math;

import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

/// 把 Markdown 笔记渲染成可读的样子。
///
/// 解析交给 `markdown` 包（GFM：标题、列表、任务清单、表格、代码块、引用、
/// 链接、图片都认），**渲染自己写**：这样字号、行高、图片圆角、代码底色
/// 都能和 App 其余部分对齐，图片也能带缓存宽度和点击放大。
///
/// 除任务清单的勾选框外只读；编辑走源码模式。
class NoteView extends StatelessWidget {
  const NoteView({
    super.key,
    required this.source,
    this.attachmentsDir,
    this.padding = const EdgeInsets.fromLTRB(20, 0, 20, 32),
    this.scrollController,
    this.onTapImage,
    this.imageProviderBuilder,
    this.revision = 0,
    this.pendingImages = const <String>{},
    this.onToggleCheck,
  });

  /// Markdown 原文。
  final String source;

  /// `attachments/` 目录。为 null 时图片一律显示成「图片缺失」占位，
  /// 但文字部分照常渲染。
  final Directory? attachmentsDir;

  final EdgeInsets padding;

  /// 外部接管的滚动控制器。
  ///
  /// 笔记页在预览 ↔ 编辑之间切换时，靠它把滚动位置带过去：
  /// 两种视图是不同的 widget，不接管的话每次切换都会回到顶部。
  final ScrollController? scrollController;

  /// 点图片：传文件名（不含 `attachments/` 前缀），由调用方决定怎么放大。
  final void Function(String fileName)? onTapImage;

  /// 自定义「文件名 → ImageProvider」。
  ///
  /// 默认走 `FileImage` + 按屏宽 `cacheWidth`。留出这个口子是为了测试能塞
  /// 内存图（测试环境里按宽度缩放的解码路径会卡住），将来接网络图或加密
  /// 存储也走这里。
  final ImageProvider Function(String fileName, int cacheWidth)?
      imageProviderBuilder;

  /// 图片文件的版本号，变化时强制重建 [Image]。
  ///
  /// 必须存在，因为 `FileImage` 的 `==` 只比 path 和 scale：同一个文件
  /// 「先不存在、后下载完成」时，`Image` 在 `didUpdateWidget` 里认为
  /// provider 没变，**不会重新读盘**，界面会一直停在「图片缺失」。
  /// 页面在每张图下载完成后把这个值 +1 即可。
  final int revision;

  /// 正在从云端取回、还没落盘的文件名。
  ///
  /// 这些图本地文件还不存在，直接交给 [Image] 会立刻走 `errorBuilder` 显示
  /// 「图片缺失」—— 对用户是误导：图没坏，只是在路上。所以先单独渲染成
  /// 「正在取回图片…」，等下载完成、文件名从这里移走再换成真图。
  final Set<String> pendingImages;

  /// 点任务清单的勾选框：参数是「第几个勾选框」，从 0 数、按正文顺序。
  ///
  /// 预览态里勾选框是唯一可交互的元素：点一下就该把这条划掉/取消划掉，
  /// 由调用方改 Markdown 源码里的 `[ ]` / `[x]`。不传则勾选框只展示。
  final void Function(int occurrence)? onToggleCheck;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
    ).parseLines(source.split('\n'));

    final blocks = <Widget>[];
    final counter = _CheckboxCounter();
    for (final node in nodes) {
      blocks.addAll(_block(context, node, theme, scheme, counter));
    }

    return SelectionArea(
      child: SingleChildScrollView(
        controller: scrollController,
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: blocks,
        ),
      ),
    );
  }

  // ---- 块级 ----

  List<Widget> _block(
    BuildContext context,
    md.Node node,
    ThemeData theme,
    ColorScheme scheme,
    _CheckboxCounter counter,
  ) {
    if (node is! md.Element) return const <Widget>[];

    switch (node.tag) {
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final level = int.parse(node.tag.substring(1));
        final size = switch (level) {
          1 => 22.0,
          2 => 18.0,
          3 => 16.0,
          _ => 15.0,
        };
        return [
          Padding(
            padding: EdgeInsets.only(top: level <= 2 ? 10 : 8, bottom: 6),
            child: Text.rich(
              TextSpan(
                children: _inline(
                  node.children,
                  _bodyStyle(scheme).copyWith(
                    fontSize: size,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                  ),
                  scheme,
                ),
              ),
              style: TextStyle(
                fontSize: size,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
        ];

      case 'p':
        return _paragraph(context, node, scheme);

      case 'ul':
      case 'ol':
        return [_list(node, scheme, counter)];

      case 'blockquote':
        return [_quote(node, scheme)];

      case 'pre':
        return [_codeBlock(node, scheme)];

      case 'hr':
        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Divider(color: scheme.outlineVariant, height: 1),
          ),
        ];

      case 'table':
        return [_table(node, scheme)];

      case 'img':
        return [_image(node, context, scheme)];

      default:
        // 未知块级标签：把子节点当段落兜底，别整块吞掉
        return [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text.rich(
              TextSpan(
                children: _inline(node.children, _bodyStyle(scheme), scheme),
              ),
              style: _bodyStyle(scheme),
            ),
          ),
        ];
    }
  }

  /// 段落。里面可能混着图片（`![](a.jpg)` 单独一行时 markdown 也会把它
  /// 放进 `<p>` 里），所以要把文本和图片切成若干块，不能整段塞进 Text.rich。
  List<Widget> _paragraph(
    BuildContext context,
    md.Element el,
    ColorScheme scheme,
  ) {
    final out = <Widget>[];
    final buffer = <md.Node>[];

    void flush() {
      if (buffer.isEmpty) return;
      out.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text.rich(
            TextSpan(
              children: _inline(buffer, _bodyStyle(scheme), scheme),
            ),
            style: _bodyStyle(scheme),
          ),
        ),
      );
      buffer.clear();
    }

    for (final child in el.children ?? <md.Node>[]) {
      if (child is md.Element && child.tag == 'img') {
        flush();
        out.add(_image(child, context, scheme));
      } else {
        buffer.add(child);
      }
    }
    flush();
    return out;
  }

  Widget _list(md.Element el, ColorScheme scheme, _CheckboxCounter counter) {
    final ordered = el.tag == 'ol';
    final items = <md.Element>[
      for (final child in el.children ?? <md.Node>[])
        if (child is md.Element && child.tag == 'li') child,
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++)
            _listItem(
              items[i],
              ordered: ordered,
              index: i + 1,
              scheme: scheme,
              counter: counter,
            ),
        ],
      ),
    );
  }

  Widget _listItem(
    md.Element li, {
    required bool ordered,
    required int index,
    required ColorScheme scheme,
    required _CheckboxCounter counter,
  }) {
    // GFM 的任务清单：markdown 包会在 li 里塞一个 <input type="checkbox">
    md.Element? checkbox;
    final rest = <md.Node>[];
    for (final child in li.children ?? <md.Node>[]) {
      if (child is md.Element && child.tag == 'input' && checkbox == null) {
        checkbox = child;
      } else {
        rest.add(child);
      }
    }

    final done = checkbox?.attributes['checked'] != null;

    final Widget marker;
    final EdgeInsets markerPadding;
    if (checkbox != null) {
      // 序号按正文顺序数：调用方拿它去源码里找同一颗勾选框。
      // 没有 checkbox 的列表项不占号。
      final occurrence = counter.next();
      final icon = Icon(
        done ? Icons.check_box : Icons.check_box_outline_blank,
        size: 19,
        color: done ? scheme.primary : scheme.outline,
      );
      if (onToggleCheck == null) {
        marker = icon;
      } else {
        // 19px 的图标本身太小，把命中区撑到能舒服点中的大小。
        marker = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onToggleCheck!(occurrence),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 3, 10, 3),
            child: icon,
          ),
        );
      }
      markerPadding = EdgeInsets.zero;
    } else if (ordered) {
      marker = Text(
        '$index.',
        style: _bodyStyle(scheme).copyWith(color: scheme.onSurfaceVariant),
      );
      markerPadding = const EdgeInsets.only(top: 1, right: 8);
    } else {
      marker = Text('•', style: _bodyStyle(scheme));
      markerPadding = const EdgeInsets.only(top: 1, right: 8);
    }

    final bodyStyle = done
        ? _bodyStyle(scheme).copyWith(
            color: scheme.onSurfaceVariant,
            decoration: TextDecoration.lineThrough,
          )
        : _bodyStyle(scheme);

    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: markerPadding,
            child: marker,
          ),
          Expanded(
            child: Text.rich(
              TextSpan(children: _inline(rest, bodyStyle, scheme)),
              style: bodyStyle,
            ),
          ),
        ],
      ),
    );
  }

  Widget _quote(md.Element el, ColorScheme scheme) {
    final style = _bodyStyle(scheme).copyWith(color: scheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
          border: Border(left: BorderSide(color: scheme.primary, width: 3)),
          borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
        ),
        child: Text.rich(
          TextSpan(children: _inline(el.children, style, scheme)),
          style: style,
        ),
      ),
    );
  }

  Widget _codeBlock(md.Element pre, ColorScheme scheme) {
    // <pre><code class="language-xxx">…</code></pre>
    md.Element? code;
    for (final child in pre.children ?? <md.Node>[]) {
      if (child is md.Element && child.tag == 'code') {
        code = child;
        break;
      }
    }
    final text = code?.textContent ?? pre.textContent;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(8),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            text,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              height: 1.5,
              color: scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  Widget _table(md.Element table, ColorScheme scheme) {
    final rows = <md.Element>[];
    var hasHeader = false;

    for (final child in table.children ?? <md.Node>[]) {
      if (child is! md.Element) continue;
      if (child.tag == 'thead') {
        hasHeader = true;
        for (final row in child.children ?? <md.Node>[]) {
          if (row is md.Element && row.tag == 'tr') rows.add(row);
        }
      } else if (child.tag == 'tbody') {
        for (final row in child.children ?? <md.Node>[]) {
          if (row is md.Element && row.tag == 'tr') rows.add(row);
        }
      } else if (child.tag == 'tr') {
        rows.add(child);
      }
    }

    if (rows.isEmpty) return const SizedBox.shrink();

    final style = _bodyStyle(scheme).copyWith(fontSize: 12.5);

    TableRow buildRow(md.Element tr, {required bool header}) {
      final cells = <Widget>[
        for (final cell in tr.children ?? <md.Node>[])
          if (cell is md.Element && (cell.tag == 'td' || cell.tag == 'th'))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text.rich(
                TextSpan(
                  children: _inline(
                    cell.children,
                    style.copyWith(
                      fontWeight: header ? FontWeight.w600 : null,
                    ),
                    scheme,
                  ),
                ),
                style: style,
              ),
            ),
      ];
      return TableRow(
        decoration: header
            ? BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
              )
            : null,
        children: cells,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(color: scheme.outlineVariant, width: 0.7),
          children: [
            for (var i = 0; i < rows.length; i++)
              buildRow(rows[i], header: hasHeader && i == 0),
          ],
        ),
      ),
    );
  }

  // ---- 图片 ----

  /// 图片在宽屏上的最大显示宽度。
  ///
  /// 桌面窗口有一千多逻辑像素宽，如果按整宽铺满，一张 1080 像素的截图会被
  /// 放大两三倍，字大得没法看（手机屏窄，本来就小于这个值，不受影响）。
  /// 限制在这个宽度后，超出的部分点一下还能进大图看。
  static const double _maxImageWidth = 720;

  Widget _image(md.Element img, BuildContext context, ColorScheme scheme) {
    final src = img.attributes['src'] ?? '';
    final alt = img.attributes['alt'] ?? '';
    final fileName = _fileNameOf(src);

    final file = (fileName == null || attachmentsDir == null)
        ? null
        : File('${attachmentsDir!.path}/$fileName');

    // 正在下载的先别交给 Image：文件还不存在，会立刻渲染成「图片缺失」。
    final fetching = fileName != null && pendingImages.contains(fileName);

    // 按屏幕宽度解码，别让一张 4000px 的原图整张进内存。
    // 宽屏上图片最多只显示 _maxImageWidth，解码到更大分辨率纯属浪费内存。
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = math.min(
      (MediaQuery.sizeOf(context).width * dpr).round(),
      (_maxImageWidth * dpr).round(),
    );

    final Widget child;
    if (fetching) {
      child = _imagePlaceholder(scheme, fetching: true);
    } else if (file == null) {
      child = _imagePlaceholder(scheme, missing: true);
    } else {
      final ImageProvider provider = imageProviderBuilder != null
          ? imageProviderBuilder!(fileName!, cacheWidth)
          : ResizeImage.resizeIfNeeded(cacheWidth, null, FileImage(file));
      child = Image(
        // 文件「先不在、后下载完成」时，靠这个 key 让 Image 重建并重新读盘。
        // 只换 provider 不够：FileImage 的 == 只比 path 和 scale。
        key: ValueKey('$fileName@$revision'),
        image: provider,
        width: double.infinity,
        // fitWidth 而不是 cover：笔记里的截图要看得全，宁可变长也不要裁。
        fit: BoxFit.fitWidth,
        frameBuilder: (context, child, frame, wasSyncLoaded) {
          if (wasSyncLoaded || frame != null) return child;
          return _imagePlaceholder(scheme, missing: false);
        },
        errorBuilder: (_, __, ___) =>
            _imagePlaceholder(scheme, missing: true),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxImageWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: GestureDetector(
                  onTap: (file == null || fetching)
                      ? null
                      : () => onTapImage?.call(fileName!),
                  child: child,
                ),
              ),
              if (alt.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    alt,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _imagePlaceholder(
    ColorScheme scheme, {
    bool missing = false,
    bool fetching = false,
  }) {
    final Widget icon;
    final String label;
    if (fetching) {
      // 云端的图正在路上：转个小圈，别让用户以为图坏了。
      icon = SizedBox(
        width: 13,
        height: 13,
        child: CircularProgressIndicator(
          strokeWidth: 1.6,
          color: scheme.onSurfaceVariant,
        ),
      );
      label = '正在取回图片…';
    } else {
      icon = Icon(
        missing ? Icons.broken_image_outlined : Icons.image_outlined,
        size: 16,
        color: scheme.onSurfaceVariant,
      );
      label = missing ? '图片缺失' : '加载中…';
    }

    return Container(
      height: 120,
      width: double.infinity,
      alignment: Alignment.center,
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  /// 只认 `attachments/<文件名>` 这种相对路径；`../` 之类一律当图片缺失，
  /// 免得笔记里粘进来的内容把 App 带到私有目录以外去。
  static String? _fileNameOf(String src) {
    final cleaned = src.replaceAll('\\', '/').trim();
    const prefix = 'attachments/';
    if (!cleaned.startsWith(prefix)) return null;
    final name = cleaned.substring(prefix.length);
    if (name.isEmpty || name.contains('/') || name.contains('..')) return null;
    return name;
  }

  // ---- 行内 ----

  static TextStyle _bodyStyle(ColorScheme scheme) => TextStyle(
        fontSize: 15,
        height: 1.6,
        color: scheme.onSurface,
      );

  List<InlineSpan> _inline(
    List<md.Node>? nodes,
    TextStyle base,
    ColorScheme scheme,
  ) {
    final spans = <InlineSpan>[];
    for (final node in nodes ?? <md.Node>[]) {
      if (node is md.Text) {
        spans.add(TextSpan(text: node.text, style: base));
        continue;
      }
      if (node is! md.Element) continue;

      switch (node.tag) {
        case 'strong':
          spans.addAll(
            _inline(
              node.children,
              base.copyWith(fontWeight: FontWeight.w600),
              scheme,
            ),
          );
        case 'em':
          spans.addAll(
            _inline(
              node.children,
              base.copyWith(fontStyle: FontStyle.italic),
              scheme,
            ),
          );
        case 'del':
          spans.addAll(
            _inline(
              node.children,
              base.copyWith(decoration: TextDecoration.lineThrough),
              scheme,
            ),
          );
        case 'code':
          spans.add(
            TextSpan(
              text: node.textContent,
              style: base.copyWith(
                fontSize: (base.fontSize ?? 15) - 1,
                letterSpacing: 0.3,
                color: scheme.onSurfaceVariant,
                backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
              ),
            ),
          );
        case 'a':
          // 首版链接只显示成可辨认的样子，不做跳转：跳出 App 需要
          // url_launcher，而且误触代价比"点一下没反应"高得多。
          spans.addAll(
            _inline(
              node.children,
              base.copyWith(
                color: scheme.primary,
                decoration: TextDecoration.underline,
                decorationColor: scheme.primary,
              ),
              scheme,
            ),
          );
        case 'br':
          spans.add(TextSpan(text: '\n', style: base));
        default:
          spans.addAll(_inline(node.children, base, scheme));
      }
    }
    return spans;
  }
}

/// 按正文顺序给任务清单的勾选框编号。
///
/// 只有真的带勾选框的列表项才占号；调用方（笔记页）用同一个序号去
/// Markdown 源码里定位要改的那一行 `[ ]` / `[x]`。
class _CheckboxCounter {
  int _next = 0;

  int next() => _next++;
}
