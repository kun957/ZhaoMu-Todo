// 桌面悬浮小窗（FloatingCard）的交互回归：
// 只列今天和逾期的未完成待办、点圆圈能完成、点标题回到那一天。
//
// 窗口本身的缩放/置顶在 DesktopShell 里，靠 window_manager 调系统 API，
// 单元测试环境跑不了，所以这里只盯卡片这一层。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/floating_card.dart';
import 'package:todo/features/tasks/task_providers.dart';

void main() {
  final today = DateTime(2026, 12, 5);

  ({AppDatabase db, ProviderContainer container}) makeHarness() {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWith((ref) => db)],
    );
    // 固定「今天」，否则断言会随真实日期漂移。
    container.read(todayProvider.notifier).state = today;
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    return (db: db, container: container);
  }

  Widget wrap(ProviderContainer container, Widget child) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: AppTheme.light(), home: child),
    );
  }

  Future<void> insertTask(
    AppDatabase db, {
    required String id,
    required String title,
    DateTime? due,
    bool done = false,
  }) {
    return db.into(db.tasks).insert(
          Task(
            id: id,
            title: title,
            notes: '',
            dueAt: due,
            priority: 1,
            done: done,
            deleted: false,
            sortOrder: 1000,
            createdAt: today,
            updatedAt: today,
            completedAt: done ? today : null,
            recurrence: '',
          ),
        );
  }

  testWidgets('只列今天和逾期的未完成待办', (tester) async {
    final harness = makeHarness();
    await insertTask(
      harness.db,
      id: 'overdue',
      title: '交房租',
      due: DateTime(2026, 12, 4),
    );
    await insertTask(harness.db, id: 'today', title: '买牛奶', due: today);
    await insertTask(
      harness.db,
      id: 'done',
      title: '早就做完了',
      due: today,
      done: true,
    );

    await tester.pumpWidget(wrap(harness.container, const FloatingCard()));
    await tester.pumpAndSettle();

    expect(find.text('交房租'), findsOneWidget);
    expect(find.text('买牛奶'), findsOneWidget);
    expect(find.text('早就做完了'), findsNothing);
    expect(find.text('逾期'), findsOneWidget);
    expect(find.text('共 2 条 · 点圆圈完成，点标题回到那天'), findsOneWidget);
  });

  testWidgets('点圆圈就把这条勾掉，卡片上随之消失', (tester) async {
    final harness = makeHarness();
    await insertTask(harness.db, id: 'a', title: '交房租', due: DateTime(2026, 12, 4));
    await insertTask(harness.db, id: 'b', title: '买牛奶', due: today);

    await tester.pumpWidget(wrap(harness.container, const FloatingCard()));
    await tester.pumpAndSettle();

    // 列表顺序是「逾期在前、今天在后」，所以最后一个圆圈对应「买牛奶」。
    await tester.tap(find.byIcon(Icons.radio_button_unchecked).last);
    await tester.pumpAndSettle();

    expect(find.text('买牛奶'), findsNothing);
    final task =
        await (harness.db.select(harness.db.tasks)..where((t) => t.id.equals('b')))
            .getSingle();
    expect(task.done, isTrue);
  });

  testWidgets('点标题会把首页日期切到这条任务那天', (tester) async {
    final harness = makeHarness();
    await insertTask(
      harness.db,
      id: 'a',
      title: '交房租',
      due: DateTime(2026, 12, 4),
    );

    await tester.pumpWidget(wrap(harness.container, const FloatingCard()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('交房租'));
    await tester.pumpAndSettle();

    expect(harness.container.read(selectedDateProvider), DateTime(2026, 12, 4));
    expect(harness.container.read(homeTabProvider), 0);
  });

  testWidgets('没有待办时给一句提示，而不是空白', (tester) async {
    final harness = makeHarness();

    await tester.pumpWidget(wrap(harness.container, const FloatingCard()));
    await tester.pumpAndSettle();

    expect(find.text('今天没有待办'), findsOneWidget);
    expect(find.text('拖动顶部可以挪动位置'), findsOneWidget);
  });
}
