// 日历页改成「周条 + 当天议程」之后的回归测试。
//
// 几件事必须守住：
// 1) 点日期只换议程，不把人甩回首页；
// 2) 想去首页要显式点「进入这一天」；
// 3) 整月概览在独立的全屏月视图里，点一天回来落在那一天；
// 4) 左右滑动换周，选中日跟着换到那一周的同一天。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/device_calendar_service.dart';
import 'package:todo/features/calendar/calendar_page.dart';
import 'package:todo/features/calendar/calendar_providers.dart';
import 'package:todo/features/calendar/month_grid.dart';
import 'package:todo/features/calendar/month_overview_page.dart';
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

  testWidgets('日历页只有一行周条，不再有整月网格', (tester) async {
    await pumpPage(tester);

    expect(find.byType(WeekStrip), findsOneWidget);
    // 2026-11-17 所在周是 16–22，同周内的日期都在
    for (final label in ['16', '17', '18', '22']) {
      expect(find.text(label), findsWidgets, reason: '周条里应该有 $label');
    }
    // 下下周的日期不在这一屏，说明确实只画了一周
    expect(find.text('30'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点日期只换下方的议程，不切回首页', (tester) async {
    final container = await pumpPage(tester);
    container.read(homeTabProvider.notifier).state = 1;
    expect(find.text('这一天没有安排'), findsOneWidget);

    await tester.tap(find.text('19'));
    await tester.pumpAndSettle();

    expect(container.read(homeTabProvider), 1, reason: '点日期不该离开日历页');
    expect(container.read(selectedDateProvider), DateTime(2026, 11, 19));
    // 议程标题跟着换到 19 号
    expect(find.textContaining('11月19日'), findsOneWidget);
  });

  testWidgets('「进入这一天」才会切回首页', (tester) async {
    final container = await pumpPage(tester);
    container.read(homeTabProvider.notifier).state = 1;

    await tester.tap(find.text('进入这一天'));
    await tester.pumpAndSettle();

    expect(container.read(homeTabProvider), 0);
    expect(container.read(selectedDateProvider), today);
  });

  testWidgets('「月」按钮打开全屏月视图，点某天回来落在那天', (tester) async {
    final container = await pumpPage(tester);

    await tester.tap(find.byTooltip('打开月视图'));
    await tester.pumpAndSettle();

    expect(find.byType(MonthOverviewPage), findsOneWidget);
    // 整月铺开：这一屏能看到 11 月 23 日（不在当前周里）
    expect(find.text('23'), findsOneWidget);

    await tester.tap(find.text('23'));
    await tester.pumpAndSettle();

    expect(find.byType(MonthOverviewPage), findsNothing, reason: '点完应该回到日历页');
    expect(container.read(selectedDateProvider), DateTime(2026, 11, 23));
    expect(find.textContaining('11月23日'), findsOneWidget);
    // 周条也跟着滑到 23 号那一周（20–26）
    expect(find.text('26'), findsWidgets);
  });

  testWidgets('向左滑动换到下一周，选中日换成同一周的周三', (tester) async {
    final container = await pumpPage(tester);
    // 先把选中日定在周三，验证「跟着同一天走」
    container.read(selectedDateProvider.notifier).state = DateTime(2026, 11, 18);
    await tester.pumpAndSettle();

    await tester.drag(find.byType(PageView), const Offset(-360, 0));
    await tester.pumpAndSettle();

    expect(container.read(selectedDateProvider), DateTime(2026, 11, 25));
    expect(find.textContaining('11月25日'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
