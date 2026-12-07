// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/calendar_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查月视图里的日程条、
// 跨天「续」、以及点开的详情 / 当天安排两张弹层。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/device_calendar_service.dart';
import 'package:todo/core/day.dart';
import 'package:todo/features/calendar/calendar_page.dart';
import 'package:todo/features/calendar/calendar_providers.dart';
import 'package:todo/features/tasks/task_providers.dart';

final DateTime _today = DateTime(2026, 11, 17);

/// 加载 App 真实的字体（Noto Sans SC 三字重）和 Material 图标字体。
///
/// 测试环境默认只有 Ahem（全是方块），不加载就出不了能看的预览图。
Future<void> _loadAppFont() async {
  final loader = FontLoader(kAppFontFamily);
  for (final path in [
    'assets/fonts/NotoSansSC-Regular.ttf',
    'assets/fonts/NotoSansSC-Medium.ttf',
    'assets/fonts/NotoSansSC-SemiBold.ttf',
  ]) {
    final bytes = await File(path).readAsBytes();
    loader.addFont(
      Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
    );
  }
  await loader.load();

  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot == null) return;
  final icons = File(
    '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
  );
  if (!icons.existsSync()) return;
  final iconLoader = FontLoader('MaterialIcons');
  final bytes = await icons.readAsBytes();
  iconLoader.addFont(
    Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
  );
  await iconLoader.load();
}

Task _task(
  String id,
  String title, {
  DateTime? due,
  String notes = '',
  int priority = 1,
}) {
  return Task(
    id: id,
    title: title,
    notes: notes,
    dueAt: due,
    priority: priority,
    done: false,
    deleted: false,
    sortOrder: 0,
    createdAt: _today,
    updatedAt: _today,
    recurrence: '',
  );
}

/// 11 月里铺几天的安排：跨天、全天、带地点备注的都来一条。
///
/// 待办按优先级高低铺开：月视图里一列三色的条子，正是这一版要看的重点。
List<Task> _seedTasks() => [
      _task('t1', '整理评审问题清单', due: DateTime(2026, 11, 17), priority: 2),
      _task('t2', '回王正胜的日志问题',
          due: DateTime(2026, 11, 17), notes: '带复现步骤', priority: 0),
      _task('t3', '写周报', due: DateTime(2026, 11, 19), priority: 1),
      _task('t4', '整理报销单据', due: DateTime(2026, 11, 18), priority: 1),
      _task('t5', '给爸妈打电话', due: DateTime(2026, 11, 21), priority: 2),
      _task('t6', '把埋点表补完', due: DateTime(2026, 11, 24), priority: 0),
      _task('t7', '季度复盘', due: DateTime(2026, 11, 26), priority: 2),
      _task('t8', '读《深度工作》', due: DateTime(2026, 11, 28), priority: 1),
    ];

List<DeviceEvent> _seedEvents() => [
      // 当天最早的一条：格子里应该显示它
      DeviceEvent(
        id: 'e-review',
        title: '产品评审',
        start: DateTime(2026, 11, 17, 9, 30),
        end: DateTime(2026, 11, 17, 10, 30),
        allDay: false,
        calendarName: '工作日历',
        location: '3 楼会议室',
        notes: '带上上一版的埋点数据，重点对一下日活口径。',
      ),
      DeviceEvent(
        id: 'e-onsite',
        title: '出差杭州',
        start: DateTime(2026, 11, 20),
        end: DateTime(2026, 11, 22),
        allDay: true,
        calendarName: '手机',
      ),
      // 跨夜：16 号显示开始时间，17 号显示「续」
      DeviceEvent(
        id: 'e-overnight',
        title: '通宵上线',
        start: DateTime(2026, 11, 16, 22),
        end: DateTime(2026, 11, 17, 2),
        allDay: false,
        calendarName: '工作日历',
      ),
      DeviceEvent(
        id: 'e-standup',
        title: '团队站会',
        start: DateTime(2026, 11, 17, 10),
        end: DateTime(2026, 11, 17, 10, 20),
        allDay: false,
        calendarName: '工作日历',
      ),
      DeviceEvent(
        id: 'e-client',
        title: '客户拜访',
        start: DateTime(2026, 11, 19, 14),
        end: DateTime(2026, 11, 19, 15),
        allDay: false,
        calendarName: '工作日历',
        location: '客户现场',
      ),
    ];

void main() {
  // 月历的收起状态读本地偏好，出图前先准备一份内存实现
  late SharedPreferences prefs;

  setUpAll(() async {
    await _loadAppFont();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Widget wrap(ProviderContainer container, {required bool dark}) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        home: const CalendarPage(),
      ),
    );
  }

  ProviderContainer makeContainer({List<Task>? tasks, DateTime? today}) {
    final taskList = tasks ?? _seedTasks();
    final events = _seedEvents();
    return ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => today ?? _today),
        monthTasksProvider.overrideWith((ref, month) => Stream.value(taskList)),
        dayTasksProvider.overrideWith(
          (ref, day) => Stream.value(
            taskList
                .where((t) => t.dueAt != null && isSameDay(t.dueAt!, day))
                .toList(),
          ),
        ),
        monthDeviceEventsProvider.overrideWith(
          (ref, month) => Future.value(
            DeviceEventsResult(events: events, calendarCount: 2),
          ),
        ),
      ],
    );
  }

  Future<void> pumpPreview(WidgetTester tester, ProviderContainer container,
      {required bool dark,
      Size size = const Size(393, 852),
      double textScale = 1.0}) async {
    // 真机比例：393x852dp
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(wrap(container, dark: dark));
    await tester.pumpAndSettle();
  }

  Future<void> captureGolden(WidgetTester tester, String name) async {
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('preview: 日历页（整月）', (tester) async {
    final container = makeContainer();
    addTearDown(container.dispose);
    await pumpPreview(tester, container, dark: false);
    await captureGolden(tester, 'calendar_events_month');
  });

  testWidgets('preview: 一天页', (tester) async {
    final container = makeContainer();
    addTearDown(container.dispose);
    await pumpPreview(tester, container, dark: false);

    // 点 17 号进去
    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'calendar_day_page');
  });

  testWidgets('preview: 日程详情', (tester) async {
    final container = makeContainer();
    addTearDown(container.dispose);
    await pumpPreview(tester, container, dark: false);

    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('产品评审'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'calendar_event_detail');
  });

  testWidgets('preview: 年月选择', (tester) async {
    final container = makeContainer();
    addTearDown(container.dispose);
    await pumpPreview(tester, container, dark: false);

    await tester.tap(find.text('2026年11月'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'calendar_month_picker');
  });

  testWidgets('preview: 日历页（深色）', (tester) async {
    final container = makeContainer();
    addTearDown(container.dispose);
    await pumpPreview(tester, container, dark: true);
    await captureGolden(tester, 'calendar_events_month_dark');

    await tester.tap(find.text('17'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'calendar_day_page_dark');
  });

  // 12 月只要 5 行：整月铺满屏幕，不再多挂一行全是灰色的「4 5 6 7」。
  // 5 行时每格能分到 100dp 以上，一天摊得开三四条。
  testWidgets('preview: 日历页（5 行的月份，整月铺满）', (tester) async {
    final today = DateTime(2026, 12, 6);
    final tasks = <Task>[
      _task('d1', '焊接的...', due: DateTime(2026, 12, 1), priority: 2),
      _task('d1b', 'L5和R5...', due: DateTime(2026, 12, 1), priority: 2),
      _task('d2', '统一升...', due: DateTime(2026, 12, 2), priority: 0),
      _task('d2b', '待办to...', due: DateTime(2026, 12, 2), priority: 0),
      _task('d2c', '还有三个...', due: DateTime(2026, 12, 2), priority: 1),
      _task('d3', '更新ip...', due: DateTime(2026, 12, 3), priority: 1),
      _task('d3b', 'Todo待...', due: DateTime(2026, 12, 3), priority: 1),
      _task('d4', '同步ip...', due: DateTime(2026, 12, 4), priority: 0),
      _task('d4b', 'Todo每...', due: DateTime(2026, 12, 4), priority: 2),
      _task('d5', '210...', due: DateTime(2026, 12, 5), priority: 2),
      _task('d5b', '行走跟...', due: DateTime(2026, 12, 5), priority: 1),
      _task('d6', '升级10...', due: DateTime(2026, 12, 6), priority: 2),
      _task('d6b', '滑窗偏...', due: DateTime(2026, 12, 6), priority: 0),
      _task('d6c', '熔池帧...', due: DateTime(2026, 12, 6), priority: 0),
      for (var i = 0; i < 10; i++)
        _task(
          'd6x$i',
          '把每台设备的日志都过一遍$i',
          due: DateTime(2026, 12, 6),
          priority: i % 3,
        ),
    ];
    final container = makeContainer(tasks: tasks, today: today);
    addTearDown(container.dispose);
    await pumpPreview(
      tester,
      container,
      dark: false,
      size: const Size(360, 780),
      textScale: 1.5,
    );
    await captureGolden(tester, 'calendar_events_month_5rows');
  });

  // 用户实机：360dp 宽、系统字体 1.5 倍。格子里能画几条、每条露几个字，
  // 都靠这张图看——1.0 倍字体的 393dp 预览看不出「只够一个字」的窘迫。
  testWidgets('preview: 日历页（360 宽 + 大字体 + 一天很多条）', (tester) async {
    final busy = <Task>[
      ..._seedTasks(),
      for (var i = 0; i < 7; i++)
        _task(
          'busy$i',
          '把每台设备的日志都过一遍$i',
          due: DateTime(2026, 11, 17),
          priority: i % 3,
        ),
    ];
    final container = makeContainer(tasks: busy);
    addTearDown(container.dispose);
    await pumpPreview(
      tester,
      container,
      dark: false,
      size: const Size(360, 780),
      textScale: 1.5,
    );
    await captureGolden(tester, 'calendar_events_month_360_large_text');
  });
}
