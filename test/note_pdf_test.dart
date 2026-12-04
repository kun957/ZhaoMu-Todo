// PDF 导出的回归测试：能生成、图片能嵌、坏图不拖垮、长笔记能分页。
//
// PDF 是二进制、内容流是压缩的，所以这里不逐字比对排版，只守住「拿得出手」：
// 文件以 %PDF 开头、页数对、含图片时体积变大、缺图时仍能生成。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;
import 'package:todo/data/database.dart';
import 'package:todo/data/note_pdf.dart';

Task makeTask({
  String title = '修登录闪退',
  DateTime? dueAt,
  bool done = false,
  int priority = 2,
}) {
  return Task(
    id: 't1',
    title: title,
    notes: '',
    dueAt: dueAt,
    priority: priority,
    done: done,
    deleted: false,
    sortOrder: 0,
    createdAt: DateTime(2026, 12, 4),
    updatedAt: DateTime(2026, 12, 4),
    completedAt: done ? DateTime(2026, 12, 4) : null,
    recurrence: '',
  );
}

/// 优先用 App 资源里的字体；测试环境读不到 bundle 时退回项目里的文件。
Future<NotePdfFonts> loadFonts() async {
  try {
    return await NotePdfFonts.load();
  } catch (_) {
    final regular =
        File('assets/fonts/NotoSansSC-Regular.ttf').readAsBytesSync();
    final bold = File('assets/fonts/NotoSansSC-SemiBold.ttf').readAsBytesSync();
    return NotePdfFonts(
      regular: pw.Font.ttf(ByteData.sublistView(regular)),
      bold: pw.Font.ttf(ByteData.sublistView(bold)),
    );
  }
}

Future<Uint8List> render(
  String markdown, {
  Directory? attachmentsDir,
  NotePdfFonts? fonts,
  Task? task,
}) async {
  final document = await buildNotePdfDocument(
    task ?? makeTask(),
    markdown: markdown,
    attachmentsDir: attachmentsDir,
    fonts: fonts,
    now: DateTime(2026, 12, 4, 16, 30),
  );
  final bytes = await document.save();
  // save() 之后布局已完成，可以数页数
  expect(document.document.pdfPageList.pages, isNotEmpty);
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('完整笔记生成一份可打开的 PDF', () async {
    final fonts = await loadFonts();
    const markdown = '''
## 现象

R3 机器在 **10:09 之前**会先掉到 40fps，然后才真正卡住；`trace` 里能看到
主线程被 `binder` 阻塞。

- [x] 抓 trace
- [ ] 换回 R2 的固件对比
- [ ] 确认是不是低电量模式触发的

> 结论先记着：跟滑窗大小无关，问题在特征点算子的降采样。

| 项目 | 数值 |
| --- | --- |
| 掉帧 | 40fps |

```
final a = compute();
```
''';

    final bytes = await render(markdown, fonts: fonts);

    expect(bytes.length, greaterThan(2000));
    expect(utf8.decode(bytes.sublist(0, 4)), '%PDF');
  });

  test('图片会嵌进 PDF：体积明显比纯文字大', () async {
    final fonts = await loadFonts();
    final dir = await Directory.systemTemp.createTemp('note_pdf_image');
    addTearDown(() => dir.delete(recursive: true));

    // 造一张 160x80 的 jpg，和笔记里真实插入的图片格式一致
    final raw = img.Image(width: 160, height: 80);
    img.fill(raw, color: img.ColorRgb8(120, 160, 200));
    await File('${dir.path}/a.jpg').writeAsBytes(img.encodeJpg(raw));

    final plain = await render('一段文字', attachmentsDir: dir, fonts: fonts);
    final withImage = await render(
      '一段文字\n\n![截图](attachments/a.jpg)',
      attachmentsDir: dir,
      fonts: fonts,
    );

    expect(utf8.decode(withImage.sublist(0, 4)), '%PDF');
    expect(withImage.length, greaterThan(plain.length));
  });

  test('图片文件不在时画占位，不抛异常', () async {
    final fonts = await loadFonts();
    final dir = await Directory.systemTemp.createTemp('note_pdf_missing');
    addTearDown(() => dir.delete(recursive: true));

    final bytes = await render(
      '![没了](attachments/nope.jpg)',
      attachmentsDir: dir,
      fonts: fonts,
    );
    expect(bytes.length, greaterThan(1000));
    expect(utf8.decode(bytes.sublist(0, 4)), '%PDF');
  });

  test('长笔记会分成多页', () async {
    final fonts = await loadFonts();
    final markdown = List.generate(
      120,
      (i) => '第 $i 段：这是一段用来把文档撑到多页的笔记内容，'
          '顺便检查分页时不会把文字切丢。',
    ).join('\n\n');

    final document = await buildNotePdfDocument(
      makeTask(),
      markdown: markdown,
      fonts: fonts,
      now: DateTime(2026, 12, 4),
    );
    await document.save();
    expect(document.document.pdfPageList.pages.length, greaterThan(1));
  });

  test('竖长截图会分页铺满，而不是缩成一小条', () async {
    final fonts = await loadFonts();
    final dir = await Directory.systemTemp.createTemp('note_pdf_tall');
    addTearDown(() => dir.delete(recursive: true));

    // 200×1600 的细长图：按正文宽度放大会远超一页高，必须切段
    final raw = img.Image(width: 200, height: 1600);
    img.fill(raw, color: img.ColorRgb8(200, 120, 80));
    await File('${dir.path}/tall.jpg').writeAsBytes(img.encodeJpg(raw));

    final document = await buildNotePdfDocument(
      makeTask(),
      markdown: '![长截图](attachments/tall.jpg)',
      attachmentsDir: dir,
      fonts: fonts,
      now: DateTime(2026, 12, 4),
    );
    await document.save();
    expect(document.document.pdfPageList.pages.length, greaterThan(1));
  });

  test('没有附件的目录也能导出（图片全走占位）', () async {
    final fonts = await loadFonts();
    final bytes = await render(
      '# 标题\n\n正文\n\n![图](attachments/a.jpg)',
      fonts: fonts,
    );
    expect(utf8.decode(bytes.sublist(0, 4)), '%PDF');
  });
}
