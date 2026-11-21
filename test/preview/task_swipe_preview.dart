// 本地出图 / 排查用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/task_swipe_preview.dart --update-goldens
//
// 复现「已完成条目左滑删除显示异常」：按 TaskListView 真实结构摆一遍
// （未完成用 SliverList，已完成套 SizeTransition + FadeTransition），
// 再把一条未完成、一条已完成分别左滑展开，出图对比。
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

final _pending = [
  _task(
    id: 'p1',
    title: '坡口行走跟踪偏差距离和激光线跟踪点模式两个参数从系统参数里面获取',
    notes: '需要下发参数包测试',
    priority: 2,
  ),
  _task(id: 'p2', title: '把采集的激光线图发给他们', priority: 1),
];

final _done = [
  _task(id: 'd1', title: '显示实际值和目标跟踪值', done: true),
  _task(id: 'd2', title: 'L3看看走不直的问题', notes: '看下debug日志', done: true),
  _task(id: 'd3', title: '遥控器发送三路超声波数据', done: true),
];

Widget _list() {
  return CustomScrollView(
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList.builder(
          itemCount: _pending.length,
          itemBuilder: (context, index) => TaskTile(
            key: ValueKey(_pending[index].id),
            task: _pending[index],
            onToggle: () {},
            onTap: () {},
            onDelete: () {},
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverAnimatedList(
          initialItemCount: _done.length,
          itemBuilder: (context, index, animation) {
            final task = _done[index];
            return SizeTransition(
              sizeFactor: animation,
              child: FadeTransition(
                opacity: animation,
                child: TaskTile(
                  key: ValueKey('done_${task.id}'),
                  task: task,
                  onToggle: () {},
                  onTap: () {},
                  onDelete: () {},
                ),
              ),
            );
          },
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ],
  );
}

void main() {
  setUpAll(() async {
    await _loadNoto();
  });

  testWidgets('preview: 已完成 / 未完成条目左滑展开对比', (tester) async {
    tester.view.physicalSize = const Size(393 * 3, 470 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: Scaffold(body: _list()),
      ),
    );
    await tester.pumpAndSettle();

    // 两条都滑开：上面是未完成（正常），下面是已完成（异常）
    await tester.drag(find.text(_pending[0].title), const Offset(-120, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.text(_done[0].title), const Offset(-120, 0));
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/task_swipe_done.png'),
    );
  });
}
