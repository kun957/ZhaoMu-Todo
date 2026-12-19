// 待办单标签的回归测试：标签规范化、按标签分组、组内三种排序、
// 标签的增删改、重复任务继承、同步编解码与 v12→v13 迁移。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/task_sort.dart';
import 'package:todo/core/task_tag.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_codec.dart';
import 'package:todo/data/task_repository.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_list_view.dart';
import 'package:todo/features/tasks/widgets/task_sort_button.dart';

final DateTime _base = DateTime(2026, 12, 18, 9);

Task makeTask({
  required String id,
  String title = '任务',
  DateTime? dueAt,
  int priority = 1,
  String? tag,
  double? tagRank,
  bool done = false,
  DateTime? createdAt,
}) {
  final at = createdAt ?? _base;
  return Task(
    id: id,
    title: title,
    notes: '',
    dueAt: dueAt,
    priority: priority,
    tag: tag,
    tagRank: tagRank,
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
  group('标签规范化', () {
    test('去首尾空白、合并连续空白，空内容归一成 null', () {
      expect(normalizeTag('  工作  '), '工作');
      expect(normalizeTag('工作  重点'), '工作 重点');
      expect(normalizeTag('   '), isNull);
      expect(normalizeTag(null), isNull);
    });

    test('超长按码点截断', () {
      final long = List.filled(kTagMaxLength + 5, '长').join();
      expect(normalizeTag(long)!.runes.length, kTagMaxLength);
    });

    test('比较忽略大小写，已有标签沿用原写法', () {
      expect(sameTag('Work', 'work'), isTrue);
      expect(sameTag('工作', '生活'), isFalse);
      expect(resolveTag('work', ['Work']), 'Work');
      expect(resolveTag('学习', ['工作']), '学习');
      expect(resolveTag('  ', ['工作']), isNull);
    });
  });

  group('按标签分组', () {
    test('标签按 tagOrder 排，未分类固定最后，组内按时间排', () {
      final groups = groupTasksByTag(
        [
          makeTask(id: 'work-late', tag: '工作', dueAt: DateTime(2026, 12, 20)),
          makeTask(id: 'none', tag: null, dueAt: DateTime(2026, 12, 19)),
          makeTask(
            id: 'daily',
            tag: '日常',
            dueAt: DateTime(2026, 12, 21),
          ),
          makeTask(id: 'work-early', tag: '工作', dueAt: DateTime(2026, 12, 19)),
        ],
        TaskSortMode.dueDate,
        tagOrder: ['日常', '工作'],
      );
      expect([for (final g in groups) g.tag], ['日常', '工作', null]);
      expect(
        [for (final t in groups[1].tasks) t.id],
        ['work-early', 'work-late'],
      );
      expect(groups.last.untagged, isTrue);
    });

    test('组内按紧急程度排', () {
      final groups = groupTasksByTag(
        [
          makeTask(id: 'low', tag: '工作', priority: 0),
          makeTask(id: 'high', tag: '工作', priority: 2),
          makeTask(id: 'mid', tag: '工作', priority: 1),
        ],
        TaskSortMode.priority,
      );
      expect([for (final t in groups.single.tasks) t.id], ['high', 'mid', 'low']);
    });

    test('组内自定义：没拖过按时间，拖过按 tagRank', () {
      final groups = groupTasksByTag(
        [
          makeTask(
            id: 'later',
            tag: '工作',
            dueAt: DateTime(2026, 12, 25),
            tagRank: 1000,
          ),
          makeTask(
            id: 'sooner',
            tag: '工作',
            dueAt: DateTime(2026, 12, 19),
            tagRank: 2000,
          ),
        ],
        TaskSortMode.custom,
      );
      expect([for (final t in groups.single.tasks) t.id], ['later', 'sooner']);

      final undragged = groupTasksByTag(
        [
          makeTask(id: 'later', tag: '工作', dueAt: DateTime(2026, 12, 25)),
          makeTask(id: 'sooner', tag: '工作', dueAt: DateTime(2026, 12, 19)),
        ],
        TaskSortMode.custom,
      );
      expect(
        [for (final t in undragged.single.tasks) t.id],
        ['sooner', 'later'],
      );
    });

    test('一条待办只属于一个组，不会重复出现', () {
      final groups = groupTasksByTag(
        [
          makeTask(id: 'a', tag: '工作'),
          makeTask(id: 'b', tag: '日常'),
          makeTask(id: 'c', tag: '工作'),
        ],
        TaskSortMode.dueDate,
      );
      final ids = [for (final g in groups) ...g.tasks.map((t) => t.id)];
      expect(ids..sort(), ['a', 'b', 'c']);
    });
  });

  group('分组偏好', () {
    test('默认不分组，切换后写进本地', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(container.read(taskGroupingProvider), TaskGrouping.none);
      await container.read(taskGroupingProvider.notifier).toggleTag();
      expect(container.read(taskGroupingProvider), TaskGrouping.tag);
      expect(prefs.getString('task_grouping'), 'tag');

      await container.read(taskGroupingProvider.notifier).toggleTag();
      expect(container.read(taskGroupingProvider), TaskGrouping.none);
    });

    test('认不出来的值回到不分组', () {
      expect(TaskGrouping.parse('oops'), TaskGrouping.none);
    });
  });

  group('手动分组顺序', () {
    test('手动顺序优先，新标签接在后面，已删除的过滤掉', () {
      expect(
        mergeTagOrder(['工作', '日常', '学习'], ['日常', '工作']),
        ['日常', '工作', '学习'],
      );
      expect(
        mergeTagOrder(['工作', '学习'], ['已删除', '工作']),
        ['工作', '学习'],
      );
    });

    test('拖动可见分组时保持看不见的标签位置不变', () {
      expect(
        mergeReorderedTagOrder(
          ['学习', '工作', '日常'],
          ['工作', '日常'],
          ['日常', '工作'],
        ),
        ['学习', '日常', '工作'],
      );
    });

    test('手动顺序写进本地，改名和删除会同步维护', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      await container.read(taskTagOrderProvider.notifier).save(['工作', '日常']);
      expect(container.read(taskTagOrderProvider), ['工作', '日常']);
      expect(prefs.getStringList('task_tag_order'), ['工作', '日常']);

      await container.read(taskTagOrderProvider.notifier).renameTag('工作', '学习');
      expect(container.read(taskTagOrderProvider), ['学习', '日常']);

      await container.read(taskTagOrderProvider.notifier).removeTag('日常');
      expect(container.read(taskTagOrderProvider), ['学习']);
    });
  });

  group('仓储标签操作', () {
    late AppDatabase db;
    late TaskRepository repository;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repository = TaskRepository(db);
    });

    tearDown(() => db.close());

    test('新建 / 修改标签，清空回到未分类', () async {
      final created = await repository.create(title: '写周报', tag: ' 工作 ');
      expect(created!.tag, '工作');

      final updated = await repository.updateDetails(
        created,
        title: '写周报',
        notes: '',
        dueAt: null,
        priority: 1,
        recurrence: '',
        tag: null,
      );
      expect(updated!.tag, isNull);
    });

    test('重复任务的下一次沿用标签', () async {
      final created = await repository.create(
        title: '每日复盘',
        dueAt: DateTime(2026, 12, 18),
        recurrence: 'daily',
        tag: '日常',
      );
      await repository.toggle(created!);
      final rows = await db.select(db.tasks).get();
      final next = rows.firstWhere((t) => !t.done);
      expect(next.tag, '日常');
    });

    test('改名批量更新；重名（忽略大小写）并到已有标签', () async {
      await repository.create(title: 'A', tag: '工作');
      await repository.create(title: 'B', tag: 'Work');
      await repository.create(title: 'C', tag: '日常');

      await repository.renameTag('工作', '学习');
      var rows = await db.select(db.tasks).get();
      expect(
        rows.where((t) => t.tag == '学习').length,
        1,
        reason: '用「工作」的任务都改成「学习」',
      );

      await repository.renameTag('学习', 'work');
      rows = await db.select(db.tasks).get();
      expect(
        rows.where((t) => t.tag == 'Work').length,
        2,
        reason: '和已有 Work 重名时并进去，不新建一个 work',
      );
    });

    test('删除标签：任务回到未分类，组内顺序一起清掉', () async {
      final a = await repository.create(
        title: 'A',
        dueAt: DateTime(2026, 12, 18),
        tag: '工作',
      );
      final b = await repository.create(
        title: 'B',
        dueAt: DateTime(2026, 12, 19),
        tag: '工作',
      );
      await repository.reorderTagGroup(tag: '工作', orderedIds: [b!.id, a!.id]);

      await repository.deleteTag('工作');
      final rows = await db.select(db.tasks).get();
      expect(rows.every((t) => t.tag == null), isTrue);
      expect(rows.every((t) => t.tagRank == null), isTrue);
      expect(rows, hasLength(2), reason: '删标签不删任务');
    });

    test('按标签组拖动只改这个组：写 tagRank，不动别的标签和 sortOrder', () async {
      final a = await repository.create(
        title: 'A',
        dueAt: DateTime(2026, 12, 18),
        tag: '工作',
      );
      final b = await repository.create(
        title: 'B',
        dueAt: DateTime(2026, 12, 19),
        tag: '工作',
      );
      final c = await repository.create(
        title: 'C',
        dueAt: DateTime(2026, 12, 18),
        tag: '日常',
      );

      await repository.reorderTagGroup(tag: '工作', orderedIds: [b!.id, a!.id]);
      final rows = await db.select(db.tasks).get();
      Task byId(String id) => rows.firstWhere((t) => t.id == id);
      expect(byId(b.id).tagRank, isNotNull);
      expect(byId(a.id).tagRank, isNotNull);
      expect(byId(b.id).tagRank!, lessThan(byId(a.id).tagRank!));
      expect(byId(c!.id).tagRank, isNull, reason: '别的标签组不受影响');
      expect(byId(a.id).sortOrder, a.sortOrder, reason: '不改按天的 sortOrder');
    });

    test('组里拖过之后，同标签的新任务排到组尾', () async {
      final a = await repository.create(
        title: 'A',
        dueAt: DateTime(2026, 12, 18),
        tag: '工作',
      );
      final b = await repository.create(
        title: 'B',
        dueAt: DateTime(2026, 12, 19),
        tag: '工作',
      );
      await repository.reorderTagGroup(tag: '工作', orderedIds: [b!.id, a!.id]);
      final maxRank = (await db.select(db.tasks).get())
          .map((t) => t.tagRank ?? 0)
          .reduce((x, y) => x > y ? x : y);

      final c = await repository.create(title: 'C', tag: '工作');
      expect(c!.tagRank, greaterThan(maxRank));

      // 换到另一个标签组，旧组的 rank 不能带过去
      final d = await repository.create(title: 'D', tag: '日常');
      expect(d!.tagRank, isNull, reason: '没拖过的组继续按时间排');

      final moved = await repository.updateDetails(
        d,
        title: 'D',
        notes: '',
        dueAt: null,
        priority: 1,
        recurrence: '',
        tag: '工作',
      );
      expect(moved!.tagRank, isNotNull, reason: '进已经拖过的组要排到组尾');
    });
  });

  group('同步编解码', () {
    test('标签与 tagRank 往返不丢', () {
      final original = makeTask(
        id: 't1',
        title: '写周报',
        tag: '工作',
        tagRank: 2000,
      );
      final back = SyncCodec.taskFromJson(SyncCodec.taskToJson(original));
      expect(back.tag, '工作');
      expect(back.tagRank, 2000);
    });

    test('老数据没有 tag 字段：按未分类兜底', () {
      final back = SyncCodec.taskFromJson(<String, dynamic>{
        'id': 'old',
        'title': '旧任务',
      });
      expect(back.tag, isNull);
      expect(back.tagRank, isNull);
    });
  });

  test('v12 → v13 迁移补 tag / tag_rank，老数据保留为未分类', () async {
    final dir = await Directory.systemTemp.createTemp('todo_tag_migration');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final file = File('${dir.path}/qingdan.sqlite');

    final old = AppDatabase.forTesting(NativeDatabase(file));
    await old.into(old.tasks).insert(
          Task(
            id: 'old',
            title: '老任务',
            notes: '',
            priority: 1,
            done: false,
            deleted: false,
            sortOrder: 0,
            createdAt: _base,
            updatedAt: _base,
            completedAt: null,
            recurrence: '',
          ),
        );
    await old.customStatement('ALTER TABLE tasks DROP COLUMN tag');
    await old.customStatement('ALTER TABLE tasks DROP COLUMN tag_rank');
    await old.customStatement('PRAGMA user_version = 12');
    await old.close();

    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    final task = (await db.select(db.tasks).get()).single;
    expect(task.title, '老任务');
    expect(task.tag, isNull);
    expect(task.tagRank, isNull);

    final repo = TaskRepository(db);
    final renamed = await repo.updateDetails(
      task,
      title: '老任务',
      notes: '',
      dueAt: null,
      priority: 1,
      recurrence: '',
      tag: '工作',
    );
    expect(renamed!.tag, '工作');
  });

  group('列表渲染', () {
    late SharedPreferences testPrefs;
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      testPrefs = await SharedPreferences.getInstance();
    });
    setUp(() async {
      await testPrefs.remove('task_tag_order');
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

    testWidgets('标签分组：组头按顺序排、未分类最后，组内不重复显示标签胶囊', (tester) async {
      final h = makeHarness();
      final tasks = [
        makeTask(
          id: 'daily',
          title: '买菜',
          tag: '日常',
          dueAt: DateTime(2026, 12, 18),
          createdAt: DateTime(2026, 12, 10),
        ),
        makeTask(
          id: 'work',
          title: '写周报',
          tag: '工作',
          dueAt: DateTime(2026, 12, 18),
          createdAt: DateTime(2026, 12, 11),
        ),
        makeTask(
          id: 'none',
          title: '随手记',
          dueAt: DateTime(2026, 12, 18),
          createdAt: DateTime(2026, 12, 12),
        ),
      ];
      for (final task in tasks) {
        await h.db.into(h.db.tasks).insert(task);
      }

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

      final dailyHeader = find.text('日常');
      final workHeader = find.text('工作');
      final noneHeader = find.text('未分类');
      expect(dailyHeader, findsOneWidget);
      expect(workHeader, findsOneWidget, reason: '组头有标签名，卡片上不再重复');
      expect(noneHeader, findsOneWidget);
      expect(
        tester.getTopLeft(dailyHeader).dy,
        lessThan(tester.getTopLeft(workHeader).dy),
      );
      expect(
        tester.getTopLeft(workHeader).dy,
        lessThan(tester.getTopLeft(noneHeader).dy),
      );
    });

    testWidgets('标签分组 + 自定义：组内可拖，写 tagRank 后顺序跟着变', (tester) async {
      final h = makeHarness();
      final a = makeTask(
        id: 'a',
        title: '任务 A',
        dueAt: DateTime(2026, 12, 18),
        tag: '工作',
      );
      final b = makeTask(
        id: 'b',
        title: '任务 B',
        dueAt: DateTime(2026, 12, 19),
        tag: '工作',
        createdAt: _base.add(const Duration(hours: 1)),
      );
      await h.db.into(h.db.tasks).insert(a);
      await h.db.into(h.db.tasks).insert(b);

      tester.view.physicalSize = const Size(1000 * 3, 800 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        wrap(
          h.container,
          Consumer(
            builder: (context, ref, _) {
              final tasks = ref.watch(openTasksProvider).valueOrNull ??
                  const <Task>[];
              return TaskListView(
                tasks: tasks,
                sortMode: TaskSortMode.custom,
                groupByTag: true,
                allowReorder: true,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final handles = find.byIcon(Icons.drag_indicator);
      expect(handles, findsNWidgets(2));
      final gesture = await tester.startGesture(tester.getCenter(handles.at(1)));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, -18));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();

      final rows = await h.db.select(h.db.tasks).get();
      final rowA = rows.firstWhere((t) => t.id == 'a');
      final rowB = rows.firstWhere((t) => t.id == 'b');
      expect(rowB.tagRank, isNotNull);
      expect(rowA.tagRank, isNotNull);
      expect(rowB.tagRank!, lessThan(rowA.tagRank!));
      expect(
        tester.getTopLeft(find.text('任务 B')).dy,
        lessThan(tester.getTopLeft(find.text('任务 A')).dy),
      );
    });

    testWidgets('不分组时卡片上显示标签胶囊', (tester) async {
      final h = makeHarness();
      await tester.pumpWidget(
        wrap(
          h.container,
          TaskListView(
            tasks: [makeTask(id: 'a', title: '写周报', tag: '工作')],
            sortMode: TaskSortMode.dueDate,
            allowReorder: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('工作'), findsOneWidget);
    });

    testWidgets('拖动组头调整分组显示顺序，并写进本地偏好', (tester) async {
      final h = makeHarness();
      final tasks = [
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
          dueAt: DateTime(2026, 12, 18),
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
      for (final task in tasks) {
        await h.db.into(h.db.tasks).insert(task);
      }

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
      final workHeader = find.text('工作');
      final dailyHeader = find.text('日常');
      expect(
        tester.getTopLeft(workHeader).dy,
        lessThan(tester.getTopLeft(dailyHeader).dy),
      );

      // 拖拽开始后会出现跟随手指的组头浮层，find.text 会同时命中浮层，
      // 所以先把坐标算好，拖动过程中不再 find。
      final workCenter = tester.getCenter(workHeader);
      final startY = workCenter.dy;
      final targetY = tester.getCenter(dailyHeader).dy + 40;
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

      expect(testPrefs.getStringList('task_tag_order'), ['日常', '工作']);
      expect(
        tester.getTopLeft(find.text('日常')).dy,
        lessThan(tester.getTopLeft(find.text('工作')).dy),
      );
    });

    testWidgets('分组开关按钮能切换并写入偏好', (tester) async {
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
            home: const Scaffold(body: Center(child: TaskGroupButton())),
          ),
        ),
      );
      await tester.tap(find.byType(TaskGroupButton));
      await tester.pump();
      expect(container.read(taskGroupingProvider), TaskGrouping.tag);
      expect(prefs.getString('task_grouping'), 'tag');
    });
  });
}
