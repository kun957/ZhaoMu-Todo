/// 把一条任务的 Markdown 笔记渲染成 PDF。
///
/// 版式对齐 App 里的预览：正文 10.5pt、1.6 倍行距；标题按 Markdown 层级
/// 放大；任务清单画方框；图片等比缩放到正文宽度；表格、引用、代码块带浅灰
/// 底；页脚有页码。页眉不放任务标题——正文开头已经有标题了，每页再重复
/// 一遍只会显得吵。
///
/// 字体用随 App 分发的思源黑体（不依赖系统字体），粗体用 SemiBold 那一份。
/// 图片从笔记的 `attachments/` 目录读，读不到的画「图片缺失」占位，不让
/// 一张坏图拖垮整份文档。
///
/// 纯函数 + 文件读取，不碰数据库，方便直接单测。
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:markdown/markdown.dart' as md;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'database.dart';
import 'markdown_renderer.dart';
import 'note_attachments.dart';

const PdfPageFormat _pageFormat = PdfPageFormat.a4;

/// 页边距：上面留出翻页余地，下面留出页码。
const pw.EdgeInsets _pageMargin = pw.EdgeInsets.fromLTRB(46, 44, 46, 52);

const PdfColor _ink = PdfColor.fromInt(0xFF202020);
const PdfColor _muted = PdfColor.fromInt(0xFF6B6B6B);
const PdfColor _line = PdfColor.fromInt(0xFFD8D8D8);
const PdfColor _link = PdfColor.fromInt(0xFF1565C0);
const PdfColor _codeBg = PdfColor.fromInt(0xFFF2F2F2);
const PdfColor _quoteBg = PdfColor.fromInt(0xFFF5F5F5);
const PdfColor _accent = PdfColor.fromInt(0xFF2E7D32);
const PdfColor _headerBg = PdfColor.fromInt(0xFFF4F4F4);

/// PDF 用的字体。
///
/// 只加载正文和粗体两份：pdf 包不会做「汉字合成粗体」，标题/加粗必须换成
/// SemiBold 那份才有真正的粗细对比。
class NotePdfFonts {
  NotePdfFonts({required this.regular, required this.bold});

  final pw.Font regular;
  final pw.Font bold;

  static const String _regularAsset = 'assets/fonts/NotoSansSC-Regular.ttf';
  static const String _boldAsset = 'assets/fonts/NotoSansSC-SemiBold.ttf';

  /// 字体解析一次要几百毫秒，导出多份笔记时复用。
  static NotePdfFonts? _cached;

  static Future<NotePdfFonts> load() async {
    final cached = _cached;
    if (cached != null) return cached;
    final regular = pw.Font.ttf(await rootBundle.load(_regularAsset));
    final bold = pw.Font.ttf(await rootBundle.load(_boldAsset));
    return _cached = NotePdfFonts(regular: regular, bold: bold);
  }
}

/// 把一条任务的笔记导出成 PDF 字节。
///
/// [markdown] 传编辑区里的最新内容（可以还没落库）；[attachmentsDir] 为 null
/// 时所有图片都渲染成占位；[fonts] 只在测试里注入，产品里留空走资源加载。
Future<Uint8List> buildNotePdf(
  Task task, {
  required String markdown,
  Directory? attachmentsDir,
  DateTime? now,
  NotePdfFonts? fonts,
  PdfPageFormat pageFormat = _pageFormat,
}) async {
  final document = await buildNotePdfDocument(
    task,
    markdown: markdown,
    attachmentsDir: attachmentsDir,
    now: now,
    fonts: fonts,
    pageFormat: pageFormat,
  );
  return document.save();
}

/// 构建 PDF 文档（还没渲染成字节）。
///
/// 单独暴露出来是为了测试能在 `save()` 之后数页数，也方便将来接「打印预览」。
Future<pw.Document> buildNotePdfDocument(
  Task task, {
  required String markdown,
  Directory? attachmentsDir,
  DateTime? now,
  NotePdfFonts? fonts,
  PdfPageFormat pageFormat = _pageFormat,
}) async {
  final loadedFonts = fonts ?? await NotePdfFonts.load();
  final contentWidth = pageFormat.width - _pageMargin.horizontal;
  final images = await _loadImages(markdown, attachmentsDir, contentWidth);
  final scene = _NotePdfScene(
    task: task,
    now: now ?? DateTime.now(),
    fonts: loadedFonts,
    images: images,
    contentWidth: contentWidth,
  );
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
  ).parseLines(markdown.split('\n'));

  final document = pw.Document(
    title: task.title,
    author: '朝暮Todo',
    creator: '朝暮Todo',
    producer: '朝暮Todo',
  );
  document.addPage(
    pw.MultiPage(
      pageFormat: pageFormat,
      margin: _pageMargin,
      // 默认只允许 20 页，长笔记会直接报错；给足余量。
      maxPages: 300,
      footer: scene.footer,
      build: (context) => scene.build(nodes),
    ),
  );
  return document;
}

/// 图片在 PDF 里的一段。
///
/// 长截图会按正文宽度铺满、切成几段分页显示，所以一张图对应多个段；
/// 每段都有自己的显示宽高（pt）。
class _PdfImagePart {
  const _PdfImagePart({
    required this.image,
    required this.width,
    required this.height,
  });

  final pw.MemoryImage image;
  final double width;
  final double height;
}

/// 单段图片的最高高度（pt）。
///
/// A4 去掉页边距和页脚后约 720pt；留一点余量，让一段图片基本占满一页，
/// 分页处也不会因为页脚贴得太近而被挤下去。
const double _maxImagePartHeight = 700;

/// 预读正文引用的图片，并按 PDF 的排版宽度切好段。
///
/// PDF 的构建回调是同步的，所以先在这里把文件读出来、解码成 [pw.MemoryImage]；
/// 单张图坏了只跳过它自己，渲染时会显示占位。
Future<Map<String, List<_PdfImagePart>>> _loadImages(
  String markdown,
  Directory? attachmentsDir,
  double contentWidth,
) async {
  final out = <String, List<_PdfImagePart>>{};
  final dir = attachmentsDir;
  if (dir == null) return out;
  for (final name in NoteAttachments.referencedFiles(markdown)) {
    try {
      final file = File('${dir.path}/$name');
      if (!await file.exists()) continue;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) continue;
      final parts = _splitImage(bytes, contentWidth);
      if (parts.isNotEmpty) out[name] = parts;
    } catch (_) {
      // 非图片/已损坏：当作缺失处理，不能影响整份 PDF。
    }
  }
  return out;
}

/// 把一张图片换算成 PDF 尺寸并切段。
///
/// 宽度一律铺满正文；高度超过 [_maxImagePartHeight] 的竖长截图按原比例
/// 切成几段，分页显示。这样手机上那种细长截图不会缩成页面中间一小条，
/// 文字和细节都能看清。
List<_PdfImagePart> _splitImage(Uint8List bytes, double contentWidth) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    // image 包认不出的格式：交给 pdf 包自己解码，保证只显示在一页内。
    final memory = pw.MemoryImage(bytes);
    final pixelWidth = memory.width;
    final pixelHeight = memory.height;
    if (pixelWidth == null || pixelHeight == null || pixelWidth <= 0) {
      return const <_PdfImagePart>[];
    }
    final ratio = pixelHeight / pixelWidth;
    var height = contentWidth * ratio;
    var width = contentWidth;
    if (height > _maxImagePartHeight) {
      height = _maxImagePartHeight;
      width = height / ratio;
    }
    return [_PdfImagePart(image: memory, width: width, height: height)];
  }

  final sourceWidth = decoded.width;
  final sourceHeight = decoded.height;
  if (sourceWidth <= 0 || sourceHeight <= 0) return const <_PdfImagePart>[];

  final totalHeight = contentWidth * sourceHeight / sourceWidth;
  if (totalHeight <= _maxImagePartHeight) {
    return [
      _PdfImagePart(
        image: _encodeJpeg(decoded),
        width: contentWidth,
        height: totalHeight,
      ),
    ];
  }

  // 段高尽量取满一页（700pt），让每页图片都尽量大；
  // 如果按这个高度切完，最后一段会矮得只剩一条边，就改成均分。
  final count = (totalHeight / _maxImagePartHeight).ceil();
  final lastHeight = totalHeight - (count - 1) * _maxImagePartHeight;
  final segmentHeight = count > 1 && lastHeight < _maxImagePartHeight * 0.5
      ? totalHeight / count
      : _maxImagePartHeight;
  final segmentPixels = math.max(
    1,
    (sourceHeight * segmentHeight / totalHeight).round(),
  );
  final parts = <_PdfImagePart>[];
  for (var top = 0; top < sourceHeight; top += segmentPixels) {
    final height = math.min(segmentPixels, sourceHeight - top);
    final crop = img.copyCrop(
      decoded,
      x: 0,
      y: top,
      width: sourceWidth,
      height: height,
    );
    parts.add(
      _PdfImagePart(
        image: _encodeJpeg(crop),
        width: contentWidth,
        height: contentWidth * height / sourceWidth,
      ),
    );
  }
  return parts;
}

pw.MemoryImage _encodeJpeg(img.Image image) {
  return pw.MemoryImage(Uint8List.fromList(img.encodeJpg(image, quality: 88)));
}

/// 一次渲染的上下文：把样式和图片缓存集中在一起。
class _NotePdfScene {
  _NotePdfScene({
    required this.task,
    required this.now,
    required this.fonts,
    required this.images,
    required this.contentWidth,
  });

  final Task task;
  final DateTime now;
  final NotePdfFonts fonts;
  final Map<String, List<_PdfImagePart>> images;
  final double contentWidth;

  pw.TextStyle get body => pw.TextStyle(
        font: fonts.regular,
        fontFallback: [fonts.bold],
        fontSize: 10.5,
        lineSpacing: 6,
        color: _ink,
      );

  pw.TextStyle get _metaStyle => body.copyWith(
        fontSize: 8.5,
        color: _muted,
        letterSpacing: 0.2,
      );

  pw.TextStyle get _titleStyle => pw.TextStyle(
        font: fonts.bold,
        fontFallback: [fonts.regular],
        fontSize: 19,
        lineSpacing: 3,
        color: _ink,
      );

  List<pw.Widget> build(List<md.Node> nodes) {
    final out = <pw.Widget>[
      pw.Text(task.title, style: _titleStyle),
      pw.SizedBox(height: 6),
      pw.Text(noteMetaLine(task, now), style: _metaStyle),
      pw.SizedBox(height: 10),
      pw.Container(height: 0.6, color: _line),
      pw.SizedBox(height: 14),
    ];
    for (final node in nodes) {
      out.addAll(_block(node));
    }
    return out;
  }

  // ---- 页脚 ----

  pw.Widget footer(pw.Context context) {
    return pw.Container(
      alignment: pw.Alignment.centerRight,
      margin: const pw.EdgeInsets.only(top: 12),
      child: pw.Text(
        '第 ${context.pageNumber} 页 / 共 ${context.pagesCount} 页',
        style: body.copyWith(fontSize: 8, color: _muted),
      ),
    );
  }

  // ---- 块级 ----

  List<pw.Widget> _block(md.Node node) {
    if (node is! md.Element) return const <pw.Widget>[];

    switch (node.tag) {
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        return [_heading(node, int.parse(node.tag.substring(1)))];
      case 'p':
        return _paragraph(node);
      case 'ul':
      case 'ol':
        return [_list(node)];
      case 'blockquote':
        return [_quote(node)];
      case 'pre':
        return [_codeBlock(node)];
      case 'hr':
        return [pw.Divider(height: 18, thickness: 0.6, color: _line)];
      case 'table':
        return [_table(node)];
      case 'img':
        return _image(node);
      default:
        // 不认识的块（比如原始 HTML）：按段落兜底，别整块吞掉。
        return [_paragraphNodes(node.children)];
    }
  }

  pw.Widget _heading(md.Element el, int level) {
    final size = switch (level) {
      1 => 18.0,
      2 => 14.5,
      3 => 12.5,
      _ => 11.5,
    };
    final style = pw.TextStyle(
      font: fonts.bold,
      fontFallback: [fonts.regular],
      fontSize: size,
      lineSpacing: 3,
      color: _ink,
    );
    return pw.Padding(
      padding: pw.EdgeInsets.only(
        top: level <= 2 ? 16 : 10,
        bottom: 5,
      ),
      child: pw.RichText(
        text: pw.TextSpan(children: _inline(el.children, style)),
      ),
    );
  }

  /// 段落里可能混着图片（`![](a.jpg)` 单独一行时 markdown 也会塞进 `<p>`），
  /// 所以按「文本段 / 图片」切开，不能整段塞进一个 RichText。
  List<pw.Widget> _paragraph(md.Element el) {
    final out = <pw.Widget>[];
    final buffer = <md.Node>[];

    void flush() {
      if (buffer.isEmpty) return;
      out.add(_paragraphNodes(List<md.Node>.of(buffer)));
      buffer.clear();
    }

    for (final child in el.children ?? const <md.Node>[]) {
      if (child is md.Element && child.tag == 'img') {
        flush();
        out.addAll(_image(child));
      } else {
        buffer.add(child);
      }
    }
    flush();
    return out;
  }

  pw.Widget _paragraphNodes(List<md.Node>? nodes) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 6),
      child: pw.RichText(
        text: pw.TextSpan(children: _inline(nodes, body)),
      ),
    );
  }

  pw.Widget _list(md.Element el) {
    final ordered = el.tag == 'ol';
    final items = <md.Element>[
      for (final child in el.children ?? const <md.Node>[])
        if (child is md.Element && child.tag == 'li') child,
    ];

    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 6),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++)
            _listItem(items[i], ordered: ordered, index: i + 1),
        ],
      ),
    );
  }

  pw.Widget _listItem(
    md.Element li, {
    required bool ordered,
    required int index,
  }) {
    // GFM 任务清单：markdown 包会在 li 里塞一个 <input type="checkbox">。
    md.Element? checkbox;
    final rest = <md.Node>[];
    final nested = <pw.Widget>[];
    for (final child in li.children ?? const <md.Node>[]) {
      if (child is md.Element && child.tag == 'input' && checkbox == null) {
        checkbox = child;
      } else if (child is md.Element &&
          (child.tag == 'ul' || child.tag == 'ol')) {
        nested.add(_list(child));
      } else {
        rest.add(child);
      }
    }

    final done = checkbox?.attributes['checked'] != null;
    final marker = checkbox != null
        ? _checkbox(done)
        : pw.Text(
            ordered ? '$index.' : '•',
            style: body.copyWith(color: _muted),
          );
    final textStyle = done
        ? body.copyWith(
            color: _muted,
            decoration: pw.TextDecoration.lineThrough,
            decorationColor: _muted,
          )
        : body;

    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 3),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Container(
                width: 18,
                padding: const pw.EdgeInsets.only(top: 1),
                // 数字右对齐（"10." 不会错位），清单方框靠左与正文左边界对齐。
                alignment: checkbox != null
                    ? pw.Alignment.topLeft
                    : pw.Alignment.topRight,
                child: marker,
              ),
              pw.SizedBox(width: 6),
              pw.Expanded(
                child: pw.RichText(
                  text: pw.TextSpan(children: _inline(rest, textStyle)),
                ),
              ),
            ],
          ),
          if (nested.isNotEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 18),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: nested,
              ),
            ),
        ],
      ),
    );
  }

  /// 清单前的方框。已完成用实心方块表示，不依赖字体里的勾号字符。
  pw.Widget _checkbox(bool done) {
    return pw.Container(
      width: 9.5,
      height: 9.5,
      margin: const pw.EdgeInsets.only(top: 2),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: done ? _accent : _muted, width: 0.9),
        color: done ? _accent : null,
        borderRadius: pw.BorderRadius.circular(1.5),
      ),
    );
  }

  pw.Widget _quote(md.Element el) {
    final inner = <pw.Widget>[];
    final buffer = <md.Node>[];

    void flush() {
      if (buffer.isEmpty) return;
      inner.add(
        pw.RichText(
          text: pw.TextSpan(children: _inline(buffer, body.copyWith(color: _ink))),
        ),
      );
      buffer.clear();
    }

    for (final child in el.children ?? const <md.Node>[]) {
      if (child is md.Element && _isBlockTag(child.tag)) {
        flush();
        inner.addAll(_block(child));
      } else {
        buffer.add(child);
      }
    }
    flush();

    return pw.Container(
      width: double.infinity,
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: pw.BoxDecoration(
        color: _quoteBg,
        border: pw.Border(left: pw.BorderSide(color: _accent, width: 3)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: inner,
      ),
    );
  }

  pw.Widget _codeBlock(md.Element pre) {
    // <pre><code class="language-xxx">…</code></pre>
    md.Element? code;
    for (final child in pre.children ?? const <md.Node>[]) {
      if (child is md.Element && child.tag == 'code') {
        code = child;
        break;
      }
    }
    final text = (code?.textContent ?? pre.textContent).trimRight();
    // 等宽字体只认 ASCII：代码里一旦有中文就换回黑体，否则整行会丢字。
    final asciiOnly = text.runes.every((rune) => rune < 128);
    final style = pw.TextStyle(
      font: asciiOnly ? pw.Font.courier() : fonts.regular,
      fontSize: 8.8,
      lineSpacing: 3,
      color: _ink,
    );

    return pw.Container(
      width: double.infinity,
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: pw.BoxDecoration(
        color: _codeBg,
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.Text(text, style: style),
    );
  }

  pw.Widget _table(md.Element table) {
    final rows = <md.Element>[];
    var hasHeader = false;

    for (final child in table.children ?? const <md.Node>[]) {
      if (child is! md.Element) continue;
      if (child.tag == 'thead') {
        hasHeader = true;
        for (final row in child.children ?? const <md.Node>[]) {
          if (row is md.Element && row.tag == 'tr') rows.add(row);
        }
      } else if (child.tag == 'tbody') {
        for (final row in child.children ?? const <md.Node>[]) {
          if (row is md.Element && row.tag == 'tr') rows.add(row);
        }
      } else if (child.tag == 'tr') {
        rows.add(child);
      }
    }
    if (rows.isEmpty) return pw.SizedBox();

    final cellStyle = body.copyWith(fontSize: 9.5, lineSpacing: 3.5);

    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 8, top: 2),
      child: pw.Table(
        border: pw.TableBorder.all(color: _line, width: 0.6),
        defaultColumnWidth: pw.FlexColumnWidth(),
        children: [
          for (var i = 0; i < rows.length; i++)
            pw.TableRow(
              decoration: hasHeader && i == 0
                  ? pw.BoxDecoration(color: _headerBg)
                  : null,
              children: [
                for (final cell in rows[i].children ?? const <md.Node>[])
                  if (cell is md.Element && (cell.tag == 'td' || cell.tag == 'th'))
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: pw.RichText(
                        text: pw.TextSpan(
                          children: _inline(
                            cell.children,
                            cellStyle.copyWith(
                              font: hasHeader && i == 0
                                  ? fonts.bold
                                  : fonts.regular,
                            ),
                          ),
                        ),
                      ),
                    ),
              ],
            ),
        ],
      ),
    );
  }

  /// 图片块。长截图会被切成多段，所以返回一组 widget。
  List<pw.Widget> _image(md.Element img) {
    final src = img.attributes['src'] ?? '';
    final alt = (img.attributes['alt'] ?? '').trim();
    final fileName = _fileNameOf(src);
    final parts = fileName == null ? null : images[fileName];

    if (parts == null || parts.isEmpty) {
      return [
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4, bottom: 8),
          child: pw.Container(
            width: contentWidth,
            height: 64,
            alignment: pw.Alignment.center,
            decoration: pw.BoxDecoration(
              color: _codeBg,
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text(
              '图片缺失',
              style: body.copyWith(fontSize: 9, color: _muted),
            ),
          ),
        ),
      ];
    }

    final out = <pw.Widget>[];
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      out.add(
        pw.Padding(
          // 分段之间不留缝：换页时图片上下正好接上。
          padding: pw.EdgeInsets.only(
            top: i == 0 ? 4 : 0,
            bottom: i == parts.length - 1 ? 6 : 0,
          ),
          child: pw.Image(
            part.image,
            width: part.width,
            height: part.height,
            fit: pw.BoxFit.contain,
          ),
        ),
      );
    }
    if (alt.isNotEmpty) {
      out.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4, bottom: 6),
          child: pw.Text(
            alt,
            style: body.copyWith(fontSize: 8.5, color: _muted),
          ),
        ),
      );
    }
    return out;
  }

  // ---- 行内 ----

  List<pw.InlineSpan> _inline(List<md.Node>? nodes, pw.TextStyle style) {
    final out = <pw.InlineSpan>[];
    for (final node in nodes ?? const <md.Node>[]) {
      if (node is md.Text) {
        out.add(pw.TextSpan(text: node.text, style: style));
        continue;
      }
      if (node is! md.Element) continue;

      switch (node.tag) {
        case 'strong':
          out.addAll(_inline(node.children, style.copyWith(font: fonts.bold)));
        case 'em':
          // 中文笔记里斜体很少见，而且没有配斜体字重：保持原样最稳。
          out.addAll(_inline(node.children, style));
        case 'del':
          out.addAll(
            _inline(
              node.children,
              style.copyWith(
                decoration: pw.TextDecoration.lineThrough,
                decorationColor: _muted,
              ),
            ),
          );
        case 'code':
          out.add(
            pw.TextSpan(
              text: node.textContent,
              style: style.copyWith(
                fontSize: (style.fontSize ?? 10.5) - 0.5,
                background: pw.BoxDecoration(
                  color: _codeBg,
                  borderRadius: pw.BorderRadius.circular(1.5),
                ),
              ),
            ),
          );
        case 'a':
          out.addAll(
            _inline(
              node.children,
              style.copyWith(
                color: _link,
                decoration: pw.TextDecoration.underline,
                decorationColor: _link,
              ),
            ),
          );
        case 'br':
          out.add(pw.TextSpan(text: '\n', style: style));
        default:
          out.addAll(_inline(node.children, style));
      }
    }
    return out;
  }

  /// 只认 `attachments/<文件名>` 这种相对路径，和预览的规则保持一致。
  static String? _fileNameOf(String src) {
    final cleaned = src.replaceAll('\\', '/').trim();
    const prefix = 'attachments/';
    if (!cleaned.startsWith(prefix)) return null;
    final name = cleaned.substring(prefix.length);
    if (name.isEmpty || name.contains('/') || name.contains('..')) return null;
    return name;
  }

  static bool _isBlockTag(String tag) => const {
        'p',
        'ul',
        'ol',
        'pre',
        'blockquote',
        'table',
        'hr',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
      }.contains(tag);
}
