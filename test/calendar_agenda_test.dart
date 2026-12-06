// 日历页「整月网格 + 点某天进独立的一天页」的回归测试。
//
// 守住四件事：
// 1) 日历页是整月（不再是只有一行周条）；
// 2) 点某一天进入独立的一天页，返回后仍选中那天；
// 3) 一天页左右滑能换到相邻的一天；
// 4) 「今天」把月历拉回本月，且不会切回首页。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/device_calendar_service.dart';
import 'package:todo/features/calendar/calendar_day_page.dart';
import 'package:todo/features/calendar/calendar_page.dart';
import 'package:todo/features/calendar/calendar_providers.dart';
import 'package:todo/features/tasks/task_providers.dart';

void main() {
  final today = DateTime(2026, 11, 17);

  Future<ProviderContainer> pumpPage(
    WidgetTester tester, {
    List<Task> tasks = const <Task>[],
    List<DeviceEvent> events = const <DeviceEvent>[],
  }) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => today),
        monthTasksProvider.overrideWith((ref, month) => Stream.value(tasks)),
        // 一天页按「那一天」取待办，测试里直接从同一份数据里筛
        dayTasksProvider.overrideWith(
          (ref, day) => Stream.value(
            tasks
                .where((t) => t.dueAt != null && isSameDay(t.dueAt!, day))
                .toList(),
          ),
        ),
        monthDeviceEventsProvider.overrideWith(
          (ref, month) => Future.value(
            DeviceEventsResult(events: events, calendarCount: events.length),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          home: const CalendarPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return container;
  }

  testWidgets('日历页是整月网格，不再只显示一周', (tester) async {
    await pumpPage(tester);

    // 同一个月里相隔最远的两个日子都在这一屏：
    // 17 号是今天，30 号在月末——只显示一周时 30 号不可能出现
    expect(find.text('17'), findsWidgets);
    expect(find.text('30'), findsWidgets);
    // 星期表头齐全
    for (final label in ['一', '二', '三', '四', '五', '六', '日']) {
      expect(find.text(label), findsWidgets, reason: '缺少星期 $label');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('点某一天进入独立的一天页，返回后仍选中那天', (tester) async {
    final container = await pumpPage(tester);
    // 站在「日历」tab 上（首页 0 / 日历 1）：点某天绝不能把人甩回首页
    container.read(homeTabProvider.notifier).state = 1;
    expect(find.byType(CalendarDayPage), findsNothing);

    await tester.tap(find.text('23'));
    await tester.pumpAndSettle();

    expect(find.byType(CalendarDayPage), findsOneWidget, reason: '应该进入一天页');
    expect(
      container.read(homeTabProvider),
      1,
      reason: '点某天只是压一层新页面，不该切到首页 tab',
    );
    expect(container.read(selectedDateProvider), DateTime(2026, 11, 23));
    // 一天页的页头写着那天的日期
    expect(find.textContaining('11月23日'), findsOneWidget);

    await tester.tap(find.byTooltip('返回月历'));
    await tester.pumpAndSettle();

    expect(find.byType(CalendarDayPage), findsNothing);
    expect(container.read(homeTabProvider), 1, reason: '返回后还在日历 tab');
    expect(container.read(selectedDateProvider), DateTime(2026, 11, 23));
  });

  testWidgets('一天页左右滑换到相邻的一天', (tester) async {
    final container = await pumpPage(tester);

    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarDayPage), findsOneWidget);

    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1200);
    await tester.pumpAndSettle();

    expect(container.read(selectedDateProvider), DateTime(2026, 11, 18));
    expect(find.textContaining('11月18日'), findsOneWidget);
  });

  testWidgets('点「今天」把月历拉回本月，不会切回首页', (tester) async {
    final container = await pumpPage(tester);
    container.read(homeTabProvider.notifier).state = 1;
    // 先把可见月份和选中日期弄到别的月
    container.read(visibleMonthProvider.notifier).state = DateTime(2026, 12, 1);
    container.read(selectedDateProvider.notifier).state = DateTime(2026, 12, 9);
    await tester.pumpAndSettle();

    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();

    expect(container.read(homeTabProvider), 1, reason: '「今天」不该把人甩回首页');
    expect(container.read(selectedDateProvider), today);
    expect(container.read(visibleMonthProvider), DateTime(2026, 11, 1));
    expect(find.text('2026年11月'), findsOneWidget);
  });
}
