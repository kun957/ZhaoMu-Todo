// 批量移动待办：纯规则、仓储筛选、页面交互三块分开测。
//
// 重点守住三条容易出错的规则：
// 1. 只动选中日期里的任务，收件箱和别的日期不碰；
// 2. 完成 / 未完成按所选类型筛，默认只挪未完成的；
// 3. 目标日期本身不在来源范围里，那天的任务不会被重新排到末尾。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/bulk_move.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/device_calendar_service.dart';
import 'package:todo/data/task_repository.dart';
import 'package:todo/features/calendar/calendar_page.dart';
import 'package:todo/features/calendar/calendar_providers.dart';
import 'package:todo/features/tasks/bulk_move_page.dart';
import 'package:todo/features/tasks/task_providers.dart';

final DateTime _today = DateTime(2026, 11, 19);
final DateTime _day17 = DateTime(2026, 11, 17);
final DateTime _day18 = DateTime(2026, 11, 18);

void main() {
  group('纯逻辑', () {
    test('DaySelection 去重、按天归一、toggle 与值判等', () {
      final selection = DaySelection([
        DateTime(2026, 11, 19, 18, 30),
        _day17,
        DateTime(2026, 11, 19, 7),
      ]);

      expect(selection.days, [_day17, DateTime(2026, 11, 19)]);
      expect(selection.length, 2);
      expect(selection.contains(DateTime(2026, 11, 19, 23, 59)), isTrue);
      expect(selection.contains(_day18), isFalse);

      final added = selection.toggle(_day18);
      expect(added.days, [_day17, _day18, DateTime(2026, 11, 19)]);
      expect(added.contains(_day18), isTrue);

      final removed = added.toggle(_day18);
      expect(removed.contains(_day18), isFalse);
      expect(removed, selection, reason: '同样的日期集合必须判等，provider family 才能命中');

      expect(
        DaySelection([_day17, DateTime(2026, 11, 19)]).hashCode,
        selection.hashCode,
      );
      expect(selection.cleared.isEmpty, isTrue);
    });

    test('连续日期压成一段，中间断开的分成多段', () {
      final wholeMonth =
          daySpans([for (var d = 1; d <= 30; d++) DateTime(2026, 11, d)]);
      expect(wholeMonth.length, 1);
      expect(wholeMonth.single.start, DateTime(2026, 11, 1));
      expect(wholeMonth.single.end, DateTime(2026, 12, 1), reason: '右开区间');

      final split = daySpans([_day17, _day18, DateTime(2026, 11, 21)]);
      expect(split.length, 2);
      expect(split.first.start, _day17);
      expect(split.first.end, DateTime(2026, 11, 19));
      expect(split.last.start, DateTime(2026, 11, 21));
      expect(split.last.end, DateTime(2026, 11, 22));

      // 跨月连续（10/31 + 11/1）也要并成一段
      final across = daySpans([DateTime(2026, 10, 31), DateTime(2026, 11, 1)]);
      expect(across.length, 1);
      expect(across.single.end, DateTime(2026, 11, 2));

      expect(daySpans(const []), isEmpty);
    });

    test('摘要文案：空、短列表、超长列表', () {
      expect(selectedDaysLabel(DaySelection()), '还没有选日期');
      expect(
        selectedDaysLabel(DaySelection([_day17])),
        '11月17日',
      );
      expect(
        selectedDaysLabel(
          DaySelection([
            _day17,
            _day18,
            DateTime(2026, 11, 19),
            DateTime(2026, 11, 20),
          ]),
        ),
        '11月17日、11月18日、11月19日 等 4 天',
      );
    });

    test('目标日期标签不把过去的日期说成逾期', () {
      expect(moveTargetLabel(_today, _today), '今天');
      expect(moveTargetLabel(DateTime(2026, 11, 20), _today), '明天');
      expect(moveTargetLabel(_day18, _today), '昨天');
      expect(moveTargetLabel(DateTime(2026, 10, 1), _today), '10月1日');
    });
  });

  group('仓储层', () {
    late AppDatabase db;
    late TaskRepository repository;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repository = TaskRepository(db);
    });

    tearDown(() => db.close());

    Future<void> addTask({
      required String id,
      required String title,
      DateTime? due,
      bool done = false,
      bool deleted = false,
      double sortOrder = 1000,
    }) async {
      final now = DateTime(2026, 11, 19, 9);
      await db.into(db.tasks).insert(
            Task(
              id: id,
              title: title,
              notes: '',
              dueAt: due,
              priority: 1,
              done: done,
              deleted: deleted,
              sortOrder: sortOrder,
              createdAt: now,
              updatedAt: now,
              completedAt: done ? now : null,
              recurrence: '',
            ),
          );
    }

    test('watchOnDays 只读选中日期，跳过收件箱和墓碑', () async {
      await addTask(id: 'd17', title: '17 号', due: _day17);
      await addTask(id: 'd18', title: '18 号', due: _day18);
      await addTask(id: 'd19', title: '19 号', due: _today);
      await addTask(
        id: 'gone',
        title: '已删除',
        due: _day18,
        deleted: true,
      );
      await addTask(id: 'inbox', title: '收件箱');

      final tasks = await repository.watchOnDays([_day17, _day18]).first;
      expect(tasks.map((task) => task.id), ['d17', 'd18']);
    });

    test('moveDaysToDay 默认只挪未完成，已完成和目标日期不动', () async {
      await addTask(id: 'a', title: '17 未完成', due: _day17);
      await addTask(id: 'b', title: '17 已完成', due: _day17, done: true);
      await addTask(id: 'c', title: '18 未完成', due: _day18, sortOrder: 2000);
      await addTask(id: 'target', title: '19 本来就有', due: _today);
      await addTask(id: 'inbox', title: '收件箱');

      final moved = await repository.moveDaysToDay(
        fromDays: [_day17, _day18],
        to: _today,
      );
      expect(moved, 2);

      final rows = {
        for (final task in await db.select(db.tasks).get()) task.id: task,
      };
      expect(rows['a']!.dueAt, _today);
      expect(rows['c']!.dueAt, _today);
      expect(rows['b']!.dueAt, _day17, reason: '已完成默认不挪');
      expect(rows['target']!.dueAt, _today);
      expect(rows['inbox']!.dueAt, isNull);
      expect(
        rows['target']!.sortOrder,
        lessThan(rows['a']!.sortOrder),
        reason: '原来的任务在前，移进来的接在后面',
      );
    });

    test('勾上已完成后可以一起挪；两类都不选时什么都不做', () async {
      await addTask(id: 'open', title: '未完成', due: _day17);
      await addTask(id: 'done', title: '已完成', due: _day17, done: true);

      expect(
        await repository.moveDaysToDay(
          fromDays: [_day17],
          to: _today,
          includeOpen: false,
          includeDone: false,
        ),
        0,
        reason: '至少选一类',
      );

      final moved = await repository.moveDaysToDay(
        fromDays: [_day17],
        to: _today,
        includeOpen: false,
        includeDone: true,
      );
      expect(moved, 1);

      final rows = {
        for (final task in await db.select(db.tasks).get()) task.id: task,
      };
      expect(rows['done']!.dueAt, _today);
      expect(rows['open']!.dueAt, _day17);
    });

    test('目标日期也在来源里时，那天的任务不会被重新排序', () async {
      await addTask(id: 'target', title: '19 号', due: _today, sortOrder: 500);
      await addTask(id: 'other', title: '18 号', due: _day18, sortOrder: 900);

      final moved = await repository.moveDaysToDay(
        fromDays: [_today, _day18],
        to: _today,
      );
      expect(moved, 1);

      final rows = {
        for (final task in await db.select(db.tasks).get()) task.id: task,
      };
      expect(rows['other']!.dueAt, _today);
      expect(rows['target']!.sortOrder, 500, reason: '目标日原有任务不动');
    });

    test('空日期直接返回 0', () async {
      expect(
        await repository.moveDaysToDay(fromDays: const [], to: _today),
        0,
      );
    });
  });

  group('批量移动页', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() => db.close());

    Future<void> addTask({
      required String id,
      required String title,
      DateTime? due,
      bool done = false,
      double sortOrder = 1000,
    }) async {
      final now = DateTime(2026, 11, 19, 9);
      await db.into(db.tasks).insert(
            Task(
              id: id,
              title: title,
              notes: '',
              dueAt: due,
              priority: 1,
              done: done,
              deleted: false,
              sortOrder: sortOrder,
              createdAt: now,
              updatedAt: now,
              completedAt: done ? now : null,
              recurrence: '',
            ),
          );
    }

    Future<ProviderContainer> pumpPage(WidgetTester tester) async {
      tester.view.physicalSize = const Size(420, 1500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWith((ref) => db),
          todayProvider.overrideWith((ref) => _today),
          selectedDateProvider.overrideWith((ref) => _today),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const BulkMovePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('多选日期，默认把未完成待办移到今天', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _day17);
      await addTask(id: 'b', title: '回邮件', due: _day17, sortOrder: 2000);
      await addTask(id: 'c', title: '看日志', due: _day18);
      await addTask(id: 'd', title: '已完成的活', due: _day18, done: true);
      await addTask(id: 'e', title: '今天本来就有', due: _today);

      await pumpPage(tester);

      expect(find.text('还没有可移动的待办'), findsOneWidget);
      expect(find.text('先在日历上点选日期，可以选多天'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('bulk_day_2026-11-17')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bulk_day_2026-11-18')));
      await tester.pumpAndSettle();

      expect(find.text('已选 2 天'), findsOneWidget);
      expect(find.text('未完成 3'), findsOneWidget);
      expect(find.text('已完成 1'), findsOneWidget);
      expect(find.text('移动 3 条'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '移动 3 条'));
      await tester.pumpAndSettle();

      expect(find.text('已把 3 条待办移到今天'), findsOneWidget);
      final rows = {
        for (final task in await db.select(db.tasks).get()) task.id: task,
      };
      expect(rows['a']!.dueAt, _today);
      expect(rows['b']!.dueAt, _today);
      expect(rows['c']!.dueAt, _today);
      expect(rows['d']!.dueAt, _day18, reason: '已完成默认不挪');
      expect(rows['e']!.dueAt, _today);

      // 挪完只剩一条已完成，勾上它还能继续挪
      expect(find.text('未完成 0'), findsOneWidget);
      expect(find.text('已完成 1'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilterChip, '已完成 1'));
      await tester.pumpAndSettle();
      expect(find.text('移动 1 条'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '移动 1 条'));
      await tester.pumpAndSettle();
      expect(find.text('已把 1 条待办移到今天'), findsOneWidget);
      expect(
        (await db.select(db.tasks).get())
            .firstWhere((task) => task.id == 'd')
            .dueAt,
        _today,
      );
    });

    testWidgets('可以改到明天，也可以只挪已完成', (tester) async {
      await addTask(id: 'open', title: '未完成的活', due: _day18);
      await addTask(id: 'done', title: '做完的活', due: _day18, done: true);
      await addTask(id: 'target', title: '今天本来就有', due: _today);

      await pumpPage(tester);

      await tester.tap(find.widgetWithText(ChoiceChip, '明天'));
      await tester.pumpAndSettle();
      expect(find.text('目标：11月20日 周五'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('bulk_day_2026-11-18')));
      await tester.pumpAndSettle();
      expect(find.text('未完成 1'), findsOneWidget);
      expect(find.text('已完成 1'), findsOneWidget);

      // 两类都不选时按钮不可用
      await tester.tap(find.widgetWithText(FilterChip, '未完成 1'));
      await tester.pumpAndSettle();
      expect(find.text('至少要选一类：未完成或已完成'), findsOneWidget);
      expect(find.text('移动'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilterChip, '已完成 1'));
      await tester.pumpAndSettle();
      expect(find.text('移动 1 条'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '移动 1 条'));
      await tester.pumpAndSettle();

      expect(find.text('已把 1 条待办移到明天'), findsOneWidget);
      final rows = {
        for (final task in await db.select(db.tasks).get()) task.id: task,
      };
      expect(rows['done']!.dueAt, DateTime(2026, 11, 20));
      expect(rows['open']!.dueAt, _day18, reason: '未完成没勾，不该动');
      expect(rows['target']!.dueAt, _today);
    });

    testWidgets('目标日期也在选中范围时，不重复移动那天的待办', (tester) async {
      await addTask(id: 'target', title: '今天本来就有', due: _today);

      await pumpPage(tester);

      await tester.tap(find.byKey(const ValueKey('bulk_day_2026-11-19')));
      await tester.pumpAndSettle();

      expect(find.text('已选 1 天'), findsOneWidget);
      expect(find.text('未完成 0'), findsOneWidget);
      expect(
        find.text('目标日期上还有 1 条待办，它们已经在那天，不会重复移动'),
        findsOneWidget,
      );
      expect(find.text('还没有可移动的待办'), findsOneWidget);
      expect(find.text('移动'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '移动'));
      await tester.pumpAndSettle();
      expect(
        (await db.select(db.tasks).get()).single.dueAt,
        _today,
        reason: '点了也不该改数据',
      );
    });

    testWidgets('「整月」「有待办」「清空」都能快速改选中范围', (tester) async {
      await addTask(id: 'a', title: '17 号', due: _day17);
      await addTask(id: 'b', title: '19 号', due: _today);

      await pumpPage(tester);

      await tester.tap(find.widgetWithText(ActionChip, '整月'));
      await tester.pumpAndSettle();
      expect(find.text('已选 30 天'), findsOneWidget, reason: '2026 年 11 月有 30 天');

      await tester.tap(find.widgetWithText(TextButton, '清空'));
      await tester.pumpAndSettle();
      expect(find.text('已选 0 天'), findsOneWidget);

      await tester.tap(find.widgetWithText(ActionChip, '有待办'));
      await tester.pumpAndSettle();
      // 17 和 19 都只有未完成任务；19 是目标日期，会被排除
      expect(find.text('已选 1 天'), findsOneWidget);
      expect(find.text('11月17日'), findsOneWidget);
    });

    testWidgets('日历页顶栏的入口能打开批量移动页', (tester) async {
      // 月历的收起状态读本地偏好，测试里给一份内存实现
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          databaseProvider.overrideWith((ref) => db),
          todayProvider.overrideWith((ref) => _today),
          selectedDateProvider.overrideWith((ref) => _today),
          monthTasksProvider.overrideWith(
            (ref, month) => Stream<List<Task>>.value(const <Task>[]),
          ),
          monthDeviceEventsProvider.overrideWith(
            (ref, month) => Future.value(
              const DeviceEventsResult(events: [], calendarCount: 0),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const CalendarPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('批量移动待办'), findsOneWidget);
      await tester.tap(find.byTooltip('批量移动待办'));
      await tester.pumpAndSettle();

      expect(find.byType(BulkMovePage), findsOneWidget);
    });
  });
}
