// 宣传片素材出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/promo_floating_preview.dart --update-goldens
//
// 桌面端「悬浮小窗」那张卡片：透明背景，好让宣传片把它贴到桌面底图上。
import 'dart:io';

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
import 'package:todo/features/tasks/floating_card.dart';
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

final DateTime _today = DateTime(2026, 12, 8);

Task _task({
  required String id,
  required String title,
  required String notes,
  required int priority,
  required int dayOffset,
  int hour = 9,
}) {
  final due = addDays(_today, dayOffset).add(Duration(hours: hour));
  return Task(
    id: id,
    title: title,
    notes: notes,
    priority: priority,
    done: false,
    deleted: false,
    sortOrder: 0,
    createdAt: due.subtract(const Duration(days: 3)),
    updatedAt: due,
    dueAt: due,
    recurrence: '',
  );
}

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

  Future<void> pumpPreview(
    WidgetTester tester, {
    bool dark = false,
    Size logical = const Size(380, 252),
  }) async {
    tester.view.physicalSize = Size(logical.width * 2, logical.height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final overdue = <Task>[
      _task(
        id: 'o1',
        title: '把上周的周报发出去',
        notes: '周五之前',
        priority: 2,
        dayOffset: -1,
      ),
      _task(
        id: 'o2',
        title: '给测试机刷上最新包',
        notes: '顺手验一下小组件',
        priority: 1,
        dayOffset: -1,
        hour: 14,
      ),
    ];
    final today = <Task>[
      _task(
        id: 't1',
        title: '整理本周待办清单',
        notes: '把散落在便签里的三件事补进来',
        priority: 2,
        dayOffset: 0,
      ),
      _task(
        id: 't2',
        title: '给设计稿补一版间距标注',
        notes: '卡片间距统一到 12 / 16 两档',
        priority: 1,
        dayOffset: 0,
        hour: 11,
      ),
      _task(
        id: 't3',
        title: '下午 3 点，产品周会',
        notes: '带上这周的专注时长截图',
        priority: 1,
        dayOffset: 0,
        hour: 15,
      ),
      _task(
        id: 't4',
        title: '买牛奶和面包',
        notes: '',
        priority: 0,
        dayOffset: 0,
        hour: 18,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          todayProvider.overrideWith((ref) => _today),
          dayTasksProvider(_today).overrideWith((ref) => Stream.value(today)),
          overdueTasksProvider.overrideWith((ref) => Stream.value(overdue)),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: Scaffold(
            backgroundColor: const Color(0x00000000),
            body: Center(
              child: SizedBox(
                width: logical.width,
                height: logical.height,
                child: const FloatingCard(),
              ),
            ),
          ),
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

  testWidgets('preview: 悬浮小窗（浅色）', (tester) async {
    await pumpPreview(tester, dark: false);
    await captureGolden(tester, 'floating_card_light');
  });

  testWidgets('preview: 悬浮小窗（深色）', (tester) async {
    await pumpPreview(tester, dark: true);
    await captureGolden(tester, 'floating_card_dark');
  });
}
