// 待办排序的回归测试。
//
// 背景：用户要求待办列表能按「时间 / 紧急程度 / 自定义」三种方式排序。
// 这里锁住四件事：
// 1. 三种排序的先后规则（含没有日期的任务沉底、同优先级按时间）；
// 2. 排序方式存在本地，默认「自定义」，认不出来的值回到默认；
// 3. 只有自定义排序下才出现可拖拽列表；
// 4. 全部待办按紧急程度排列时，卡片第二行补出截止日期。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/task_sort.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_list_view.dart';
import 'package:todo/features/tasks/widgets/task_sort_button.dart';
import 'package:todo/features/tasks/widgets/task_tile.dart';

final DateTime _base = DateTime(2026, 11, 21);
final DateTime _today = DateTime(2026, 11, 21);

Task makeTask({
  required String id,
  String title = '任务',
  DateTime? dueAt,
  int priority = 1,
  bool done = false,
  double sortOrder = 1000,
  double? priorityRank,
  DateTime? createdAt,
}) {
  return Task(
    id: id,
    title: title,
    notes: '',
    dueAt: dueAt,
    priority: priority,
    done: done,
    deleted: false,
    sortOrder: sortOrder,
    priorityRank: priorityRank,
    createdAt: createdAt ?? _base,
    updatedAt: _base,
    completedAt: done ? _base : null,
    recurrence: '',
  );
}

List<String> idsOf(List<Task> tasks) => [for (final task in tasks) task.id];

void main() {
  group('按时间排序', () {
    test('先到期的在前，没有日期的沉到最后', () {
      final sorted = sortedTasks(
        [
          makeTask(id: 'inbox'),
          makeTask(id: 'next-week', dueAt: DateTime(2026, 11, 28)),
          makeTask(id: 'today', dueAt: _today),
        ],
        TaskSortMode.dueDate,
      );
      expect(idsOf(sorted), ['today', 'next-week', 'inbox']);
    });

    test('同一天按创建时间，先建的在前', () {
      final sorted = sortedTasks(
        [
          makeTask(
            id: 'later',
            dueAt: _today,
            createdAt: DateTime(2026, 11, 20, 18),
          ),
          makeTask(
            id: 'earlier',
            dueAt: _today,
            createdAt: DateTime(2026, 11, 20, 9),
          ),
        ],
        TaskSortMode.dueDate,
      );
      expect(idsOf(sorted), ['earlier', 'later']);
    });
  });

  group('按紧急程度排序', () {
    test('高优先级在前，低优先级在后', () {
      final sorted = sortedTasks(
        [
          makeTask(id: 'low', priority: 0),
          makeTask(id: 'high', priority: 2),
          makeTask(id: 'mid', priority: 1),
        ],
        TaskSortMode.priority,
      );
      expect(idsOf(sorted), ['high', 'mid', 'low']);
    });

    test('同一优先级里先到期的在前，没有日期的沉底', () {
      final sorted = sortedTasks(
        [
          makeTask(id: 'undated', priority: 2),
          makeTask(id: 'later', priority: 2, dueAt: DateTime(2026, 11, 25)),
          makeTask(id: 'sooner', priority: 2, dueAt: _today),
        ],
        TaskSortMode.priority,
      );
      expect(idsOf(sorted), ['sooner', 'later', 'undated']);
    });

    test('组里拖过顺序后，手动顺序优先于时间', () {
      final sorted = sortedTasks(
        [
          makeTask(
            id: 'later-but-first',
            priority: 2,
            dueAt: DateTime(2026, 11, 25),
            priorityRank: 1000,
          ),
          makeTask(
            id: 'sooner-but-second',
            priority: 2,
            dueAt: _today,
            priorityRank: 2000,
          ),
        ],
        TaskSortMode.priority,
      );
      expect(
        idsOf(sorted),
        ['later-but-first', 'sooner-but-second'],
        reason: '拖过的组按 priorityRank 排，不再按时间',
      );
    });

    test('没排在组里的任务（rank 为空）落在后面，它们之间按时间', () {
      final sorted = sortedTasks(
        [
          makeTask(
              id: 'loose-later', priority: 1, dueAt: DateTime(2026, 11, 25)),
          makeTask(id: 'ranked', priority: 1, priorityRank: 1000),
          makeTask(id: 'loose-sooner', priority: 1, dueAt: _today),
        ],
        TaskSortMode.priority,
      );
      expect(idsOf(sorted), ['ranked', 'loose-sooner', 'loose-later']);
    });
  });

  test('自定义排序按拖出来的 sortOrder', () {
    final sorted = sortedTasks(
      [
        makeTask(id: 'third', sortOrder: 3000),
        makeTask(id: 'first', sortOrder: 1000),
        makeTask(id: 'second', sortOrder: 2000),
      ],
      TaskSortMode.custom,
    );
    expect(idsOf(sorted), ['first', 'second', 'third']);
  });

  group('排序偏好', () {
    test('默认自定义，选择后写进本地', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(container.read(taskSortProvider), TaskSortMode.custom);

      await container
          .read(taskSortProvider.notifier)
          .select(TaskSortMode.priority);
      expect(container.read(taskSortProvider), TaskSortMode.priority);
      expect(prefs.getString('task_sort_mode'), 'priority');
    });

    test('启动时读回上次的选择', () async {
      SharedPreferences.setMockInitialValues({'task_sort_mode': 'dueDate'});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(container.read(taskSortProvider), TaskSortMode.dueDate);
    });

    test('认不出来的值回到自定义', () async {
      SharedPreferences.setMockInitialValues({'task_sort_mode': 'whatever'});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(container.read(taskSortProvider), TaskSortMode.custom);
    });
  });

  testWidgets('排序菜单能切换并记住选择，且不弹提示条', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: Center(child: TaskSortButton()),
          ),
        ),
      ),
    );

    // 默认是自定义排序，菜单里三种都在
    await tester.tap(find.byType(TaskSortButton));
    await tester.pumpAndSettle();
    expect(find.text('时间'), findsOneWidget);
    expect(find.text('紧急程度'), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);

    await tester.tap(find.text('紧急程度'));
    await tester.pumpAndSettle();

    expect(container.read(taskSortProvider), TaskSortMode.priority);
    expect(prefs.getString('task_sort_mode'), 'priority');
    // 选完就结束，不弹底部提示条——菜单里的勾已经说明当前用的是哪种
    expect(find.byType(SnackBar), findsNothing);
  });

  group('列表渲染', () {
    // 列表会读一次 taskRepositoryProvider，这里给整个文件一个内存库：
    // 不碰真实数据库文件，也不会触发 drift「重复打开数据库」的调试警告。
    late AppDatabase db;
    setUpAll(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
    tearDownAll(() => db.close());
    // 每个用例开始前清空任务，拖动那一条用例写进去的数据不会漏给下一个。
    setUp(() => db.delete(db.tasks).go());

    Widget wrap(Widget child) {
      return ProviderScope(
        overrides: [databaseProvider.overrideWith((ref) => db)],
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          theme: AppTheme.light(),
          home: Scaffold(body: child),
        ),
      );
    }

    testWidgets('按紧急程度渲染时高优先级在前，已完成仍沉底', (tester) async {
      final tasks = [
        makeTask(id: 'low', title: '低优先级的事', priority: 0),
        makeTask(id: 'high', title: '高优先级的事', priority: 2),
        makeTask(id: 'mid', title: '中优先级的事', priority: 1),
        makeTask(id: 'done', title: '已经做完的事', priority: 2, done: true),
      ];
      await tester.pumpWidget(
        wrap(
          TaskListView(
            tasks: tasks,
            sortMode: TaskSortMode.priority,
            allowReorder: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final highY = tester.getTopLeft(find.text('高优先级的事')).dy;
      final midY = tester.getTopLeft(find.text('中优先级的事')).dy;
      final lowY = tester.getTopLeft(find.text('低优先级的事')).dy;
      final doneY = tester.getTopLeft(find.text('已经做完的事')).dy;

      expect(highY, lessThan(midY));
      expect(midY, lessThan(lowY));
      expect(lowY, lessThan(doneY), reason: '已完成的任务不该插到未完成中间');
    });

    testWidgets('紧急程度下按优先级分段，每段各自可拖', (tester) async {
      final tasks = [
        makeTask(id: 'low', title: '低优先级的事', priority: 0),
        makeTask(id: 'high-a', title: '高优先级 A', priority: 2),
        makeTask(id: 'mid', title: '中优先级的事', priority: 1),
        makeTask(
          id: 'high-b',
          title: '高优先级 B',
          priority: 2,
          dueAt: DateTime(2026, 11, 22),
        ),
      ];

      await tester.pumpWidget(
        wrap(
          TaskListView(
            tasks: tasks,
            sortMode: TaskSortMode.priority,
            allowReorder: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 三种优先级都有任务：显示三个组标题，组标题之间按 高 → 中 → 低
      final highHeader = find.text('高优先级');
      final midHeader = find.text('中优先级');
      final lowHeader = find.text('低优先级');
      expect(highHeader, findsOneWidget);
      expect(midHeader, findsOneWidget);
      expect(lowHeader, findsOneWidget);
      expect(
        tester.getTopLeft(highHeader).dy,
        lessThan(tester.getTopLeft(midHeader).dy),
      );
      expect(
        tester.getTopLeft(midHeader).dy,
        lessThan(tester.getTopLeft(lowHeader).dy),
      );

      // 每一段都是独立的可拖列表：跨段拖不动，段内可以拖
      expect(find.byType(SliverReorderableList), findsNWidgets(3));
    });

    testWidgets('只有一种优先级时不显示分组标题', (tester) async {
      final tasks = [
        makeTask(id: 'a', title: '任务 A'),
        makeTask(id: 'b', title: '任务 B', dueAt: DateTime(2026, 11, 22)),
      ];

      await tester.pumpWidget(
        wrap(
          TaskListView(
            tasks: tasks,
            sortMode: TaskSortMode.priority,
            allowReorder: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('中优先级'), findsNothing);
      expect(find.byType(SliverReorderableList), findsOneWidget);
    });

    testWidgets('在组里拖动会写 rank，顺序按拖后的来', (tester) async {
      final created = DateTime(2026, 11, 20, 9);

      Future<void> insert(String id, String title, DateTime at) {
        return db.into(db.tasks).insert(
              Task(
                id: id,
                title: title,
                notes: '',
                dueAt: _today,
                priority: 2,
                done: false,
                deleted: false,
                sortOrder: 1000,
                createdAt: at,
                updatedAt: at,
                completedAt: null,
                recurrence: '',
              ),
            );
      }

      // 同一天、同一个优先级：默认 A（先建）在 B 前面
      await insert('a', '任务 A', created);
      await insert('b', '任务 B', created.add(const Duration(hours: 1)));

      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWith((ref) => db)],
      );
      addTearDown(container.dispose);

      // 宽屏才有拖拽把手（窄屏靠长按，这里用把手让手势更确定）
      tester.view.physicalSize = const Size(1000 * 3, 800 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            theme: AppTheme.light(),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  final tasks =
                      ref.watch(dayTasksProvider(_today)).valueOrNull ??
                          const <Task>[];
                  return TaskListView(
                    tasks: tasks,
                    sortMode: TaskSortMode.priority,
                    allowReorder: true,
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 拖第二张卡片的把手，往上越过第一张
      final handles = find.byIcon(Icons.drag_indicator);
      expect(handles, findsNWidgets(2));
      final gesture =
          await tester.startGesture(tester.getCenter(handles.at(1)));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, -18));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();

      final rows = await db.select(db.tasks).get();
      final a = rows.firstWhere((task) => task.id == 'a');
      final b = rows.firstWhere((task) => task.id == 'b');
      expect(b.priorityRank, isNotNull);
      expect(a.priorityRank, isNotNull);
      expect(
        b.priorityRank,
        lessThan(a.priorityRank!),
        reason: 'B 拖到 A 前面之后，组内 rank 应该更小',
      );
      expect(
        tester.getTopLeft(find.text('任务 B')).dy,
        lessThan(tester.getTopLeft(find.text('任务 A')).dy),
      );
    });

    testWidgets('时间排序下不给拖，自定义排序整列可拖', (tester) async {
      final tasks = [makeTask(id: 'a', title: '一条任务')];

      await tester.pumpWidget(
        wrap(
          TaskListView(
            tasks: tasks,
            sortMode: TaskSortMode.dueDate,
            allowReorder: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(SliverReorderableList),
        findsNothing,
        reason: '时间排序下同一天的先后由加入顺序决定，不提供拖动',
      );

      await tester.pumpWidget(
        wrap(
          TaskListView(
            tasks: tasks,
            sortMode: TaskSortMode.custom,
            allowReorder: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SliverReorderableList), findsOneWidget);
    });

    testWidgets('卡片能把截止日期显示在第二行', (tester) async {
      await tester.pumpWidget(
        wrap(
          TaskTile(
            task: makeTask(id: 'a', title: '带日期的事', dueAt: _today),
            metaText: '今天',
            onToggle: () {},
            onTap: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('今天'), findsOneWidget);
      // 日期和标题同一张卡片里，且在标题下方
      expect(
        tester.getTopLeft(find.text('今天')).dy,
        greaterThan(tester.getTopLeft(find.text('带日期的事')).dy),
      );
    });

    testWidgets('没有 metaText 时不显示日期', (tester) async {
      await tester.pumpWidget(
        wrap(
          TaskTile(
            task: makeTask(id: 'a', title: '不带日期的事', dueAt: _today),
            onToggle: () {},
            onTap: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('今天'), findsNothing);
    });
  });
}
