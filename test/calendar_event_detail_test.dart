import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

    // 开始日显示标题，次日标「续」（时间不进格子，靠 tooltip / 详情查看）；
    // 17 号的议程面板里也会出现这条，所以标题一共两处
    expect(find.text('通宵上线'), findsNWidgets(2));
    expect(find.text('续 通宵上线'), findsOneWidget);
  });

  testWidgets('点日程条弹出详情，不会把用户甩去首页', (tester) async {
    usePhoneSize(tester);
    await tester.pumpWidget(wrap(events: [overnight]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 格子里那条（议程面板里也有一条同名，取树里靠前的那个）
    final line = find.text('通宵上线').first;
    await tester.ensureVisible(line);
    await tester.tap(line);
    await tester.pumpAndSettle();

    // 标题：格子一处 + 议程一处 + 弹层一处
    expect(find.text('通宵上线'), findsNWidgets(3));
    // 跨天的时间范围
    expect(find.textContaining('22:00 →'), findsOneWidget);
    // 日历名与地点都在详情里（议程卡片上也有一份，这里认详情里的那两行）
    expect(find.textContaining('日历 · 工作日历'), findsOneWidget);
    expect(find.textContaining('地点 · 机房'), findsOneWidget);
    // 数据来源说明
    expect(find.textContaining('来自系统日历'), findsOneWidget);
  });

  testWidgets('月视图里点「+N」回到那天并列出全部', (tester) async {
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

    // 周条一格放不下这些内容，「+N」改在全屏月视图里：格子高得多，
    // 一天能摊开 3 条，「+N」再占一行。
    await tester.tap(find.byTooltip('打开月视图'));
    await tester.pumpAndSettle();

    final more = find.text('+3');
    expect(more, findsOneWidget);
    await tester.tap(more);
    await tester.pumpAndSettle();

    // 点「+N」所在的格子 = 选中那天并回日历页：议程面板本来就在下面，
    // 不另弹 sheet。待办排在日程前面，5 条待办会把日程那一段挤到屏幕外，
    // 得先往下滚。
    expect(find.textContaining('共 6 条'), findsOneWidget);
    expect(find.textContaining('待办 · 5 条'), findsOneWidget);

    await tester.drag(find.textContaining('待办 · 5 条'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.textContaining('系统日历 · 1 条'), findsOneWidget);
  });
}
