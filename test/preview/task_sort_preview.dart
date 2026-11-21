// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/task_sort_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查：
// 1. 首页顶栏多出一个排序按钮之后，窄屏下挤不挤；
// 2. 排序菜单两行文案的排版；
// 3. 按紧急程度排时列表顺序、卡片第二行的日期；
// 4. 全部待办按紧急程度分组的样子。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/all_tasks_page.dart';
import 'package:todo/features/tasks/day_page.dart';
import 'package:todo/features/tasks/inbox_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_sort_button.dart';

final DateTime _today = DateTime(2026, 11, 21);

/// 加载 App 真正在用的字体（Noto Sans SC 三字重）和 Material 图标字体。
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

Task _task({
  required String id,
  required String title,
  DateTime? due,
  int priority = 1,
  bool done = false,
  String notes = '',
  double order = 1000,
  DateTime? created,
}) {
  return Task(
    id: id,
    title: title,
    notes: notes,
    dueAt: due,
    priority: priority,
    done: done,
    deleted: false,
    sortOrder: order,
    createdAt: created ?? _today,
    updatedAt: _today,
    completedAt: done ? _today : null,
    recurrence: '',
  );
}

List<Task> _dayTasks() => [
      _task(
        id: 'a',
        title: 'R3 卡顿 10:09 以前',
        due: _today,
        priority: 2,
        notes: '帧率掉到 40fps，先抓 trace',
        created: DateTime(2026, 11, 20, 9),
      ),
      _task(
        id: 'b',
        title: 'R2. 09.41 起弧偏',
        due: _today,
        priority: 0,
        created: DateTime(2026, 11, 20, 10),
      ),
      _task(
        id: 'c',
        title: 'A-230/A-210 申请软件著作权',
        due: _today,
        priority: 1,
        notes: '材料清单已发给法务',
        created: DateTime(2026, 11, 20, 11),
      ),
      _task(
        id: 'd',
        title: '优化卡帧时的行走跟踪',
        due: _today,
        priority: 2,
        notes: '卡帧不能进行 pid 运算',
        created: DateTime(2026, 11, 20, 12),
      ),
      _task(
        id: 'e',
        title: 'L3 起弧偏移',
        due: _today,
        priority: 1,
        done: true,
        created: DateTime(2026, 11, 20, 13),
      ),
    ];

List<Task> _openTasks() => [
      _task(
        id: 'open-a',
        title: '把每台设备都改成滑窗偏移特征点算法',
        due: _today,
        priority: 2,
        notes: '先写离线验证脚本',
      ),
      _task(
        id: 'open-b',
        title: 'R3 卡顿 10:09 以前',
        due: addDays(_today, 2),
        priority: 2,
      ),
      _task(
        id: 'open-c',
        title: 'A-230/A-210 申请软件著作权',
        due: addDays(_today, 5),
      ),
      _task(
        id: 'open-d',
        title: '整理这周的会议纪要',
        priority: 1,
      ),
      _task(
        id: 'open-e',
        title: '清理手机下载目录',
        due: addDays(_today, 1),
        priority: 0,
      ),
    ];

ProviderContainer _container({
  required AppDatabase db,
  required SharedPreferences prefs,
  List<Task> dayTasks = const [],
  List<Task> inboxTasks = const [],
  List<Task> openTasks = const [],
}) {
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWith((ref) => db),
      sharedPreferencesProvider.overrideWithValue(prefs),
      todayProvider.overrideWith((ref) => _today),
      dayTasksProvider.overrideWith(
        (ref, day) => Stream<List<Task>>.value(dayTasks),
      ),
      inboxTasksProvider.overrideWith(
        (ref) => Stream<List<Task>>.value(inboxTasks),
      ),
      openTasksProvider.overrideWith(
        (ref) => Stream<List<Task>>.value(openTasks),
      ),
      overdueTasksProvider.overrideWith(
        (ref) => Stream<List<Task>>.value(const []),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget page, {
  Size size = const Size(393, 852),
}) async {
  tester.view.physicalSize = Size(size.width * 3, size.height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) {
  return expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

void main() {
  late AppDatabase db;

  setUpAll(() async {
    await _loadAppFont();
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDownAll(() => db.close());

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('preview: 首页 + 自定义排序', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final container = _container(
      db: db,
      prefs: prefs,
      dayTasks: _dayTasks(),
    );
    await _pump(tester, container, const DayPage());
    await _capture(tester, 'sort_day_custom');
  });

  testWidgets('preview: 首页 + 按紧急程度', (tester) async {
    SharedPreferences.setMockInitialValues({'task_sort_mode': 'priority'});
    final prefs = await SharedPreferences.getInstance();
    final container = _container(
      db: db,
      prefs: prefs,
      dayTasks: _dayTasks(),
    );
    await _pump(tester, container, const DayPage());
    await _capture(tester, 'sort_day_priority');
  });

  testWidgets('preview: 排序菜单', (tester) async {
    SharedPreferences.setMockInitialValues({'task_sort_mode': 'priority'});
    final prefs = await SharedPreferences.getInstance();
    final container = _container(
      db: db,
      prefs: prefs,
      dayTasks: _dayTasks(),
    );
    await _pump(tester, container, const DayPage());

    await tester.tap(find.byType(TaskSortButton));
    await tester.pumpAndSettle();
    await _capture(tester, 'sort_menu');
  });

  testWidgets('preview: 首页 + 按紧急程度（360 窄屏）', (tester) async {
    SharedPreferences.setMockInitialValues({'task_sort_mode': 'priority'});
    final prefs = await SharedPreferences.getInstance();
    final container = _container(
      db: db,
      prefs: prefs,
      dayTasks: _dayTasks(),
    );
    await _pump(
      tester,
      container,
      const DayPage(),
      size: const Size(360, 780),
    );
    await _capture(tester, 'sort_day_priority_360');
  });

  testWidgets('preview: 收件箱 + 按时间', (tester) async {
    SharedPreferences.setMockInitialValues({'task_sort_mode': 'dueDate'});
    final prefs = await SharedPreferences.getInstance();
    final container = _container(
      db: db,
      prefs: prefs,
      inboxTasks: [
        _task(
          id: 'in-1',
          title: '把训练数据整理成表格',
          priority: 2,
          created: DateTime(2026, 11, 20, 15),
        ),
        _task(
          id: 'in-2',
          title: '看一眼同事发来的日志',
          created: DateTime(2026, 11, 20, 9),
        ),
        _task(
          id: 'in-3',
          title: '想想下个月做什么',
          priority: 0,
          created: DateTime(2026, 11, 20, 11),
        ),
      ],
    );
    await _pump(tester, container, const InboxPage());
    await _capture(tester, 'sort_inbox_due');
  });

  testWidgets('preview: 全部待办按紧急程度', (tester) async {
    SharedPreferences.setMockInitialValues({'task_sort_mode': 'priority'});
    final prefs = await SharedPreferences.getInstance();
    final container = _container(
      db: db,
      prefs: prefs,
      openTasks: _openTasks(),
    );
    await _pump(tester, container, const AllTasksPage());
    await _capture(tester, 'sort_all_tasks_priority');
  });

  testWidgets('preview: 全部待办按时间', (tester) async {
    SharedPreferences.setMockInitialValues({'task_sort_mode': 'dueDate'});
    final prefs = await SharedPreferences.getInstance();
    final container = _container(
      db: db,
      prefs: prefs,
      openTasks: _openTasks(),
    );
    await _pump(tester, container, const AllTasksPage());
    await _capture(tester, 'sort_all_tasks_due');
  });
}
