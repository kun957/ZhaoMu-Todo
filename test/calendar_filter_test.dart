// 日历页的两件事：点月份标题选年月、按内容范围和优先级筛选。
//
// 筛选只改「看到什么」，不动数据：切回「全部」必须原样回来。
// 两维是独立的（内容范围 / 优先级），点过优先级之后必须还能一步回到
// 全部待办——以前它们挤在同一个枚举里，选了优先级就回不去了。
// 月历格子、一天页共用同一个筛选状态，所以两处断言都要看。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/device_calendar_service.dart';
import 'package:todo/features/calendar/calendar_day_page.dart';
import 'package:todo/features/calendar/calendar_filter.dart';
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

  testWidgets('选「日程」后格子只剩系统日程', (tester) async {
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
    // 默认：待办和日程都铺在格子里
    expect(find.text('写周报'), findsWidgets);
    expect(find.text('产品评审'), findsWidgets);

    await tester.tap(find.text('日程'));
    await tester.pumpAndSettle();

    expect(find.text('产品评审'), findsWidgets);
    expect(find.text('写周报'), findsNothing, reason: '待办应整段消失');
    expect(find.text('交复盘'), findsNothing);

    // 进入那天：一天页也跟着只留日程
    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarDayPage), findsOneWidget);
    expect(find.textContaining('系统日历 · 1 条'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);
  });

  testWidgets('选「高优先级」只收窄待办，内容档仍选中「全部」', (tester) async {
    final container = await pumpPage(
      tester,
      tasks: [
        _task('a', '写周报', priority: 0),
        _task('b', '交复盘', priority: 2),
        _task('c', '整理报销', priority: 1),
      ],
      events: [
        DeviceEvent(
          id: 'e1',
          title: '产品评审',
          start: DateTime(2026, 11, 17, 9, 30),
          allDay: false,
        ),
      ],
    );

    // 优先级收在下拉里：先点开「优先级」，再选某一档
    await tester.tap(find.text('优先级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高优先级'));
    await tester.pumpAndSettle();

    expect(find.text('交复盘'), findsWidgets);
    expect(find.text('写周报'), findsNothing, reason: '低优先级的不该出现');
    expect(find.text('整理报销'), findsNothing, reason: '中优先级的不该出现');
    // 优先级是待办的属性，日程没有优先级：不该连会议一起藏掉，
    // 否则「全部」胶囊亮着却看不到日程，名不副实。
    expect(find.text('产品评审'), findsWidgets);
    // 两维独立：内容范围没被优先级顶掉，始终恰好选中一个。
    expect(container.read(calendarScopeProvider), CalendarScope.all);
    expect(container.read(calendarPriorityProvider), CalendarPriority.high);

    // 一天页跟着同一份筛选：也只有高优先级待办 + 日程
    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarDayPage), findsOneWidget);
    expect(find.text('交复盘'), findsWidgets);
    expect(find.text('写周报'), findsNothing);
    expect(find.text('产品评审'), findsWidgets);
  });

  testWidgets('优先级三档可选：低 / 中各自只留自己那一档', (tester) async {
    await pumpPage(
      tester,
      tasks: [
        _task('a', '写周报', priority: 0),
        _task('b', '交复盘', priority: 2),
        _task('c', '整理报销', priority: 1),
      ],
    );

    await tester.tap(find.text('优先级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('低优先级'));
    await tester.pumpAndSettle();
    expect(find.text('写周报'), findsWidgets);
    expect(find.text('交复盘'), findsNothing);
    expect(find.text('整理报销'), findsNothing);

    await tester.tap(find.text('低优先级'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('中优先级'));
    await tester.pumpAndSettle();
    expect(find.text('整理报销'), findsWidgets);
    expect(find.text('写周报'), findsNothing);
    expect(find.text('交复盘'), findsNothing);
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
    expect(find.text('产品评审'), findsWidgets);
  });

  // 用户实机反馈：点过优先级之后就「看不了全部待办」，只能在三个优先级里
  // 打转。下面三条是这个回归的核心：无论从「全部」胶囊还是下拉里的
  // 「不限优先级」，都必须一步回到全部待办。
  testWidgets('点过优先级后，点「全部」一键回到全部待办', (tester) async {
    final container = await pumpPage(
      tester,
      tasks: [
        _task('a', '写周报', priority: 0),
        _task('b', '交复盘', priority: 2),
        _task('c', '整理报销', priority: 1),
      ],
    );

    await tester.tap(find.text('优先级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高优先级'));
    await tester.pumpAndSettle();
    expect(find.text('写周报'), findsNothing);
    expect(find.text('整理报销'), findsNothing);

    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();

    expect(container.read(calendarPriorityProvider), CalendarPriority.all);
    expect(find.text('写周报'), findsWidgets);
    expect(find.text('整理报销'), findsWidgets);
    expect(find.text('交复盘'), findsWidgets);
    // 胶囊也退回未激活的「优先级」，不再挂着上一档的名字
    expect(find.text('优先级'), findsOneWidget);
  });

  testWidgets('优先级下拉里有「不限优先级」，选它退出筛选', (tester) async {
    final container = await pumpPage(
      tester,
      tasks: [
        _task('a', '写周报', priority: 0),
        _task('b', '交复盘', priority: 2),
      ],
    );

    await tester.tap(find.text('优先级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('低优先级'));
    await tester.pumpAndSettle();
    expect(find.text('交复盘'), findsNothing);

    // 胶囊现在写着「低优先级」，点开就能看到「不限优先级」
    await tester.tap(find.text('低优先级'));
    await tester.pumpAndSettle();
    expect(find.text('不限优先级'), findsOneWidget);
    await tester.tap(find.text('不限优先级'));
    await tester.pumpAndSettle();

    expect(container.read(calendarPriorityProvider), CalendarPriority.all);
    expect(find.text('写周报'), findsWidgets);
    expect(find.text('交复盘'), findsWidgets);
  });

  testWidgets('「日程」档里选优先级会自动切到「待办」', (tester) async {
    final container = await pumpPage(
      tester,
      tasks: [
        _task('a', '写周报', priority: 0),
        _task('b', '交复盘', priority: 2),
      ],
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
    expect(find.text('产品评审'), findsWidgets);
    expect(find.text('交复盘'), findsNothing);

    await tester.tap(find.text('优先级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高优先级'));
    await tester.pumpAndSettle();

    expect(container.read(calendarScopeProvider), CalendarScope.tasks);
    expect(find.text('交复盘'), findsWidgets);
    expect(find.text('写周报'), findsNothing);
    expect(find.text('产品评审'), findsNothing);
  });
}
