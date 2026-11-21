// 首页顶部「工作量曲线 + 下拉热力图」的交互回归：
// 1) 默认收起，只有曲线和日期条；
// 2) 点小横杠 / 下拉都能展开，上推收回；
// 3) 点热力图某天会切到那天并收起面板；
// 4) 窄屏 + 大字号下不溢出。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/catch_up.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/date_strip.dart';
import 'package:todo/features/tasks/day_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/week_workload_chart.dart';
import 'package:todo/features/tasks/widgets/workload_header.dart';
import 'package:todo/features/tasks/widgets/workload_heatmap.dart';
import 'package:todo/features/tasks/workload_providers.dart';

void main() {
  // 2026-11-18 是周三，所在周为 11/16（周一）～ 11/22（周日）。
  final today = DateTime(2026, 11, 18);
  final thisWeek = startOfWeek(today);

  /// 这一周里每天安排几条：周一 1、周二 2、周三 3、周五 1。
  const counts = <int, int>{0: 1, 1: 2, 2: 3, 4: 1};

  List<Task> seedTasks() {
    final tasks = <Task>[];
    for (final entry in counts.entries) {
      final day = addDays(thisWeek, entry.key);
      for (var n = 0; n < entry.value; n++) {
        tasks.add(
          Task(
            id: '${entry.key}-$n',
            title: '任务',
            notes: '',
            dueAt: day,
            priority: 1,
            done: n.isOdd,
            deleted: false,
            sortOrder: 0,
            createdAt: day,
            updatedAt: day,
            completedAt: n.isOdd ? day : null,
            recurrence: '',
          ),
        );
      }
    }
    return tasks;
  }

  /// 总条数：1 + 2 + 3 + 1 = 7
  const seededTotal = 7;

  ProviderContainer makeContainer(
      {bool dayPage = false, SharedPreferences? prefs}) {
    final tasks = seedTasks();
    final db = dayPage ? AppDatabase.forTesting(NativeDatabase.memory()) : null;
    if (db != null) addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        if (db != null) databaseProvider.overrideWith((ref) => db),
        // 首页现在还会读「每日遗留提醒」的偏好；这里关掉它，
        // 让本文件只测工作量曲线和热力图，免得提示卡挤进布局。
        if (prefs != null) sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => today),
        if (dayPage) ...[
          dayTasksProvider.overrideWith(
            (ref, day) => Stream<List<Task>>.value(
              tasks
                  .where((t) => t.dueAt != null && isSameDay(t.dueAt!, day))
                  .toList(),
            ),
          ),
          inboxTasksProvider.overrideWith(
            (ref) => Stream<List<Task>>.value(const []),
          ),
        ],
        weekWorkloadProvider.overrideWith(
          (ref, anchor) => Stream<WorkloadWindow>.value(
            aggregateWorkloads(
              startOfWeek(anchor),
              addDays(startOfWeek(anchor), 7),
              tasks,
            ),
          ),
        ),
        heatmapWorkloadProvider.overrideWith(
          (ref) => Stream<WorkloadWindow>.value(
            aggregateWorkloads(
              addDays(thisWeek, -7 * (kWorkloadWindowWeeks - 1)),
              addDays(thisWeek, 7),
              tasks,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Widget wrap(
    ProviderContainer container,
    Widget child, {
    double textScale = 1,
  }) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(useMaterial3: true),
        builder: (context, widget) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: widget!,
        ),
        home: Scaffold(body: child),
      ),
    );
  }

  /// 只放表头，给它足够的空间，避免外层布局干扰手势。
  Widget harness(ProviderContainer container) {
    return wrap(
      container,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: const [WorkloadHeader()],
      ),
    );
  }

  Future<void> expand(WidgetTester tester) async {
    await tester.tap(find.byTooltip('展开工作量热力图'));
    await tester.pumpAndSettle();
  }

  testWidgets('收起时只有曲线和日期条，不建热力图', (tester) async {
    await tester.pumpWidget(harness(makeContainer()));
    await tester.pumpAndSettle();

    expect(find.byType(WeekWorkloadChart), findsOneWidget);
    expect(find.byType(WorkloadHeatmapPanel), findsNothing);
    expect(find.text('11/16 – 11/22'), findsOneWidget);
    expect(find.text('共 $seededTotal 条'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点小横杠展开热力图，再点收起', (tester) async {
    await tester.pumpWidget(harness(makeContainer()));
    await tester.pumpAndSettle();

    await expand(tester);
    expect(find.byType(WorkloadHeatmapPanel), findsOneWidget);
    expect(find.textContaining('共 $seededTotal 条'), findsWidgets);
    expect(find.byTooltip('收起工作量热力图'), findsOneWidget);

    await tester.tap(find.byTooltip('收起工作量热力图'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkloadHeatmapPanel), findsNothing);
  });

  testWidgets('展开后小横杠跟着热力图一起下移，停在面板底部', (tester) async {
    await tester.pumpWidget(harness(makeContainer()));
    await tester.pumpAndSettle();

    final handleBefore = tester.getCenter(find.byTooltip('展开工作量热力图'));
    await expand(tester);

    final handleAfter = tester.getCenter(find.byTooltip('收起工作量热力图'));
    final panelBottom =
        tester.getBottomLeft(find.byType(WorkloadHeatmapPanel)).dy;

    expect(
      handleAfter.dy,
      greaterThan(handleBefore.dy + 40),
      reason: '展开后横杠不能留在日期条下面，要跟着热力图往下走',
    );
    expect(
      handleAfter.dy,
      greaterThan(panelBottom),
      reason: '横杠应该落在热力图面板下方，作为它和待办列表之间的分隔',
    );
  });

  testWidgets('下拉展开、上推收起', (tester) async {
    await tester.pumpWidget(harness(makeContainer()));
    await tester.pumpAndSettle();

    await tester.timedDrag(
      find.byType(WeekWorkloadChart),
      const Offset(0, 160),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WorkloadHeatmapPanel), findsOneWidget,
        reason: '往下拉应该把热力图拉出来');

    await tester.timedDrag(
      find.byType(WorkloadHeatmapPanel),
      const Offset(0, -160),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WorkloadHeatmapPanel), findsNothing, reason: '往上推应该收回去');
  });

  testWidgets('从日期条上往下拉也能展开', (tester) async {
    await tester.pumpWidget(harness(makeContainer()));
    await tester.pumpAndSettle();

    // 日期条本身是横向翻周的 PageView，纵向手势不能被它吃掉
    await tester.timedDrag(
      find.byType(DateStrip),
      const Offset(0, 160),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();

    expect(find.byType(WorkloadHeatmapPanel), findsOneWidget);
  });

  testWidgets('只拉了一点点不会展开', (tester) async {
    await tester.pumpWidget(harness(makeContainer()));
    await tester.pumpAndSettle();

    await tester.timedDrag(
      find.byType(WeekWorkloadChart),
      const Offset(0, 18),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WorkloadHeatmapPanel), findsNothing);
  });

  testWidgets('点热力图里的某天：切到那天并收起面板', (tester) async {
    final container = makeContainer();
    await tester.pumpWidget(harness(container));
    await tester.pumpAndSettle();
    await expand(tester);

    final target = DateTime(2026, 11, 19);
    await tester.tap(find.byKey(ValueKey<DateTime>(target)));
    await tester.pumpAndSettle();

    expect(container.read(selectedDateProvider), target);
    expect(find.byType(WorkloadHeatmapPanel), findsNothing,
        reason: '选完那天要收起来看任务');
  });

  testWidgets('曲线跟着选中日期换周', (tester) async {
    final container = makeContainer();
    await tester.pumpWidget(harness(container));
    await tester.pumpAndSettle();

    container.read(selectedDateProvider.notifier).state = addDays(today, 7);
    await tester.pumpAndSettle();

    expect(find.text('11/23 – 11/29'), findsOneWidget);
    expect(find.text('空闲'), findsOneWidget, reason: '下一周还没安排');
  });

  testWidgets('翻到很早的周时，热力图窗口跟着挪过去', (tester) async {
    final container = makeContainer();
    await tester.pumpWidget(harness(container));
    await tester.pumpAndSettle();

    // 半年前的某天：默认窗口（近 N 周到本周）里没有它
    final farDay = addDays(thisWeek, -7 * 20);
    container.read(selectedDateProvider.notifier).state = farDay;
    await tester.pumpAndSettle();
    await expand(tester);

    expect(find.byType(WorkloadHeatmapPanel), findsOneWidget);
    expect(
      find.byKey(ValueKey<DateTime>(farDay)),
      findsOneWidget,
      reason: '选中的那天要出现在热力图上，否则点了也不知道在哪',
    );
  });

  testWidgets('首页窄屏 + 大字号下展开热力图不溢出', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(
      {CatchUpController.enabledKey: false},
    );
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      wrap(
        makeContainer(dayPage: true, prefs: prefs),
        const DayPage(),
        textScale: 1.4,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await expand(tester);
    expect(find.byType(WorkloadHeatmapPanel), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '展开后也不能溢出');
  });
}
