// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/bulk_move_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查批量移动页的间距、
// 日期多选高亮、筛选胶囊和底部操作条。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/bulk_move_page.dart';
import 'package:todo/features/tasks/task_providers.dart';

final DateTime _today = DateTime(2026, 11, 19);

/// 出图必须加载应用真正使用的字族，否则中文全是方块。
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
  int priority = 1,
  double sortOrder = 1000,
}) {
  return Task(
    id: id,
    title: title,
    notes: '',
    dueAt: due,
    priority: priority,
    done: done,
    deleted: false,
    sortOrder: sortOrder,
    createdAt: _today,
    updatedAt: _today,
    completedAt: done ? _today : null,
    recurrence: '',
  );
}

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

  Future<ProviderContainer> makeContainer() async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    for (final task in [
      _task(id: 'a', title: '写周报', due: DateTime(2026, 11, 16), priority: 2),
      _task(
        id: 'b',
        title: '把每台设备都改成滑窗偏移特征点算法',
        due: DateTime(2026, 11, 17),
        sortOrder: 2000,
      ),
      _task(
        id: 'c',
        title: '回邮件',
        due: DateTime(2026, 11, 17),
        sortOrder: 3000,
      ),
      _task(
        id: 'd',
        title: '看日志',
        due: DateTime(2026, 11, 18),
        sortOrder: 4000,
      ),
      _task(
        id: 'e',
        title: '对一下需求',
        due: DateTime(2026, 11, 18),
        done: true,
        sortOrder: 5000,
      ),
      _task(
        id: 'f',
        title: '今天本来就有',
        due: _today,
        sortOrder: 6000,
      ),
      _task(
        id: 'g',
        title: '优化启动速度',
        due: DateTime(2026, 11, 20),
        sortOrder: 7000,
      ),
      _task(
        id: 'h',
        title: '整理发布说明',
        due: DateTime(2026, 11, 23),
        sortOrder: 8000,
      ),
    ]) {
      await db.into(db.tasks).insert(task);
    }

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        todayProvider.overrideWith((ref) => _today),
        selectedDateProvider.overrideWith((ref) => _today),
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
        home: const BulkMovePage(),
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

  Future<void> selectDays(WidgetTester tester, List<DateTime> days) async {
    for (final day in days) {
      final finder = find.byKey(
        ValueKey('bulk_day_${day.year}-${day.month}-${day.day}'),
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    // 点日期时可能把列表滚下去了；出图回到顶部，才看得到第 1 步和月份导航。
    await tester.drag(find.byType(ListView), const Offset(0, 2000));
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

  testWidgets('preview: 批量移动页', (tester) async {
    await pumpPage(tester, await makeContainer(), dark: false);
    await selectDays(tester, [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
    ]);
    await captureGolden(tester, 'bulk_move');
  });

  testWidgets('preview: 批量移动页（深色）', (tester) async {
    await pumpPage(tester, await makeContainer(), dark: true);
    await selectDays(tester, [
      DateTime(2026, 11, 16),
      DateTime(2026, 11, 17),
      DateTime(2026, 11, 18),
    ]);
    await captureGolden(tester, 'bulk_move_dark');
  });

  testWidgets('preview: 批量移动页（360dp 窄屏）', (tester) async {
    await pumpPage(
      tester,
      await makeContainer(),
      dark: false,
      size: const Size(360, 780),
    );
    await selectDays(tester, [DateTime(2026, 11, 17)]);
    await captureGolden(tester, 'bulk_move_360');
  });

  testWidgets('preview: 批量移动页（系统字号 1.3 倍）', (tester) async {
    await pumpPage(
      tester,
      await makeContainer(),
      dark: false,
      textScale: 1.3,
    );
    await selectDays(tester, [DateTime(2026, 11, 17)]);
    await captureGolden(tester, 'bulk_move_large_text');
  });
}
