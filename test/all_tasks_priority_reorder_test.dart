// 「全部待办」页按紧急程度排序时，同一优先级组内必须能长按拖动。
// 首页 / 收件箱走 TaskListView，本来就有组内拖拽；这一页曾经只是把卡片
// 平铺出来，组内怎么拖都拖不动，这里盯住它别再退化。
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

final DateTime _base = DateTime(2026, 12, 18, 9);

Task _task(String id, {int priority = 2, DateTime? due}) => Task(
      id: id,
      title: '任务 $id',
      notes: '',
      dueAt: due,
      priority: priority,
      done: false,
      deleted: false,
      sortOrder: 1000,
      createdAt: _base,
      updatedAt: _base,
      completedAt: null,
      recurrence: '',
    );

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'task_sort_mode': TaskSortMode.priority.name,
      'task_grouping': TaskGrouping.none.name,
    });
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Widget wrap(Widget child) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          theme: AppTheme.light(),
          home: Scaffold(body: child),
        ),
      );

  testWidgets('紧急程度排序下，每个优先级组都是可拖动列表', (tester) async {
    for (final task in [
      _task('high-1', due: DateTime(2026, 12, 19)),
      _task('high-2', due: DateTime(2026, 12, 20)),
      _task('mid-1', priority: 1, due: DateTime(2026, 12, 21)),
    ]) {
      await db.into(db.tasks).insert(task);
    }

    await tester.pumpWidget(wrap(const AllTasksPage()));
    await tester.pumpAndSettle();

    // 高、中两组各一段可拖列表；每段里的卡片都挂了长按拖拽监听。
    expect(find.byType(SliverReorderableList), findsNWidgets(2));
    expect(find.byType(ReorderableDelayedDragStartListener), findsNWidgets(3));
  });
}
