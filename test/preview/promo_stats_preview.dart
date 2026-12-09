// 宣传片素材出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/promo_stats_preview.dart --update-goldens
//
// 宣传片「回顾」场景左边那台手机：统计页按 2026-12-08 那一周出图，
// 和其余素材同一天，省得画面里出现 11 月的日期。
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

/// 2026-12-07 是这一周的周一，12-08 是周二（"今天"）。
final DateTime _today = DateTime(2026, 12, 8);
final DateTime _weekStart = startOfWeek(_today);

/// 本周每天完成几条：周一 3 条、周二 5 条，后面还没到。
const List<int> _perDay = [3, 5, 0, 0, 0, 0, 0];

List<Task> _doneTasks() {
  final tasks = <Task>[];
  for (var i = 0; i < _perDay.length; i++) {
    for (var n = 0; n < _perDay[i]; n++) {
      final at = addDays(_weekStart, i).add(Duration(hours: 9 + n * 2));
      tasks.add(
        Task(
          id: 'done-$i-$n',
          title: '已完成 $n',
          notes: '',
          priority: 1,
          done: true,
          deleted: false,
          sortOrder: 0,
          createdAt: at.subtract(const Duration(days: 2)),
          updatedAt: at,
          dueAt: at,
          completedAt: at,
          recurrence: '',
        ),
      );
    }
  }
  return tasks;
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

  testWidgets('preview: 统计（宣传片用，12-08 那周）', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          todayProvider.overrideWith((ref) => _today),
          weekStatsProvider.overrideWith((ref) {
            final start = ref.watch(statsWeekStartProvider);
            final elapsed = isSameDay(start, _weekStart)
                ? daysBetween(start, _today) + 1
                : 7;
            return Stream.value(
              aggregateWeekStats(
                start,
                _doneTasks(),
                elapsedDays: elapsed,
              ),
            );
          }),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: const StatsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    try {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/stats_week_promo.png'),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
