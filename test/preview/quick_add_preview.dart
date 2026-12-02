// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/quick_add_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查右下角 FAB 与新建任务面板。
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
import 'package:todo/features/tasks/inbox_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/add_task_fab.dart';
import 'package:todo/features/tasks/workload_providers.dart';

final DateTime _today = DateTime(2026, 11, 18);

/// 首页会读排序、主题等偏好，这里给一份空的假数据。
late SharedPreferences _prefs;

/// 主题用的字体是 NotoSansSC（见 core/theme.dart 的 kAppFontFamily），
/// 出图前得按这个名字注册，否则中文全是方块。
Future<void> _loadAppFont() async {
  final loader = FontLoader('NotoSansSC');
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

/// 测试环境默认没有 Material 图标字体，不加载的话所有 Icon 都渲染成方块，
/// 出图看不出 FAB 上的「+」长什么样。优先从项目的 asset 包里取，
/// 取不到再顺着 Flutter SDK 目录找。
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

/// 从 Flutter SDK 的缓存目录里找图标字体：flutter_tester 或 dart 都在
/// `<sdk>/bin/cache/...` 下面，向上几层就能碰到 SDK 根目录。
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

List<Task> _todayTasks() => [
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
    ];

List<Task> _inboxTasks() => [
      _task(id: 'inbox-1', title: '研究一下周报模板'),
      _task(id: 'inbox-2', title: '买猫粮', notes: '低敏的那种'),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    _prefs = await SharedPreferences.getInstance();
    await _loadAppFont();
    await _loadMaterialIcons();
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  Widget wrap(
    ProviderContainer container,
    Widget page, {
    required bool dark,
  }) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: page,
      ),
    );
  }

  ProviderContainer makeContainer({
    required List<Task> tasks,
    required bool inbox,
  }) {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        sharedPreferencesProvider.overrideWithValue(_prefs),
        todayProvider.overrideWith((ref) => _today),
        dayTasksProvider.overrideWith(
          (ref, day) => Stream<List<Task>>.value(
            tasks
                .where((t) => t.dueAt != null && isSameDay(t.dueAt!, day))
                .toList(),
          ),
        ),
        inboxTasksProvider.overrideWith(
          (ref) => Stream<List<Task>>.value(
            inbox ? tasks.where((t) => t.dueAt == null).toList() : const [],
          ),
        ),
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
            aggregateWorkloads(
              addDays(startOfWeek(_today), -7 * (kWorkloadWindowWeeks - 1)),
              addDays(startOfWeek(_today), 7),
              tasks,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> pumpPage(
    WidgetTester tester,
    ProviderContainer container,
    Widget page, {
    required bool dark,
    Size size = const Size(400, 860),
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(wrap(container, page, dark: dark));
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

  testWidgets('preview: 首页 FAB', (tester) async {
    await pumpPage(
      tester,
      makeContainer(tasks: _todayTasks(), inbox: false),
      const DayPage(),
      dark: false,
    );
    await captureGolden(tester, 'add_fab_home');
  });

  testWidgets('preview: 首页 FAB（深色）', (tester) async {
    await pumpPage(
      tester,
      makeContainer(tasks: _todayTasks(), inbox: false),
      const DayPage(),
      dark: true,
    );
    await captureGolden(tester, 'add_fab_home_dark');
  });

  testWidgets('preview: 收件箱 FAB', (tester) async {
    await pumpPage(
      tester,
      makeContainer(tasks: _inboxTasks(), inbox: true),
      const InboxPage(),
      dark: false,
    );
    await captureGolden(tester, 'add_fab_inbox');
  });

  testWidgets('preview: 新建任务面板', (tester) async {
    await pumpPage(
      tester,
      makeContainer(tasks: _todayTasks(), inbox: false),
      const DayPage(),
      dark: false,
    );
    await tester.tap(find.byType(AddTaskFab));
    // 面板有入场动画；新建面板不自动聚焦，推两帧到动画结束即可。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await captureGolden(tester, 'quick_add_sheet');
  });

  testWidgets('preview: 新建任务面板（键盘弹起）', (tester) async {
    await pumpPage(
      tester,
      makeContainer(tasks: _todayTasks(), inbox: false),
      const DayPage(),
      dark: false,
    );
    await tester.tap(find.byType(AddTaskFab));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // 模拟 300dp 高的软键盘，确认面板被整体顶到键盘上方，没被切掉。
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await captureGolden(tester, 'quick_add_sheet_keyboard');
  });

  testWidgets('preview: 新建任务面板（已自动保存）', (tester) async {
    await pumpPage(
      tester,
      makeContainer(tasks: _todayTasks(), inbox: false),
      const DayPage(),
      dark: false,
    );
    await tester.tap(find.byType(AddTaskFab));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.enterText(
      find.byType(TextField).at(0),
      '给发布页补一张空状态图',
    );
    await tester.enterText(
      find.byType(TextField).at(1),
      '截 400×860 的窄屏',
    );
    // 等过自动保存的防抖窗口：底部小字从「自动保存中」变成「已自动保存」。
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();

    await captureGolden(tester, 'quick_add_sheet_saved');
  });

  testWidgets('preview: 翻到别的日期', (tester) async {
    final container = makeContainer(tasks: _todayTasks(), inbox: false);
    container.read(selectedDateProvider.notifier).state = addDays(_today, 3);
    await pumpPage(tester, container, const DayPage(), dark: false);
    await captureGolden(tester, 'add_fab_other_day');
  });

  testWidgets('preview: 宽屏 FAB', (tester) async {
    await pumpPage(
      tester,
      makeContainer(tasks: _todayTasks(), inbox: false),
      const DayPage(),
      dark: false,
      size: const Size(1200, 800),
    );
    await captureGolden(tester, 'add_fab_wide');
  });
}
