// 完成 / 恢复动画的回归测试。
//
// 背景：以前点完勾选，这一条会在下一帧就凭空消失（写库 → 数据流推回新列表），
// 用户反馈「有点突兀」。现在两个方向都分两拍：
//   1. 先原地换成新样子（完成时勾上，恢复时勾掉），此时数据库还没改；
//   2. 动画时长走完才写库，条目这时才换到另一段去。
// 这个文件盯住这两拍，完成和恢复各测一遍。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/task_sort.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/task_repository.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_list_view.dart';

/// 测试里固定的一天，避免依赖当前日期。
final _day = DateTime(2026, 11, 17);

/// 直接插一条已完成的任务：走 repository 得在 fake async 里等写库，
/// 放在 pump 之前容易卡住，插库更直接。
Future<void> _insertDoneTask(AppDatabase db, String id, String title) {
  return db.into(db.tasks).insert(
        TasksCompanion.insert(
          id: id,
          title: title,
          dueAt: Value(_day),
          done: const Value(true),
          sortOrder: const Value(1000),
          createdAt: _day,
          updatedAt: _day,
          completedAt: Value(_day),
        ),
      );
}

/// 只做一件事：把 [dayTasksProvider] 的流接到 [TaskListView] 上。
///
/// 不直接用静态列表，是因为「动画播完才写库」这个行为只有跟着数据流
/// 才看得出来——条目真正离开未完成区，靠的是流推回来的新列表。
class _DayTasksHost extends ConsumerWidget {
  const _DayTasksHost({
    this.allowReorder = false,
    this.sortMode = TaskSortMode.custom,
  });

  final bool allowReorder;
  final TaskSortMode sortMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks =
        ref.watch(dayTasksProvider(_day)).valueOrNull ?? const <Task>[];
    return TaskListView(
      tasks: tasks,
      allowReorder: allowReorder,
      sortMode: sortMode,
    );
  }
}

void main() {
  ({AppDatabase db, ProviderContainer container}) makeHarness() {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWith((ref) => db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    return (db: db, container: container);
  }

  Widget wrap(ProviderContainer container,
      {Widget home = const _DayTasksHost()}) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        home: Scaffold(body: home),
      ),
    );
  }

  testWidgets('点勾选先显示勾、动画播完才真正写库', (tester) async {
    final h = makeHarness();
    await TaskRepository(h.db).create(title: '把周报写完', dueAt: _day);

    await tester.pumpWidget(wrap(h.container));
    // 等数据流把这条推上来
    await tester.pumpAndSettle();

    expect(find.text('把周报写完'), findsOneWidget);

    await tester.tap(find.byTooltip('标记为已完成'));
    await tester.pump();

    // 第一拍：勾选立刻显示出来，条目还在原地
    expect(
      find.byIcon(Icons.check_circle),
      findsOneWidget,
      reason: '点完应该马上看到勾，而不是等写库回来',
    );
    expect(find.text('把周报写完'), findsOneWidget, reason: '动画期间条目不能消失');
    expect(
      (await h.db.select(h.db.tasks).get()).single.done,
      isFalse,
      reason: '动画还没播完，不该先写库',
    );

    // 走到动画中段（0.3 秒）：还看得见这条，勾选也还挂着
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('把周报写完'), findsOneWidget, reason: '先勾上停一下再沉下去');
    expect(
      (await h.db.select(h.db.tasks).get()).single.done,
      isFalse,
      reason: '0.3 秒时还在播动画，不该写库',
    );

    // 走到动画结束：这时才写库，条目离开未完成区、落到已完成区
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final saved = (await h.db.select(h.db.tasks).get()).single;
    expect(saved.done, isTrue, reason: '动画播完才勾上');
    expect(saved.completedAt, isNotNull);
    // 首页不折叠已完成：这条仍然在列表里，只是划掉、沉到底部
    expect(find.text('把周报写完'), findsOneWidget, reason: '完成后仍留在列表里');
  });

  testWidgets('连点两条：各自都播完动画、都能写进库', (tester) async {
    final h = makeHarness();
    final repository = TaskRepository(h.db);
    await repository.create(title: '第一条', dueAt: _day);
    await repository.create(title: '第二条', dueAt: _day);

    await tester.pumpWidget(wrap(h.container));
    await tester.pumpAndSettle();

    // 第一条还在播的时候点第二条：两个控制器互不干扰
    await tester.tap(find.byTooltip('标记为已完成').first);
    await tester.pump();
    await tester.tap(find.byTooltip('标记为已完成').last);
    await tester.pump();

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    final saved = await h.db.select(h.db.tasks).get();
    expect(saved, hasLength(2), reason: '只是勾完，不该多出任务');
    expect(saved.every((task) => task.done), isTrue);
    expect(find.text('第一条'), findsOneWidget);
    expect(find.text('第二条'), findsOneWidget);
  });

  testWidgets('可拖拽的列表里，勾选动画同样能播完', (tester) async {
    // 首页、收件箱默认就是可拖拽的（SliverReorderableList）。
    // 完成动画会让这一条的高度一点点收掉，而可拖列表对条目高度很敏感，
    // 这里确认它不会在这一段里抛异常、卡住或把动画掐断。
    final h = makeHarness();
    final repository = TaskRepository(h.db);
    await repository.create(title: '拖得动的那条', dueAt: _day);
    await repository.create(title: '后面那条', dueAt: _day);

    await tester.pumpWidget(
      wrap(h.container, home: const _DayTasksHost(allowReorder: true)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('标记为已完成').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final saved = await h.db.select(h.db.tasks).get();
    expect(saved.where((task) => task.done), hasLength(1));
    expect(find.text('拖得动的那条'), findsOneWidget);
    expect(find.text('后面那条'), findsOneWidget);
  });

  testWidgets('按紧急程度分组时，勾选动画同样能播完', (tester) async {
    final h = makeHarness();
    final db = h.db;
    final repository = TaskRepository(db);
    await repository.create(title: '高优先级那条', dueAt: _day, priority: 2);
    await repository.create(title: '低优先级那条', dueAt: _day, priority: 0);

    await tester.pumpWidget(
      wrap(
        h.container,
        home: const _DayTasksHost(
          allowReorder: true,
          sortMode: TaskSortMode.priority,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('标记为已完成').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final saved = await db.select(db.tasks).get();
    expect(saved.where((task) => task.done), hasLength(1));
    expect(find.text('高优先级那条'), findsOneWidget, reason: '完成后仍留在列表里');
  });

  testWidgets('点已完成的勾选：先变回未完成，动画播完才写库', (tester) async {
    final h = makeHarness();
    await _insertDoneTask(h.db, 'd1', '把周报写完');

    await tester.pumpWidget(wrap(h.container));
    await tester.pumpAndSettle();

    expect(find.text('把周报写完'), findsOneWidget);
    expect(find.byTooltip('标记为未完成'), findsOneWidget, reason: '这条是已完成状态');

    await tester.tap(find.byTooltip('标记为未完成'));
    await tester.pump();

    // 第一拍：立刻变回没做完的样子，条目还在原地
    expect(
      find.byIcon(Icons.radio_button_unchecked),
      findsOneWidget,
      reason: '点完应该马上变回空勾，而不是等写库回来',
    );
    expect(find.text('把周报写完'), findsOneWidget, reason: '动画期间条目不能消失');
    expect(
      (await h.db.select(h.db.tasks).get()).single.done,
      isTrue,
      reason: '动画还没播完，不该先写库',
    );

    // 走到动画中段：还看得见这条，勾已经空了
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('把周报写完'), findsOneWidget, reason: '先变回未完成停一下再浮走');
    expect(
      (await h.db.select(h.db.tasks).get()).single.done,
      isTrue,
      reason: '0.3 秒时还在播动画，不该写库',
    );

    // 走到动画结束：这时才写库，条目回到未完成区
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    final saved = (await h.db.select(h.db.tasks).get()).single;
    expect(saved.done, isFalse, reason: '动画播完才恢复');
    expect(saved.completedAt, isNull);
    expect(find.text('把周报写完'), findsOneWidget, reason: '恢复后仍在列表里');

    // 收尾：恢复动画之后还有一段「刚恢复」标记的清理计时器，
    // 不推进完测试会报 pending timer。
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  });

  testWidgets('恢复之后还能再勾回去', (tester) async {
    final h = makeHarness();
    await _insertDoneTask(h.db, 'd1', '来回折腾的那条');

    await tester.pumpWidget(wrap(h.container));
    await tester.pumpAndSettle();

    // 先恢复
    await tester.tap(find.byTooltip('标记为未完成'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect((await h.db.select(h.db.tasks).get()).single.done, isFalse);

    // 再勾回去
    await tester.tap(find.byTooltip('标记为已完成'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect((await h.db.select(h.db.tasks).get()).single.done, isTrue);
    expect(find.text('来回折腾的那条'), findsOneWidget);
  });
}
