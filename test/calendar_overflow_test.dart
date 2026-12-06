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

/// 日历格子在「内容多 / 格子矮」时不能溢出。
///
/// 之前踩过的坑：格子高度被压到 52~78dp 后，2 条任务 + 「+N」提示
/// 撑破了 Column，整屏刷出 OVERFLOWED BY xxx PIXELS 的红条。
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

  Widget wrap({required List<Task> tasks, required List<DeviceEvent> events}) {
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

  Future<void> pumpAt(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(wrap(
      tasks: [
        makeTask('a', '任务一'),
        makeTask('b', '任务二'),
        makeTask('c', '任务三'),
      ],
      events: [
        DeviceEvent(
          id: 'e1',
          title: '日程一',
          start: DateTime(2026, 11, 17, 10),
          allDay: false,
        ),
        DeviceEvent(
          id: 'e2',
          title: '日程二',
          start: DateTime(2026, 11, 17, 14),
          allDay: false,
        ),
      ],
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('小屏 360x640（格子很矮）时格子不溢出', (tester) async {
    await pumpAt(tester, const Size(360, 640));
    expect(tester.takeException(), isNull, reason: '矮屏不应出现 OVERFLOWED');
  });

  testWidgets('常规 390x844 时格子不溢出', (tester) async {
    await pumpAt(tester, const Size(390, 844));
    expect(tester.takeException(), isNull);
  });

  testWidgets('系统字体放大 1.5 倍时格子不溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpAt(tester, const Size(390, 844));
    expect(
      tester.takeException(),
      isNull,
      reason: '大字体下内容会被裁剪，但绝不能整屏刷 OVERFLOWED',
    );
  });

  testWidgets('矮屏展开本月小结后也不溢出', (tester) async {
    await pumpAt(tester, const Size(360, 640));
    // 小结从一行铺成 8 个小块，高度会翻几倍；页面给它设了上限并内部滚动
    await tester.tap(find.byIcon(Icons.insights_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '展开小结不该把网格挤到溢出');
  });
}
