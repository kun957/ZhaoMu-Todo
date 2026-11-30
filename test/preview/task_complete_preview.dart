// 本地出图 / 排查用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/task_complete_preview.dart --update-goldens
//
// 勾选动画的几个瞬间：点下去、勾选停住、淡出下沉、空间收掉。
// 用来确认「先看见勾上，再沉下去」这条时间轴读起来不突兀。
//
// 这里刻意用静态任务列表、不接数据库：要看的是动画本身。
// （写库被推迟到动画结束后才发生，所以静态列表在这几帧里和真实页面一致。）
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_list_view.dart';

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

/// 勾选框用的是 Material Icons。测试环境默认没有这个字体，图标会渲染成
/// 一个方框——而这段动画重点就在勾选上，所以从 SDK 缓存里把它读进来。
Future<void> _loadMaterialIcons() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final file = File(
    '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  );
  if (!file.existsSync()) return;
  final bytes = await file.readAsBytes();
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
  await loader.load();
}

Task _task({
  required String id,
  required String title,
  String notes = '',
  bool done = false,
  int priority = 0,
  double order = 0,
}) {
  return Task(
    id: id,
    title: title,
    notes: notes,
    dueAt: _today,
    done: done,
    deleted: false,
    sortOrder: order,
    createdAt: _today,
    updatedAt: _today,
    completedAt: done ? _today : null,
    recurrence: '',
    priority: priority,
  );
}

final _tasks = [
  _task(
    id: 'p1',
    title: '把每台设备都改成滑窗偏移特征点算法',
    notes: '先拿一台试，跑通再推全量',
    priority: 2,
    order: 1000,
  ),
  _task(
    id: 'p2',
    title: '把采集的激光线图发给他们',
    priority: 1,
    order: 2000,
  ),
  _task(id: 'p3', title: '整理一下这周的测试记录', order: 3000),
  _task(id: 'd1', title: '显示实际值和目标跟踪值', done: true, order: 4000),
  _task(
    id: 'd2',
    title: 'L3看看走不直的问题',
    notes: '看下debug日志',
    done: true,
    order: 5000,
  ),
];

void main() {
  setUpAll(() async {
    await _loadNoto();
    await _loadMaterialIcons();
  });

  Future<void> pumpList(WidgetTester tester) async {
    tester.view.physicalSize = const Size(393 * 3, 560 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWith((ref) => db)],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: Scaffold(
            body: SafeArea(child: TaskListView(tasks: _tasks)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> shoot(WidgetTester tester, String name) {
    return expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('preview: 勾选动画关键帧', (tester) async {
    await pumpList(tester);

    await shoot(tester, 'complete_0_list');

    // 点第二条（中间那条），时间轴从这一下开始算。
    await tester.tap(find.byTooltip('标记为已完成').at(1));
    await tester.pump();
    await shoot(tester, 'complete_1_tap');

    // 勾选已经落定，停在原地
    await tester.pump(const Duration(milliseconds: 140));
    await shoot(tester, 'complete_2_checked');

    // 停在原地的那一段快走完（淡出还没开始）
    await tester.pump(const Duration(milliseconds: 140));
    await shoot(tester, 'complete_3_sinking');

    // 淡出中，空间开始收
    await tester.pump(const Duration(milliseconds: 80));
    await shoot(tester, 'complete_4_gone');

    // 把延迟写库的计时器走完，别留 pending timer
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
  });

  testWidgets('preview: 恢复动画关键帧', (tester) async {
    await pumpList(tester);

    await shoot(tester, 'restore_0_list');

    // 点第一条「已完成」，时间轴从这一下开始算。
    await tester.tap(find.byTooltip('标记为未完成').first);
    await tester.pump();
    await shoot(tester, 'restore_1_tap');

    // 已经变回没做完的样子，还停在原地
    await tester.pump(const Duration(milliseconds: 140));
    await shoot(tester, 'restore_2_hold');

    // 向上浮走、淡出
    await tester.pump(const Duration(milliseconds: 140));
    await shoot(tester, 'restore_3_floating');

    // 空间收掉
    await tester.pump(const Duration(milliseconds: 80));
    await shoot(tester, 'restore_4_gone');

    // 把延迟写库 + 清理「刚恢复」标记的计时器都走完
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  });
}
