// 本地出图 / 测量用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/task_tile_align_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查单行标题是否在卡片里上下居中；
// 同时打印每张卡片的几何，便于量化偏差。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/widgets/task_tile.dart';

final DateTime _today = DateTime(2026, 11, 18);

Future<void> _loadNoto() async {
  final loader = FontLoader('NotoSansSC');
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

Task _task({
  required String id,
  required String title,
  String notes = '',
  bool done = false,
  int priority = 0,
}) {
  return Task(
    id: id,
    title: title,
    notes: notes,
    dueAt: _today,
    done: done,
    deleted: false,
    sortOrder: 0,
    createdAt: _today,
    updatedAt: _today,
    completedAt: done ? _today : null,
    recurrence: '',
    priority: priority,
  );
}

void main() {
  setUpAll(() async {
    await _loadNoto();
  });

  testWidgets('measure: 单行标题垂直居中', (tester) async {
    tester.view.physicalSize = const Size(393 * 3, 460 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tasks = [
      _task(id: 'one', title: '更新ipm动态库测试倒车行走'),
      _task(id: 'two', title: '优化卡帧时的行走跟踪', notes: '卡帧不能进行pid运算'),
      _task(id: 'han', title: '更新系统参数再看一眼'),
      _task(id: 'done', title: '已完成的一条', done: true),
      _task(id: 'long', title: 'A-230/A-210 申请软件著作权'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            children: [
              for (final t in tasks)
                TaskTile(task: t, onToggle: () {}, onTap: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final t in tasks) {
      final card = tester.getRect(
        find
            .ancestor(
              of: find.text(t.title),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      final text = tester.getRect(find.text(t.title));
      debugPrint(
        '[${t.id}] card=$card text=$text '
        'textCenter=${text.center.dy.toStringAsFixed(2)} '
        'cardCenter=${card.center.dy.toStringAsFixed(2)} '
        'delta=${(text.center.dy - card.center.dy).toStringAsFixed(2)}',
      );
    }

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/task_tile_align.png'),
    );
  });

  testWidgets('preview: 单行标题居中（深色）', (tester) async {
    tester.view.physicalSize = const Size(393 * 3, 460 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tasks = [
      _task(id: 'one', title: '更新ipm动态库测试倒车行走'),
      _task(id: 'two', title: '优化卡帧时的行走跟踪', notes: '卡帧不能进行pid运算'),
      _task(id: 'han', title: '更新系统参数再看一眼'),
      _task(id: 'prio', title: '高优先级的一条', priority: 2),
      _task(id: 'long', title: 'A-230/A-210 申请软件著作权'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            children: [
              for (final t in tasks)
                TaskTile(task: t, onToggle: () {}, onTap: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/task_tile_align_dark.png'),
    );
  });
}
