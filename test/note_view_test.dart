// NoteView 的图片刷新测试。
//
// 这是整个图片同步里最容易「看起来坏了」的地方：文件先不存在、后下载完成
// 时，只调 setState 是不够的 —— `FileImage` 的 `==` 只比 path 和 scale，
// Image 会认为 provider 没变而不重新读盘，界面永远停在「图片缺失」。
// 解法是给 Image 一个会变的 key，这个测试就是在锁住那条 key。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/features/tasks/widgets/note_view.dart';

/// 1x1 透明 PNG。测试里不需要真的解码，只要 provider 能构造出来。
final Uint8List _onePixelPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('note_view_revision_test');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Widget build(int revision) {
    return MaterialApp(
      home: Scaffold(
        body: NoteView(
          source: '笔记正文\n\n![图片](attachments/x.jpg)\n',
          attachmentsDir: dir,
          revision: revision,
          imageProviderBuilder: (_, __) => MemoryImage(_onePixelPng),
        ),
      ),
    );
  }

  testWidgets('revision 变化时 Image 的 key 跟着变（强制重新读盘）', (tester) async {
    await tester.pumpWidget(build(0));
    expect(find.byType(Image), findsOneWidget);
    expect(
      tester.widget<Image>(find.byType(Image)).key,
      const ValueKey('x.jpg@0'),
    );

    // 页面在每张图下载完成后把 revision +1：key 必须变，否则不会重载。
    await tester.pumpWidget(build(1));
    expect(
      tester.widget<Image>(find.byType(Image)).key,
      const ValueKey('x.jpg@1'),
    );

    await tester.pumpWidget(build(2));
    expect(
      tester.widget<Image>(find.byType(Image)).key,
      const ValueKey('x.jpg@2'),
    );
  });

  testWidgets('没有图片目录时显示「图片缺失」而不是崩', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteView(
            source: '![图片](attachments/x.jpg)\n',
            attachmentsDir: null,
          ),
        ),
      ),
    );
    expect(find.text('图片缺失'), findsOneWidget);
  });

  testWidgets('图片还在取回时不报缺失，取回后才换成真图', (tester) async {
    Widget build({required Set<String> pending, int revision = 0}) {
      return MaterialApp(
        home: Scaffold(
          body: NoteView(
            source: '笔记正文\n\n![图片](attachments/y.jpg)\n',
            attachmentsDir: dir,
            pendingImages: pending,
            revision: revision,
            imageProviderBuilder: (_, __) => MemoryImage(_onePixelPng),
          ),
        ),
      );
    }

    // 下载中：本地还没有这个文件，但不能说「缺失」——图只是在路上。
    await tester.pumpWidget(build(pending: const {'y.jpg'}));
    expect(find.text('正在取回图片…'), findsOneWidget);
    expect(find.text('图片缺失'), findsNothing);
    expect(find.byType(Image), findsNothing);

    // 落地：文件名离开 pending，换成真正的 Image。
    await tester.pumpWidget(build(pending: const <String>{}, revision: 1));
    expect(find.text('正在取回图片…'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('点任务清单的勾选框，按正文顺序回调序号', (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteView(
            source: '- 普通项不算\n- [ ] 第一条\n- [x] 第二条\n',
            onToggleCheck: taps.add,
          ),
        ),
      ),
    );

    // 第一颗是「第一条」（未勾），第二颗是「第二条」（已勾）：
    // 普通列表项不占号，序号只数真正的勾选框。
    await tester.tap(find.byIcon(Icons.check_box_outline_blank).first);
    await tester.tap(find.byIcon(Icons.check_box).first);
    expect(taps, <int>[0, 1]);
  });

  testWidgets('没接 onToggleCheck 时勾选框只是展示', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NoteView(source: '- [ ] 第一条\n'),
        ),
      ),
    );
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    // 点一下也不应崩（没有回调可走）。
    await tester.tap(find.byIcon(Icons.check_box_outline_blank));
  });
}
