// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/catch_up_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查「每日遗留提醒」卡片与勾选面板。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/day_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/workload_providers.dart';
import 'package:todo/features/settings/settings_page.dart';

final DateTime _today = DateTime(2026, 11, 19);
final DateTime _yesterday = DateTime(2026, 11, 18);

/// 字体已从 MiSans 换成思源黑体，出图必须加载同一个族，否则字全是方块。
Future<void> _loadFonts() async {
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
}

Future<ByteData?> _loadIconsFromSdk() async {
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    final file = File(
      '${dir.path}/bin/cache/artifacts/material_fonts/'
      'materialicons-regular.otf',
    );
    if (file.existsSync()) {
      final bytes = await file.readAsBytes();
      return ByteData.view(Uint8List.fromList(bytes).buffer);
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}

Future<void> _loadMaterialIcons() async {
  ByteData? data;
  for (final asset in const [
    'fonts/MaterialIcons-Regular.otf',
    'packages/material_ui/fonts/MaterialIcons-Regular.otf',
  ]) {
    try {
      data = await rootBundle.load(asset);
      break;
    } catch (_) {
      continue;
    }
  }
  data ??= await _loadIconsFromSdk();
  if (data == null) return;

  final loader = FontLoader('MaterialIcons');
  loader.addFont(Future.value(data));
  await loader.load();
}

Task _task({
  required String id,
  required String title,
  DateTime? due,
  bool done = false,
  double sortOrder = 1000,
}) {
  return Task(
    id: id,
    title: title,
    notes: '',
    dueAt: due,
    priority: 1,
    done: done,
    deleted: false,
    sortOrder: sortOrder,
    createdAt: _today,
    updatedAt: _today,
    completedAt: done ? _today : null,
    recurrence: '',
  );
}

List<Task> _todayTasks() => [
      _task(id: 't1', title: '把导航改回顶部日期条', due: _today),
      _task(id: 't2', title: 'R3 卡顿 10:09 以前', due: _today, sortOrder: 2000),
      _task(
        id: 't3',
        title: 'L3 起弧偏移',
        due: _today,
        sortOrder: 3000,
        done: true,
      ),
    ];

List<Task> _overdueTasks() => [
      _task(id: 'y1', title: '跟踪左右放在系统参数里面', due: _yesterday),
      _task(
        id: 'y2',
        title: '把每台设备都改成滑窗偏移特征点算法',
        due: _yesterday,
        sortOrder: 2000,
      ),
      _task(
        id: 'y3',
        title: '卡顿不要进行行走跟踪',
        due: _yesterday,
        sortOrder: 3000,
      ),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
    await _loadMaterialIcons();
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  Future<ProviderContainer> makeContainer({
    List<Task>? todayTasks,
    SharedPreferences? prefs,
  }) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final all = [...(todayTasks ?? _todayTasks()), ..._overdueTasks()];

    SharedPreferences.setMockInitialValues({});
    final preferences = prefs ?? await SharedPreferences.getInstance();

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        sharedPreferencesProvider.overrideWithValue(preferences),
        todayProvider.overrideWith((ref) => _today),
        dayTasksProvider.overrideWith(
          (ref, day) => Stream<List<Task>>.value(
            all
                .where((t) => t.dueAt != null && isSameDay(t.dueAt!, day))
                .toList(),
          ),
        ),
        overdueTasksProvider.overrideWith(
          (ref) => Stream<List<Task>>.value(_overdueTasks()),
        ),
        inboxTasksProvider.overrideWith(
          (ref) => const Stream<List<Task>>.empty(),
        ),
        weekWorkloadProvider.overrideWith(
          (ref, anchor) => Stream<WorkloadWindow>.value(
            aggregateWorkloads(
              startOfWeek(anchor),
              addDays(startOfWeek(anchor), 7),
              all,
            ),
          ),
        ),
        heatmapWorkloadProvider.overrideWith(
          (ref) => Stream<WorkloadWindow>.value(
            aggregateWorkloads(
              addDays(startOfWeek(_today), -7 * (kWorkloadWindowWeeks - 1)),
              addDays(startOfWeek(_today), 7),
              all,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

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

  Future<void> pumpPage(
    WidgetTester tester,
    ProviderContainer container, {
    required bool dark,
    Size size = const Size(400, 860),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(wrap(container, dark: dark));
    await tester.pumpAndSettle();
  }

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

  testWidgets('preview: 遗留提醒卡片', (tester) async {
    await pumpPage(tester, await makeContainer(), dark: false);
    expect(find.textContaining('昨天，您有 3 条待办尚未完成'), findsOneWidget);
    await captureGolden(tester, 'catch_up_prompt');
  });

  testWidgets('preview: 遗留提醒卡片（深色）', (tester) async {
    await pumpPage(tester, await makeContainer(), dark: true);
    await captureGolden(tester, 'catch_up_prompt_dark');
  });

  testWidgets('preview: 遗留提醒卡片（360dp 窄屏）', (tester) async {
    await pumpPage(
      tester,
      await makeContainer(),
      dark: false,
      size: const Size(360, 780),
    );
    await captureGolden(tester, 'catch_up_prompt_360');
  });

  testWidgets('preview: 遗留提醒卡片（320dp 三按钮仍一行）', (tester) async {
    await pumpPage(
      tester,
      await makeContainer(),
      dark: false,
      size: const Size(320, 720),
    );
    await captureGolden(tester, 'catch_up_prompt_narrow');
  });

  testWidgets('preview: 遗留提醒卡片（系统字号 1.3 倍）', (tester) async {
    await pumpPage(
      tester,
      await makeContainer(),
      dark: false,
      textScale: 1.3,
    );
    await captureGolden(tester, 'catch_up_prompt_large_text');
  });

  testWidgets('preview: 勾选要移到今天的待办', (tester) async {
    await pumpPage(tester, await makeContainer(), dark: false);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    // 取消一条，顺便看下按钮上的数量变化
    await tester.tap(find.text('跟踪左右放在系统参数里面'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'catch_up_picker');
  });

  testWidgets('preview: 设置页的「每日遗留提醒」开关', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tester.view.physicalSize = const Size(400 * 2, 860 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = await makeContainer();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -520));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'settings_catch_up');
  });
}
