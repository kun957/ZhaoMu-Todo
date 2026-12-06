// 日历页从「点右上角箭头翻月」改成「左右滑动翻月」后的回归测试：
// 1) 箭头确实没了；2) 左右滑动能翻月并更新标题；3) 点「今天」能滑回本月；
// 4) 竖向滚动不会被误判成翻月。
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

void main() {
  // 2026-11-17 是「今天」，所在月为 2026 年 11 月。
  final today = DateTime(2026, 11, 17);

  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  ProviderContainer makeContainer() {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => today),
        monthTasksProvider.overrideWith(
          (ref, month) => Stream<List<Task>>.value(const []),
        ),
        monthDeviceEventsProvider.overrideWith(
          (ref, month) => Future.value(
            const DeviceEventsResult(events: [], calendarCount: 0),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<ProviderContainer> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = makeContainer();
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

  testWidgets('月份标题旁不再有左右箭头', (tester) async {
    await pumpPage(tester);

    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.byTooltip('上个月'), findsNothing);
    expect(find.byTooltip('下个月'), findsNothing);
    // 翻月只能靠左右滑；chevron_right 现在是议程里「进入这一天」的指示，
    // 不再代表「下个月」
    expect(find.byIcon(Icons.chevron_left), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('向左滑翻到下一个月', (tester) async {
    final container = await pumpPage(tester);

    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1200);
    await tester.pumpAndSettle();

    expect(
      find.text('2026年12月'),
      findsOneWidget,
      reason: '标题要跟着滑到 12 月',
    );
    expect(container.read(visibleMonthProvider), DateTime(2026, 12, 1));
  });

  testWidgets('向右滑回到上一个月', (tester) async {
    final container = await pumpPage(tester);

    await tester.fling(find.byType(PageView), const Offset(320, 0), 1200);
    await tester.pumpAndSettle();

    expect(find.text('2026年10月'), findsOneWidget);
    expect(container.read(visibleMonthProvider), DateTime(2026, 10, 1));
  });

  testWidgets('滑走之后点「今天」能滑回本月', (tester) async {
    final container = await pumpPage(tester);

    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1200);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1200);
    await tester.pumpAndSettle();
    expect(container.read(visibleMonthProvider), DateTime(2027, 1, 1));

    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();

    expect(
      container.read(visibleMonthProvider),
      DateTime(2026, 11, 1),
      reason: '「今天」要同时把可见月份拉回本月',
    );
    expect(find.text('2026年11月'), findsOneWidget);
  });

  testWidgets('点「今天」只把日期复位，不会切回首页', (tester) async {
    final container = await pumpPage(tester);
    // 用户此刻站在「日历」标签页（首页下标 0、日历下标 1）
    container.read(homeTabProvider.notifier).state = 1;
    // 先把选中日期和可见月份都弄乱，确认「今天」真的能复位
    container.read(selectedDateProvider.notifier).state =
        DateTime(2026, 11, 20);
    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1200);
    await tester.pumpAndSettle();

    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();

    expect(
      container.read(homeTabProvider),
      1,
      reason: '「今天」是日历页里的复位操作，不该把人甩回首页',
    );
    expect(container.read(selectedDateProvider), today);
    expect(container.read(visibleMonthProvider), DateTime(2026, 11, 1));
    expect(find.text('2026年11月'), findsOneWidget);
  });

  testWidgets('竖向拖动只滚动，不会误翻月', (tester) async {
    final container = await pumpPage(tester);

    await tester.drag(find.text('17'), const Offset(0, -160));
    await tester.pumpAndSettle();

    expect(
      container.read(visibleMonthProvider),
      DateTime(2026, 11, 1),
      reason: '竖向滚动不应该改变月份',
    );
  });

  testWidgets('点格子里的日期仍然能选中那一天', (tester) async {
    final container = await pumpPage(tester);

    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();

    expect(container.read(selectedDateProvider), today);
  });
}
