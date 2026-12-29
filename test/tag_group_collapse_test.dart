// 标签分组「折叠」的回归测试。
//
// 盯三件事：
// 1. 折叠状态是全局一份、落盘的——重开 App 还记得，标签改名 / 删除时跟着走；
// 2. 点组头收起后组内卡片真的不渲染了，组头补上条数，再点能回来；
// 3. 加了「点组头折叠」之后，**长按组头拖动排序**不能被打断
//    （同一个 GestureDetector 里 tap 和 longPress 会竞争，这条最容易退化）。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/task_sort.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/all_tasks_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_list_view.dart';

final DateTime _base = DateTime(2026, 12, 18, 9);

Task makeTask({
  required String id,
  String title = '任务',
  DateTime? dueAt,
  String? tag,
  bool done = false,
  DateTime? createdAt,
}) {
  final at = createdAt ?? _base;
  return Task(
    id: id,
    title: title,
    notes: '',
    dueAt: dueAt,
    priority: 1,
    tag: tag,
    done: done,
    deleted: false,
    sortOrder: 1000,
    createdAt: at,
    updatedAt: at,
    completedAt: done ? at : null,
    recurrence: '',
  );
}

void main() {
  group('折叠偏好的读写', () {
    test('点一下收起、再点一下展开，状态写进本地', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      final collapse = container.read(taskTagCollapsedProvider.notifier);
      expect(collapse.isCollapsed('工作'), isFalse);

      await collapse.toggle('工作');
      expect(collapse.isCollapsed('工作'), isTrue);
      expect(prefs.getStringList('task_tag_collapsed'), ['tag:工作']);

      await collapse.toggle('工作');
      expect(collapse.isCollapsed('工作'), isFalse);
      expect(prefs.getStringList('task_tag_collapsed'), isEmpty);
    });

    test('未分类也能收，标识不会和有名字的标签撞上', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      final collapse = container.read(taskTagCollapsedProvider.notifier);
      await collapse.toggle(null);
      expect(collapse.isCollapsed(null), isTrue);
      expect(collapse.isCollapsed('未分类'), isFalse,
          reason: '「未分类」是显示名，不是标签名');

      await collapse.toggle('untagged');
      expect(collapse.isCollapsed('untagged'), isTrue);
      expect(collapse.isCollapsed(null), isTrue, reason: '两者各存各的');
    });

    test('重开 App 还记得收起了哪几组', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final first = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(first.dispose);
      await first.read(taskTagCollapsedProvider.notifier).toggle('日常');

      final second = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(second.dispose);
      expect(second.read(taskTagCollapsedProvider), contains('tag:日常'));
      expect(second.read(taskTagCollapsedProvider.notifier).isCollapsed('日常'),
          isTrue);
    });

    test('标签改名时折叠记录跟着走，删除时清掉', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      final collapse = container.read(taskTagCollapsedProvider.notifier);
      await collapse.toggle('工作');
      await collapse.renameTag('工作', '学习');
      expect(container.read(taskTagCollapsedProvider), {'tag:学习'});
      expect(collapse.isCollapsed('学习'), isTrue);
      expect(collapse.isCollapsed('工作'), isFalse);

      await collapse.removeTag('学习');
      expect(container.read(taskTagCollapsedProvider), isEmpty);
    });

    test('存坏的值不至于崩：认不出来的条目留着也不影响判断', () {
      expect(tagCollapseKey('  工作  '), 'tag:工作');
      expect(tagCollapseKey('   '), 'untagged');
      expect(tagCollapseKey(null), 'untagged');
    });
  });

  group('列表里的折叠', () {
    late SharedPreferences testPrefs;
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      testPrefs = await SharedPreferences.getInstance();
    });
    setUp(() async {
      await testPrefs.remove('task_tag_order');
      await testPrefs.remove('task_tag_collapsed');
      await testPrefs.remove('task_grouping');
      await testPrefs.remove('task_sort_mode');
    });

    ({AppDatabase db, ProviderContainer container}) makeHarness() {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWith((ref) => db),
          sharedPreferencesProvider.overrideWithValue(testPrefs),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
      return (db: db, container: container);
    }

    Widget wrap(ProviderContainer container, Widget child) {
      return UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          theme: AppTheme.light(),
          home: Scaffold(body: child),
        ),
      );
    }

    List<Task> sampleTasks() => [
          makeTask(
            id: 'w1',
            title: '写周报',
            tag: '工作',
            dueAt: DateTime(2026, 12, 18),
            createdAt: DateTime(2026, 12, 10),
          ),
          makeTask(
            id: 'w2',
            title: '开会',
            tag: '工作',
            dueAt: DateTime(2026, 12, 19),
            createdAt: DateTime(2026, 12, 11),
          ),
          makeTask(
            id: 'd1',
            title: '买菜',
            tag: '日常',
            dueAt: DateTime(2026, 12, 18),
            createdAt: DateTime(2026, 12, 12),
          ),
        ];

    testWidgets('点组头收起一组：卡片不再渲染、组头补条数，再点展开', (tester) async {
      final h = makeHarness();
      final tasks = sampleTasks();

      await tester.pumpWidget(
        wrap(
          h.container,
          TaskListView(
            tasks: tasks,
            sortMode: TaskSortMode.dueDate,
            groupByTag: true,
            allowReorder: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('写周报'), findsOneWidget);
      expect(find.text('开会'), findsOneWidget);
      expect(find.text('买菜'), findsOneWidget);

      // 收起「工作」。
      await tester.tap(find.text('工作'));
      await tester.pumpAndSettle();

      expect(find.text('写周报'), findsNothing);
      expect(find.text('开会'), findsNothing);
      expect(find.text('2 项'), findsOneWidget, reason: '收起来之后还看得见里面压着几条');
      expect(
        h.container.read(taskTagCollapsedProvider.notifier).isCollapsed('工作'),
        isTrue,
      );
      expect(testPrefs.getStringList('task_tag_collapsed'), ['tag:工作']);

      // 没碰的组照旧。
      expect(find.text('买菜'), findsOneWidget);
      expect(
        find.text('日常'),
        findsOneWidget,
        reason: '别的组头不该多出条数',
      );

      // 再点一次展开。
      await tester.tap(find.text('工作'));
      await tester.pumpAndSettle();
      expect(find.text('写周报'), findsOneWidget);
      expect(find.text('开会'), findsOneWidget);
      expect(find.text('2 项'), findsNothing);
      expect(testPrefs.getStringList('task_tag_collapsed'), isEmpty);
    });

    testWidgets('收起状态跨页面共用：首页收起了，全部待办也是收着的', (tester) async {
      final h = makeHarness();
      final tasks = sampleTasks();
      for (final task in tasks) {
        await h.db.into(h.db.tasks).insert(task);
      }
      await h.container
          .read(taskGroupingProvider.notifier)
          .select(TaskGrouping.tag);
      await h.container
          .read(taskSortProvider.notifier)
          .select(TaskSortMode.dueDate);
      await h.container.read(taskTagCollapsedProvider.notifier).toggle('工作');

      await tester.pumpWidget(
        wrap(
          h.container,
          TaskListView(
            tasks: tasks,
            sortMode: TaskSortMode.dueDate,
            groupByTag: true,
            allowReorder: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('写周报'), findsNothing);

      await tester.pumpWidget(
        wrap(h.container, const AllTasksPage()),
      );
      await tester.pumpAndSettle();
      expect(find.text('写周报'), findsNothing, reason: '同一份折叠状态');
      expect(find.text('开会'), findsNothing);
      expect(find.text('买菜'), findsOneWidget);
      expect(find.text('2 项'), findsOneWidget);
    });

    testWidgets('全部待办页按标签分组时也能收起', (tester) async {
      final h = makeHarness();
      for (final task in sampleTasks()) {
        await h.db.into(h.db.tasks).insert(task);
      }
      // 这一页读的是偏好里的分组 / 排序方式，不是外部传参。
      await h.container.read(taskGroupingProvider.notifier).select(TaskGrouping.tag);
      await h.container.read(taskSortProvider.notifier).select(TaskSortMode.dueDate);

      await tester.pumpWidget(wrap(h.container, const AllTasksPage()));
      await tester.pumpAndSettle();

      expect(find.text('写周报'), findsOneWidget);
      await tester.tap(find.text('工作'));
      await tester.pumpAndSettle();
      expect(find.text('写周报'), findsNothing);
      expect(find.text('开会'), findsNothing);
      expect(find.text('2 项'), findsOneWidget);
      expect(testPrefs.getStringList('task_tag_collapsed'), ['tag:工作']);
    });

    testWidgets('长按组头拖动排序不受影响，也不会顺手把组收起', (tester) async {
      final h = makeHarness();
      final tasks = sampleTasks();

      await tester.pumpWidget(
        wrap(
          h.container,
          TaskListView(
            tasks: tasks,
            sortMode: TaskSortMode.dueDate,
            groupByTag: true,
            allowReorder: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 先把坐标算好：拖动过程中会出现跟随手指的组头浮层，find.text 会重影。
      final workCenter = tester.getCenter(find.text('工作'));
      final startY = workCenter.dy;
      final targetY = tester.getCenter(find.text('日常')).dy + 40;

      final gesture = await tester.startGesture(workCenter);
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 1; i <= 6; i++) {
        await gesture.moveTo(Offset(
          workCenter.dx,
          startY + (targetY - startY) * i / 6,
        ));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      expect(testPrefs.getStringList('task_tag_order'), ['日常', '工作'],
          reason: '长按仍然在排分组顺序');
      expect(
        testPrefs.getStringList('task_tag_collapsed'),
        anyOf(isNull, isEmpty),
        reason: '拖完不该被当成一次点击、把组收起来',
      );
      expect(find.text('写周报'), findsOneWidget);
    });
  });
}