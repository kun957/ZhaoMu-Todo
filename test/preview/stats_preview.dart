// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/stats_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查统计页按周翻页的排版。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/stats/stats_page.dart';
import 'package:todo/features/stats/stats_providers.dart';
import 'package:todo/features/tasks/task_providers.dart';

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

/// 按天生成已完成任务，用来给柱状图凑数据。
List<Task> _doneTasks(DateTime weekStart, List<int> perDay) {
  final tasks = <Task>[];
  for (var i = 0; i < perDay.length; i++) {
    for (var n = 0; n < perDay[i]; n++) {
      final at = addDays(weekStart, i).add(Duration(hours: 9 + n * 2));
      tasks.add(
        Task(
          id: '${at.millisecondsSinceEpoch}-$n',
          title: '已完成 $n',
          notes: '',
          priority: 1,
          done: true,
          deleted: false,
          sortOrder: 0,
          createdAt: at,
          updatedAt: at,
          completedAt: at,
          recurrence: '',
        ),
      );
    }
  }
  return tasks;
}

/// 本周 / 上一周各自一组数据，空周给空数组。
List<Task> _tasksFor(DateTime weekStart) {
  final weeks = daysBetween(startOfWeek(DateTime(2026, 11, 19)), weekStart) ~/ 7;
  if (weeks == 0) return _doneTasks(weekStart, const [2, 0, 1, 3, 0, 4, 1]);
  if (weeks == -1) return _doneTasks(weekStart, const [1, 3, 0, 2, 5, 0, 2]);
  return const [];
}

void main() {
  setUpAll(() async {
    await _loadFonts();
    await _loadMaterialIcons();
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> pumpPreview(
    WidgetTester tester, {
    required bool dark,
    Size logical = const Size(400, 860),
  }) async {
    tester.view.physicalSize = Size(logical.width * 2, logical.height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          todayProvider.overrideWith((ref) => DateTime(2026, 11, 19)),
          weekStatsProvider.overrideWith((ref) {
            final today = ref.watch(todayProvider);
            final start = ref.watch(statsWeekStartProvider);
            final elapsed =
                isSameDay(start, startOfWeek(today))
                    ? daysBetween(start, today) + 1
                    : 7;
            return Stream.value(
              aggregateWeekStats(
                start,
                _tasksFor(start),
                elapsedDays: elapsed,
              ),
            );
          }),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: const StatsPage(),
        ),
      ),
    );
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

  testWidgets('preview: 统计（本周，浅色）', (tester) async {
    await pumpPreview(tester, dark: false);
    await captureGolden(tester, 'stats_week');
  });

  testWidgets('preview: 统计（上一周，浅色）', (tester) async {
    await pumpPreview(tester, dark: false);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.chevron_left));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'stats_week_prev');
  });

  testWidgets('preview: 统计（空周，浅色）', (tester) async {
    await pumpPreview(tester, dark: false);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.widgetWithIcon(IconButton, Icons.chevron_left));
      await tester.pumpAndSettle();
    }
    await captureGolden(tester, 'stats_week_empty');
  });

  testWidgets('preview: 统计（本周，深色）', (tester) async {
    await pumpPreview(tester, dark: true);
    await captureGolden(tester, 'stats_week_dark');
  });

  testWidgets('preview: 统计（360dp 窄屏）', (tester) async {
    await pumpPreview(tester, dark: false, logical: const Size(360, 780));
    await captureGolden(tester, 'stats_week_360');
  });
}
