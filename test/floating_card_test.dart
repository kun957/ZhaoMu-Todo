// 桌面悬浮小窗（FloatingCard）的交互回归：
// 只列今天和逾期的未完成待办、点圆圈能完成、点标题回到那一天、
// 排序胶囊能把列表换成另一种顺序。
//
// 窗口本身的缩放/置顶在 DesktopShell 里，靠 window_manager 调系统 API，
// 单元测试环境跑不了，所以这里只盯卡片这一层。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/task_sort.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/floating_card.dart';
import 'package:todo/features/tasks/task_providers.dart';

void main() {
  final today = DateTime(2026, 12, 5);

  late SharedPreferences prefs;

  setUp(() async {
    // 排序方式存在本地偏好里，卡片要读它，所以每个用例先给一份空的。
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  ({AppDatabase db, ProviderContainer container}) makeHarness() {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        sharedPreferencesProvider.overrideWith((ref) => prefs),
      ],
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

  /// 某段文字在屏幕上的纵坐标，用来断言列表先后。
  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  Future<void> insertTask(
    AppDatabase db, {
    required String id,
    required String title,
    DateTime? due,
    bool done = false,
    int priority = 1,
    double sortOrder = 1000,
  }) {
    return db.into(db.tasks).insert(
          Task(
            id: id,
            title: title,
            notes: '',
            dueAt: due,
            priority: priority,
            done: done,
            deleted: false,
            sortOrder: sortOrder,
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

  testWidgets('换排序方式，小窗里的顺序当场跟着变', (tester) async {
    final harness = makeHarness();
    // 同一天：低优先级先建、高优先级后建。自定义顺序 = 先建的在前，
    // 换成「紧急程度」后高优先级要顶到前面去。
    await insertTask(
      harness.db,
      id: 'low',
      title: '整理桌面',
      due: today,
      priority: 0,
      sortOrder: 1000,
    );
    await insertTask(
      harness.db,
      id: 'high',
      title: '交房租',
      due: today,
      priority: 2,
      sortOrder: 2000,
    );

    await tester.pumpWidget(wrap(harness.container, const FloatingCard()));
    await tester.pumpAndSettle();

    expect(harness.container.read(taskSortProvider), TaskSortMode.custom);
    expect(top(tester, '整理桌面'), lessThan(top(tester, '交房租')));

    // 点标题行里的胶囊，选「紧急程度」。
    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('紧急程度'));
    await tester.pumpAndSettle();

    expect(harness.container.read(taskSortProvider), TaskSortMode.priority);
    expect(top(tester, '交房租'), lessThan(top(tester, '整理桌面')));
    // 选完菜单要收掉，胶囊上的字也跟着换成新的。
    expect(find.text('紧急程度'), findsOneWidget);
  });

  testWidgets('逾期始终排在今天上面，排序只改组内先后', (tester) async {
    final harness = makeHarness();
    await insertTask(
      harness.db,
      id: 'overdue',
      title: '交房租',
      due: DateTime(2026, 12, 4),
      priority: 0,
    );
    await insertTask(
      harness.db,
      id: 'today',
      title: '买牛奶',
      due: today,
      priority: 2,
      sortOrder: 2000,
    );

    await tester.pumpWidget(wrap(harness.container, const FloatingCard()));
    await tester.pumpAndSettle();

    // 切成「紧急程度」：今天那条优先级更高，但欠着的房租还是排在最上面。
    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('紧急程度'));
    await tester.pumpAndSettle();

    expect(top(tester, '交房租'), lessThan(top(tester, '买牛奶')));
  });
}
