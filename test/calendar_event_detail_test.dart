import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/device_calendar_service.dart';
import 'package:todo/features/calendar/calendar_page.dart';
import 'package:todo/features/calendar/calendar_providers.dart';
import 'package:todo/features/tasks/task_providers.dart';

Task makeTask(String id, String title) => Task(
      id: id,
      title: title,
      done: false,
      dueAt: DateTime(2026, 11, 17),
      createdAt: DateTime(2026, 11, 17),
      updatedAt: DateTime(2026, 11, 17),
      sortOrder: 1,
      priority: 0,
      notes: '',
      recurrence: '',
      deleted: false,
    );

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  void usePhoneSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget wrap({
    required List<DeviceEvent> events,
    List<Task> tasks = const <Task>[],
  }) {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => DateTime(2026, 11, 17)),
        monthTasksProvider.overrideWith((ref, month) => Stream.value(tasks)),
        dayTasksProvider.overrideWith(
          (ref, day) => Stream.value(
            tasks
                .where((t) => t.dueAt != null && isSameDay(t.dueAt!, day))
                .toList(),
          ),
        ),
        monthDeviceEventsProvider.overrideWith(
          (ref, month) => Future.value(
            DeviceEventsResult(events: events, calendarCount: 1),
          ),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        home: const CalendarPage(),
      ),
    );
  }

  /// 跨夜日程（11/16 22:00 → 11/17 02:00）。
  final overnight = DeviceEvent(
    id: 'overnight',
    title: '通宵上线',
    start: DateTime(2026, 11, 16, 22),
    end: DateTime(2026, 11, 17, 2),
    allDay: false,
    calendarName: '工作日历',
    location: '机房',
    notes: '带充电器',
  );

  testWidgets('跨夜日程在开始日和次日都显示', (tester) async {
    usePhoneSize(tester);
    await tester.pumpWidget(wrap(events: [overnight]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 16 号（开始）和 17 号（延续）各一条色条；月历格子不区分「续」，
    // 具体时间点和「续」标记进那一天就能看到。
    expect(find.text('通宵上线'), findsNWidgets(2));
  });

  testWidgets('进那一天后点日程条弹出详情，不会把用户甩去首页', (tester) async {
    usePhoneSize(tester);
    await tester.pumpWidget(wrap(events: [overnight]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 月历格子里点 17 号 → 那一天
    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();

    // 一天页里点日程卡 → 详情弹层
    await tester.tap(find.text('通宵上线'));
    await tester.pumpAndSettle();

    // 标题：一天页一处 + 弹层一处（月历已经在背后，不上屏）
    expect(find.text('通宵上线'), findsNWidgets(2));
    // 跨天的时间范围
    expect(find.textContaining('22:00 →'), findsOneWidget);
    // 日历名与地点都在详情里（一天页的卡片上也有一份，这里认详情里的那两行）
    expect(find.textContaining('日历 · 工作日历'), findsOneWidget);
    expect(find.textContaining('地点 · 机房'), findsOneWidget);
    // 数据来源说明
    expect(find.textContaining('来自系统日历'), findsOneWidget);
  });

  testWidgets('格子里放不下时折成「+N」，点进去能看到全部', (tester) async {
    usePhoneSize(tester);
    await tester.pumpWidget(wrap(
      events: [overnight],
      tasks: [
        makeTask('a', '任务一'),
        makeTask('b', '任务二'),
        makeTask('c', '任务三'),
        makeTask('d', '任务四'),
        makeTask('e', '任务五'),
      ],
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 一天 6 条，格子最多摊 3–4 条，剩下的折成「+N」（具体几条随屏高变化，
    // 这里只认「有个 +N」）
    final more = find.byWidgetPredicate(
      (w) => w is Text && (w.data ?? '').startsWith('+'),
    );
    expect(more, findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();

    // 点格子 = 进那一天，全部内容都在
    expect(find.textContaining('共 6 条'), findsOneWidget);
    expect(find.textContaining('待办 · 5 条'), findsOneWidget);

    await tester.drag(find.textContaining('待办 · 5 条'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.textContaining('系统日历 · 1 条'), findsOneWidget);
  });
}
