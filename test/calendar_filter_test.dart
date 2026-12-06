// P1 的两件事：点月份标题选年月、按「待办 / 日程 / 高优先级」筛选。
//
// 筛选只改「看到什么」，不动数据：切回「全部」必须原样回来。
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

Task _task(String id, String title, {int priority = 1, DateTime? due}) {
  final day = due ?? DateTime(2026, 11, 17);
  return Task(
    id: id,
    title: title,
    done: false,
    dueAt: day,
    createdAt: day,
    updatedAt: day,
    sortOrder: 1,
    priority: priority,
    notes: '',
    recurrence: '',
    deleted: false,
  );
}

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
        monthDeviceEventsProvider.overrideWith(
          (ref, month) => Future.value(
            DeviceEventsResult(events: events, calendarCount: 1),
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

  testWidgets('点月份标题能选年月并跳过去', (tester) async {
    final container = await pumpPage(tester);

    await tester.tap(find.text('2026年11月'));
    await tester.pumpAndSettle();
    expect(find.text('选择月份'), findsOneWidget);
    expect(find.text('2026 年'), findsOneWidget);

    await tester.tap(find.text('12 月'));
    await tester.pumpAndSettle();

    expect(container.read(visibleMonthProvider), DateTime(2026, 12, 1));
    expect(find.text('2026年12月'), findsOneWidget);
  });

  testWidgets('选「日程」只剩系统日程', (tester) async {
    await pumpPage(
      tester,
      tasks: [_task('a', '写周报'), _task('b', '交复盘', priority: 2)],
      events: [
        DeviceEvent(
          id: 'e1',
          title: '产品评审',
          start: DateTime(2026, 11, 17, 9, 30),
          allDay: false,
        ),
      ],
    );
    // 默认：待办和日程都在议程里
    expect(find.textContaining('待办 · 2 条'), findsOneWidget);
    expect(find.textContaining('系统日历 · 1 条'), findsOneWidget);

    await tester.tap(find.text('日程'));
    await tester.pumpAndSettle();

    expect(find.textContaining('系统日历 · 1 条'), findsOneWidget);
    expect(find.textContaining('待办 ·'), findsNothing, reason: '待办应整段消失');
    expect(find.text('写周报'), findsNothing);
  });

  testWidgets('选「高优先级」只留高优先级待办，日程也收起', (tester) async {
    await pumpPage(
      tester,
      tasks: [_task('a', '写周报'), _task('b', '交复盘', priority: 2)],
      events: [
        DeviceEvent(
          id: 'e1',
          title: '产品评审',
          start: DateTime(2026, 11, 17, 9, 30),
          allDay: false,
        ),
      ],
    );

    await tester.tap(find.text('高优先级'));
    await tester.pumpAndSettle();

    expect(find.textContaining('待办 · 1 条'), findsOneWidget);
    // 格子里一条、议程里一条
    expect(find.text('交复盘'), findsWidgets);
    expect(find.text('写周报'), findsNothing);
    // 高优先级只看最要紧的待办，会议一并收起，否则格子还是被占满
    expect(find.text('产品评审'), findsNothing);
  });

  testWidgets('筛回「全部」后数据原样回来', (tester) async {
    await pumpPage(
      tester,
      tasks: [_task('a', '写周报')],
      events: [
        DeviceEvent(
          id: 'e1',
          title: '产品评审',
          start: DateTime(2026, 11, 17, 9, 30),
          allDay: false,
        ),
      ],
    );

    await tester.tap(find.text('日程'));
    await tester.pumpAndSettle();
    expect(find.text('写周报'), findsNothing);

    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();

    expect(find.text('写周报'), findsWidgets);
    expect(find.textContaining('系统日历 · 1 条'), findsOneWidget);
  });
}
