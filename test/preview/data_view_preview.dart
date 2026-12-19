// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/data_view_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查数据视图的排版。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/settings/data_view_page.dart';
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

Task _task({
  required String id,
  required String title,
  DateTime? dueAt,
  bool done = false,
  int priority = 1,
  String notes = '',
  String recurrence = '',
  String? tag,
  DateTime? completedAt,
}) {
  final now = DateTime(2026, 11, 19, 9);
  return Task(
    id: id,
    title: title,
    notes: notes,
    dueAt: dueAt,
    priority: priority,
    done: done,
    deleted: false,
    sortOrder: 1000,
    createdAt: now,
    updatedAt: now,
    completedAt: completedAt,
    recurrence: recurrence,
    tag: tag,
  );
}

List<Task> _tasks() => [
      _task(
        id: '1',
        title: '写周报',
        dueAt: DateTime(2026, 11, 19),
        priority: 2,
        notes: '带上本周 KPI',
        tag: '工作',
      ),
      _task(
        id: '2',
        title: '整理设计稿',
        dueAt: DateTime(2026, 11, 19),
        recurrence: 'weekly:1,3',
        tag: '工作',
      ),
      _task(
        id: '3',
        title: '回邮件',
        dueAt: DateTime(2026, 11, 19),
        done: true,
        completedAt: DateTime(2026, 11, 19, 16),
        tag: '工作',
      ),
      _task(
        id: '4',
        title: '预约体检',
        dueAt: DateTime(2026, 11, 20),
        tag: '生活',
      ),
      _task(id: '5', title: '想看的书'),
      // 跨天的已完成项：用来检查「按完成日分组」的排版
      _task(
        id: '6',
        title: '整理会议纪要',
        done: true,
        completedAt: DateTime(2026, 11, 18, 17, 20),
      ),
      _task(
        id: '7',
        title: '回访客户',
        done: true,
        completedAt: DateTime(2026, 11, 17, 11, 5),
        tag: '生活',
      ),
    ];

List<FocusSession> _sessions() => [
      for (var i = 0; i < 4; i++)
        FocusSession(
          id: 'f$i',
          taskId: '1',
          startedAt: DateTime(2026, 11, 19, 9 + i, 0),
          endedAt: DateTime(2026, 11, 19, 9 + i, 25),
          durationSeconds: 1500,
          completed: true,
          deleted: false,
          updatedAt: DateTime(2026, 11, 19, 9 + i, 25),
        ),
    ];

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
    bool all = false,
  }) async {
    tester.view.physicalSize = Size(logical.width * 2, logical.height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          todayProvider.overrideWith((ref) => DateTime(2026, 11, 19)),
          dataViewTasksProvider.overrideWith((ref) => Stream.value(_tasks())),
          dataViewFocusProvider.overrideWith((ref) => Stream.value(_sessions())),
          effectiveTagOrderProvider.overrideWith((ref) => const ['工作', '生活']),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: const DataViewPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (all) {
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
    }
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

  testWidgets('preview: 数据视图（今天，浅色）', (tester) async {
    await pumpPreview(tester, dark: false);
    await captureGolden(tester, 'data_view_today');
  });

  testWidgets('preview: 数据视图（全部，深色）', (tester) async {
    await pumpPreview(tester, dark: true, all: true);
    await captureGolden(tester, 'data_view_all_dark');
  });

  testWidgets('preview: 数据视图（360dp 窄屏）', (tester) async {
    await pumpPreview(tester, dark: false, logical: const Size(360, 780));
    await captureGolden(tester, 'data_view_360');
  });
}
