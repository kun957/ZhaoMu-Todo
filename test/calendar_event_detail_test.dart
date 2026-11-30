import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
  Widget wrap({
    required List<DeviceEvent> events,
    List<Task> tasks = const <Task>[],
  }) {
    return ProviderScope(
      overrides: [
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
    await tester.pumpWidget(wrap(events: [overnight]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 开始日显示标题，次日标「续」（时间不进格子，靠 tooltip / 详情查看）
    expect(find.text('通宵上线'), findsOneWidget);
    expect(find.text('续 通宵上线'), findsOneWidget);
  });

  testWidgets('点日程条弹出详情，不会把用户甩去首页', (tester) async {
    await tester.pumpWidget(wrap(events: [overnight]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final line = find.text('通宵上线');
    await tester.ensureVisible(line);
    await tester.tap(line);
    await tester.pumpAndSettle();

    // 标题：格子里一处 + 弹层里一处
    expect(find.text('通宵上线'), findsNWidgets(2));
    // 跨天的时间范围
    expect(find.textContaining('22:00 →'), findsOneWidget);
    // 日历名与地点都在详情里
    expect(find.textContaining('工作日历'), findsOneWidget);
    expect(find.textContaining('机房'), findsOneWidget);
    // 数据来源说明
    expect(find.textContaining('来自系统日历'), findsOneWidget);
  });

  testWidgets('点「+N」弹出当天完整安排', (tester) async {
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

    // 5 条待办只放得下 3 条，加上 1 条日程，剩下全折成「+3」
    final more = find.text('+3');
    expect(more, findsOneWidget);
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();

    expect(find.text('共 6 条'), findsOneWidget);
    expect(find.textContaining('系统日历 · 1 条'), findsOneWidget);
    expect(find.textContaining('待办 · 5 条'), findsOneWidget);
  });
}
