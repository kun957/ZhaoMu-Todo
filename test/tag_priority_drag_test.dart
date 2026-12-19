// 回归：「按标签分组 + 按紧急程度排序」时，同一个标签组内、同一优先级
// 的任务也应能长按拖动调整先后（和首页不分组时的优先级组内拖拽共用
// priorityRank）。这里用真实手势模拟拖，防止只挂了个空壳列表。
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

final DateTime _base = DateTime(2026, 12, 18, 9);

Task _task(String id, {int priority = 2, DateTime? due, String tag = '工作'}) =>
    Task(
      id: id,
      title: '任务 $id',
      notes: '',
      dueAt: due,
      priority: priority,
      tag: tag,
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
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

  testWidgets('标签分组 + 紧急程度：同优先级组内可拖，写 priorityRank', (tester) async {
    // 同一标签「工作」下两条高优先级任务，按时间 A 在前、B 在后。
    await db.into(db.tasks).insert(_task('a', due: DateTime(2026, 12, 18)));
    await db.into(db.tasks).insert(_task('b', due: DateTime(2026, 12, 19)));

    // 宽屏以便出现 drag_indicator 手柄，稳定驱动 reorder。
    tester.view.physicalSize = const Size(1000 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      wrap(
        Consumer(
          builder: (context, ref, _) {
            final tasks = ref.watch(openTasksProvider).valueOrNull ??
                const <Task>[];
            return TaskListView(
              tasks: tasks,
              sortMode: TaskSortMode.priority,
              groupByTag: true,
              allowReorder: true,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final handles = find.byIcon(Icons.drag_indicator);
    expect(handles, findsNWidgets(2), reason: '同优先级两条都要能拖');

    final gesture = await tester.startGesture(tester.getCenter(handles.at(1)));
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, -18));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();

    final rows = await db.select(db.tasks).get();
    final rowA = rows.firstWhere((t) => t.id == 'a');
    final rowB = rows.firstWhere((t) => t.id == 'b');
    expect(rowB.priorityRank, isNotNull);
    expect(rowA.priorityRank, isNotNull);
    expect(rowB.priorityRank!, lessThan(rowA.priorityRank!));
  });
}
