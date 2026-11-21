// 重要程度标识的回归测试。
//
// 背景：用户要求把标题前的「小圆点」改成和第三方待办 App 一样的
// 「整行左侧一条竖线」。这里锁住两件事：
// 1. 有优先级时，竖线贴卡片左边缘、宽 3dp、贯穿整行；
// 2. 低优先级（0）不画竖线，别给普通任务加戏。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/widgets/task_tile.dart';

Task makeTask({int priority = 1, bool done = false, String notes = ''}) {
  final day = DateTime(2026, 11, 18);
  return Task(
    id: 't1',
    title: 'L3看看走不直的问题',
    done: done,
    dueAt: day,
    createdAt: day,
    updatedAt: day,
    sortOrder: 1,
    priority: priority,
    notes: notes,
    recurrence: '',
    deleted: false,
  );
}

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      theme: AppTheme.light(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ListView(children: [child]),
        ),
      ),
    );
  }

  Future<void> pumpTile(WidgetTester tester, Task task) async {
    await tester.pumpWidget(
      wrap(TaskTile(task: task, onToggle: () {}, onTap: () {})),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('高优先级在卡片左侧画一条竖线', (tester) async {
    await pumpTile(tester, makeTask(priority: 2, notes: '看下debug日志'));

    final strip = find.byKey(const ValueKey('task-priority-strip'));
    expect(strip, findsOneWidget, reason: '高优先级应该有竖线');

    final stripRect = tester.getRect(strip);
    final tileRect = tester.getRect(find.byType(TaskTile));
    // 卡片自带 1dp 边框，竖线贴在边框内侧，所以允许 1dp 的差
    expect(
      stripRect.left - tileRect.left,
      lessThanOrEqualTo(1.0),
      reason: '竖线要贴卡片左边缘',
    );
    expect(stripRect.width, 3, reason: '竖线宽度 3dp');
    expect(
      stripRect.height,
      greaterThan(40),
      reason: '竖线应贯穿整行，而不是标题前的一个点',
    );

    final container = tester.widget<AnimatedContainer>(strip);
    expect(
      (container.decoration as BoxDecoration?)?.color,
      priorityColor(2),
      reason: '竖线用优先级对应的颜色',
    );
  });

  testWidgets('中优先级也有竖线，颜色按档位区分', (tester) async {
    await pumpTile(tester, makeTask(priority: 1));

    final strip = find.byKey(const ValueKey('task-priority-strip'));
    expect(strip, findsOneWidget);
    final container = tester.widget<AnimatedContainer>(strip);
    expect((container.decoration as BoxDecoration?)?.color, priorityColor(1));
  });

  testWidgets('低优先级不画竖线', (tester) async {
    await pumpTile(tester, makeTask(priority: 0));
    expect(find.byKey(const ValueKey('task-priority-strip')), findsNothing);
  });

  testWidgets('已完成的条目竖线仍在，但不抢视线', (tester) async {
    await pumpTile(tester, makeTask(priority: 2, done: true));

    final strip = find.byKey(const ValueKey('task-priority-strip'));
    expect(strip, findsOneWidget);
    final container = tester.widget<AnimatedContainer>(strip);
    final color = (container.decoration as BoxDecoration?)?.color;
    expect(color, isNotNull);
    expect(color!.a, lessThan(1.0), reason: '完成态的竖线应压暗');
  });
}
