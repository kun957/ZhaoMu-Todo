// 宣传片素材出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/promo_wide_preview.dart --update-goldens
//
// 桌面宽度下的首页：宣传片「多端」场景里那张 Windows 窗口用的内容，
// 数据与手机截图同一天（2026-12-08），避免日期对不上。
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

final DateTime _today = DateTime(2026, 12, 8);

Task _task({
  required String id,
  required String title,
  required String notes,
  required int priority,
  int hour = 9,
  bool done = false,
  int dayOffset = 0,
}) {
  final due = addDays(_today, dayOffset).add(Duration(hours: hour));
  return Task(
    id: id,
    title: title,
    notes: notes,
    priority: priority,
    done: done,
    deleted: false,
    sortOrder: 0,
    createdAt: due.subtract(const Duration(days: 3)),
    updatedAt: due,
    dueAt: due,
    recurrence: '',
    completedAt: done ? due : null,
  );
}

List<Task> _todayTasks() => [
      _task(
        id: 'a1',
        title: '整理本周待办清单',
        notes: '把散落在便签里的三件事补进来',
        priority: 2,
        hour: 9,
      ),
      _task(
        id: 'a2',
        title: '给设计稿补一版间距标注',
        notes: '卡片间距统一到 12 / 16 两档',
        priority: 1,
        hour: 10,
      ),
      _task(
        id: 'a3',
        title: '下午 3 点，产品周会',
        notes: '带上这周的专注时长截图',
        priority: 1,
        hour: 15,
      ),
      _task(
        id: 'a4',
        title: '买牛奶和面包',
        notes: '',
        priority: 0,
        hour: 18,
      ),
      _task(
        id: 'a5',
        title: '补完数据视图的 Markdown 渲染',
        notes: '表格与任务清单分开渲染',
        priority: 2,
        hour: 11,
      ),
      _task(
        id: 'a6',
        title: '给发布说明配三张截图',
        notes: '首页 / 日历 / 专注',
        priority: 1,
        hour: 14,
      ),
      _task(
        id: 'a7',
        title: '把本周的专注记录导出来',
        notes: '',
        priority: 0,
        hour: 8,
        done: true,
      ),
    ];

final _week = [
  _task(id: 'w1', title: '重构专注页状态机', notes: '', priority: 1, dayOffset: -3, done: true),
  _task(id: 'w2', title: '修掉日历翻月时的闪烁', notes: '', priority: 1, dayOffset: -2, done: true),
  _task(id: 'w3', title: '写发布说明', notes: '', priority: 0, dayOffset: -1, done: true),
  _task(id: 'w4', title: '整理需求池', notes: '', priority: 0, dayOffset: 1),
  _task(id: 'w5', title: '跑一遍 flutter analyze', notes: '', priority: 1, dayOffset: 2),
  _task(id: 'w6', title: '准备下周的需求评审材料', notes: '', priority: 1, dayOffset: 3),
];

void main() {
  late SharedPreferences prefs;

  setUpAll(() async {
    await _loadFonts();
    await _loadMaterialIcons();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('preview: 桌面宽度首页', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final all = [..._todayTasks(), ..._week];

    tester.view.physicalSize = const Size(1080 * 2, 780 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => _today),
        dayTasksProvider.overrideWith(
          (ref, day) => Stream<List<Task>>.value(
            all.where((t) => t.dueAt != null && isSameDay(t.dueAt!, day)).toList(),
          ),
        ),
        overdueTasksProvider.overrideWith(
          (ref) => const Stream<List<Task>>.empty(),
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

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: const Scaffold(body: DayPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    try {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/home_wide_promo.png'),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
