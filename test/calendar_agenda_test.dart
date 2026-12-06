// 月视图从「导航图」改成「工作台」之后的回归测试。
//
// 三件事必须守住：
// 1) 点日期只换议程，不把人甩回首页；
// 2) 想去首页要显式点「进入这一天」；
// 3) 月历能收起成一周，且状态写进偏好。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/device_calendar_service.dart';
import 'package:todo/features/calendar/calendar_layout.dart';
import 'package:todo/features/calendar/calendar_page.dart';
import 'package:todo/features/calendar/calendar_providers.dart';
import 'package:todo/features/calendar/month_grid.dart';
import 'package:todo/features/tasks/task_providers.dart';

void main() {
  final today = DateTime(2026, 11, 17);

  Future<ProviderContainer> pumpPage(WidgetTester tester) async {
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
        monthTasksProvider.overrideWith(
          (ref, month) => Stream.value(const <Task>[]),
        ),
        monthDeviceEventsProvider.overrideWith(
          (ref, month) => Future.value(
            const DeviceEventsResult(events: [], calendarCount: 0),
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

  testWidgets('点日期只换下方的议程，不切回首页', (tester) async {
    final container = await pumpPage(tester);
    container.read(homeTabProvider.notifier).state = 1;
    expect(find.text('这一天没有安排'), findsOneWidget);

    await tester.tap(find.text('23'));
    await tester.pumpAndSettle();

    expect(container.read(homeTabProvider), 1, reason: '点日期不该离开日历页');
    expect(container.read(selectedDateProvider), DateTime(2026, 11, 23));
    // 议程标题跟着换到 23 号
    expect(find.textContaining('11月23日'), findsOneWidget);
  });

  testWidgets('「进入这一天」才会切回首页', (tester) async {
    final container = await pumpPage(tester);
    container.read(homeTabProvider.notifier).state = 1;

    await tester.tap(find.text('进入这一天'));
    await tester.pumpAndSettle();

    expect(container.read(homeTabProvider), 0);
    expect(container.read(selectedDateProvider), today);
  });

  testWidgets('点「收起成一周」后只剩一行周条，并记住选择', (tester) async {
    final container = await pumpPage(tester);
    expect(find.byType(MonthGrid), findsOneWidget);

    await tester.tap(find.byTooltip('收起成一周'));
    await tester.pumpAndSettle();

    expect(find.byType(WeekStrip), findsOneWidget, reason: '收起后是一行周条');
    expect(find.byType(MonthGrid), findsNothing, reason: '整月网格应该退场');
    expect(container.read(calendarCollapsedProvider), isTrue);
    // 标题旁的按钮变成「展开整月」
    expect(find.byTooltip('展开整月'), findsOneWidget);

    await tester.tap(find.byTooltip('展开整月'));
    await tester.pumpAndSettle();
    expect(find.byType(MonthGrid), findsOneWidget);
    expect(container.read(calendarCollapsedProvider), isFalse);
  });

  testWidgets('收起的偏好会带进下一次启动', (tester) async {
    SharedPreferences.setMockInitialValues({'calendar_month_collapsed': true});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('calendar_month_collapsed'), isTrue);

    // 偏好为 true 时，页面一进来就是周条
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => today),
        monthTasksProvider.overrideWith(
          (ref, month) => Stream.value(const <Task>[]),
        ),
        monthDeviceEventsProvider.overrideWith(
          (ref, month) => Future.value(
            const DeviceEventsResult(events: [], calendarCount: 0),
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

    expect(find.byType(WeekStrip), findsOneWidget);
  });
}
