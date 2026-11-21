// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/workload_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查曲线、热力图和展开后的排版。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/catch_up.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/day_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/workload_providers.dart';

final DateTime _today = DateTime(2026, 11, 18);

/// 加载 App 真正在用的字体（Noto Sans SC 三字重）和 Material 图标字体。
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

  // 图标：直接用 Flutter SDK 自带的那份，跟真机上的字形一致。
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

Task _task({
  required String id,
  required String title,
  DateTime? due,
  bool done = false,
  String notes = '',
}) {
  return Task(
    id: id,
    title: title,
    notes: notes,
    dueAt: due,
    priority: 1,
    done: done,
    deleted: false,
    sortOrder: 0,
    createdAt: _today,
    updatedAt: _today,
    completedAt: done ? _today : null,
    recurrence: '',
  );
}

/// 造一年的「工作量」：工作日多、周末少，偶尔有几天堆满。
List<Task> _seedTasks() {
  final thisWeek = startOfWeek(_today);
  final start = addDays(thisWeek, -7 * (kWorkloadWindowWeeks - 1));
  final tasks = <Task>[];
  var id = 0;
  for (var i = 0; i < kWorkloadWindowWeeks * 7; i++) {
    final day = addDays(start, i);
    if (day.isAfter(addDays(thisWeek, 6))) continue;
    final weekend = day.weekday >= 6;
    final wave = (i * 13 + 5) % 11;
    var count = weekend ? (wave % 3) : (wave % 5);
    if (wave == 7) count = weekend ? 4 : 7;
    if (day.weekday == DateTime.wednesday && wave > 3) count += 1;
    for (var n = 0; n < count; n++) {
      tasks.add(
        _task(
          id: 'heat-${id++}',
          title: '安排',
          due: day,
          done: n.isEven,
        ),
      );
    }
  }
  tasks.addAll([
    _task(
      id: 'today-1',
      title: 'R3 卡顿 10:09 以前',
      due: _today,
      notes: '帧率掉到 40fps，先抓 trace',
    ),
    _task(id: 'today-2', title: 'R2. 09.41 起弧偏', due: _today),
    _task(id: 'today-3', title: 'L3 起弧偏移', due: _today, done: true),
    _task(
      id: 'today-4',
      title: 'A-230/A-210 申请软件著作权',
      due: _today,
      notes: '材料清单已发给法务',
    ),
    // 首页一屏能装几条，是这次「压紧顶部」要看的重点，故意多排几条。
    _task(
      id: 'today-5',
      title: '把每台设备都改成滑窗偏移特征点算法',
      due: _today,
    ),
    _task(
      id: 'today-6',
      title: '找王正胜反馈批量下载日志文件夹的问题',
      due: _today,
      notes: '需要一份复现步骤',
    ),
    _task(id: 'today-7', title: 'lt100 帧率统计程序优化', due: _today),
    _task(
      id: 'today-8',
      title: '优化卡帧时的行走跟踪',
      due: _today,
      notes: '卡帧不能进行 pid 运算',
    ),
  ]);
  return tasks;
}

void main() {
  late SharedPreferences prefs;

  setUpAll(() async {
    await _loadAppFont();
  });

  setUp(() async {
    // 首页的「每日遗留提醒」读偏好；预览里关掉，别让它挤进版面。
    SharedPreferences.setMockInitialValues(
      {CatchUpController.enabledKey: false},
    );
    prefs = await SharedPreferences.getInstance();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  Widget wrap(ProviderContainer container, {required bool dark}) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: const DayPage(),
      ),
    );
  }

  ProviderContainer makeContainer() {
    final tasks = _seedTasks();
    final thisWeek = startOfWeek(_today);
    final windowStart = addDays(thisWeek, -7 * (kWorkloadWindowWeeks - 1));
    final windowEnd = addDays(thisWeek, 7);
    // DayPage 里的列表会 read 一次仓储，给个内存库兜住，别去碰真实文件
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => _today),
        // 预览里不展示「昨天的活还没做完」那张提醒卡
        overdueTasksProvider.overrideWith(
          (ref) => Stream<List<Task>>.value(const []),
        ),
        dayTasksProvider.overrideWith(
          (ref, day) => Stream<List<Task>>.value(
            tasks
                .where((t) => t.dueAt != null && isSameDay(t.dueAt!, day))
                .toList(),
          ),
        ),
        inboxTasksProvider.overrideWith((ref) => Stream<List<Task>>.value([])),
        weekWorkloadProvider.overrideWith(
          (ref, anchor) => Stream<WorkloadWindow>.value(
            aggregateWorkloads(
              startOfWeek(anchor),
              addDays(startOfWeek(anchor), 7),
              tasks,
            ),
          ),
        ),
        heatmapWorkloadProvider.overrideWith(
          (ref) => Stream<WorkloadWindow>.value(
            aggregateWorkloads(windowStart, windowEnd, tasks),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> pumpPreview(WidgetTester tester, ProviderContainer container,
      {required bool dark}) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(wrap(container, dark: dark));
    await tester.pumpAndSettle();
  }

  // expectLater 之后马上还原平台覆盖：widget 测试的收尾检查不允许留下改动
  Future<void> captureGolden(WidgetTester tester, String name) async {
    try {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets('preview: 收起', (tester) async {
    await pumpPreview(tester, makeContainer(), dark: false);
    await captureGolden(tester, 'home_collapsed');
  });

  testWidgets('preview: 展开', (tester) async {
    await pumpPreview(tester, makeContainer(), dark: false);
    await tester.tap(find.byTooltip('展开工作量热力图'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'home_expanded');
  });

  testWidgets('preview: 展开（深色）', (tester) async {
    await pumpPreview(tester, makeContainer(), dark: true);
    await tester.tap(find.byTooltip('展开工作量热力图'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'home_expanded_dark');
  });

  testWidgets('preview: 桌面宽度展开', (tester) async {
    tester.view.physicalSize = const Size(1000 * 2, 780 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(wrap(makeContainer(), dark: false));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('展开工作量热力图'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'home_expanded_wide');
  });

  // 真机比例：393x852dp + 状态栏 37dp + 底部导航 68dp。
  // 这张用来回答「首页一屏到底能看到几条待办」。
  testWidgets('preview: 真机比例收起', (tester) async {
    tester.view.physicalSize = const Size(393 * 3, 852 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = makeContainer();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: const EdgeInsets.only(top: 37),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: const DayPage(),
            bottomNavigationBar: NavigationBar(
              selectedIndex: 0,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: '首页',
                ),
                NavigationDestination(
                  icon: Icon(Icons.calendar_month_outlined),
                  label: '日历',
                ),
                NavigationDestination(
                  icon: Icon(Icons.timer_outlined),
                  label: '专注',
                ),
                NavigationDestination(
                  icon: Icon(Icons.bar_chart_outlined),
                  label: '统计',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  label: '设置',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await captureGolden(tester, 'home_393_collapsed');
  });
}
