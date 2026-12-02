// 回收站页面与「删除后可撤销」的接线测试。
//
// 仓储的细节在 trash_test.dart 里盯；这里只看用户真正会走的两条路：
// 1. 设置里的回收站页能列出已删除任务，点恢复后列表变空；
// 2. 左滑删除后底部有「撤销」，点一下任务就回来了。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/task_repository.dart';
import 'package:todo/features/settings/trash_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_list_view.dart';

void main() {
  late AppDatabase db;
  late TaskRepository repository;
  late ProviderContainer container;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TaskRepository(db);
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    await repository.create(
      title: '误删的周报',
      dueAt: DateTime(2026, 11, 20),
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Widget wrap(Widget child) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        home: child,
      ),
    );
  }

  testWidgets('回收站列出已删除任务，点恢复后回到回收站空状态', (tester) async {
    final task = (await db.select(db.tasks).get()).single;
    await repository.softDelete(task.id);

    await tester.pumpWidget(wrap(const TrashPage()));
    await tester.pumpAndSettle();

    expect(find.text('误删的周报'), findsOneWidget);
    expect(find.text('回收站是空的'), findsNothing);
    expect(find.textContaining('删除于'), findsOneWidget);

    await tester.tap(find.byTooltip('恢复'));
    await tester.pumpAndSettle();
    // 恢复是一次真实的数据库写入：让它在真实事件循环里跑完，页面再刷新。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pumpAndSettle();

    expect(find.text('回收站是空的'), findsOneWidget);
    final rows = await db.select(db.tasks).get();
    expect(rows, hasLength(1));
    expect(rows.single.deleted, isFalse);
  });

  testWidgets('左滑删除后出现「撤销」，点一下任务就恢复', (tester) async {
    final task = (await db.select(db.tasks).get()).single;

    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: TaskListView(tasks: [task], allowReorder: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text('误删的周报'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );

    expect(find.text('撤销'), findsOneWidget, reason: '删除后要能立刻反悔');
    expect((await db.select(db.tasks).get()).single.deleted, isTrue);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pumpAndSettle();

    final rows = await db.select(db.tasks).get();
    expect(rows.single.deleted, isFalse);
  });

  testWidgets('删除后的提示会自己收掉，不会一直挂在底部', (tester) async {
    final task = (await db.select(db.tasks).get()).single;

    await tester.pumpWidget(
      wrap(
        Scaffold(
          body: TaskListView(tasks: [task], allowReorder: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text('误删的周报'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );

    expect(find.text('撤销'), findsOneWidget, reason: '删除后要先给个反悔的机会');

    // 带 action 的 SnackBar 在 Flutter 3.50 默认 persist，不显式关掉会永远挂着。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('撤销'), findsNothing, reason: '几秒后提示要自己消失');
  });
}
