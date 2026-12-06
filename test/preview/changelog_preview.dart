// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/changelog_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查版本卡片的排版和配色。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/settings/changelog_page.dart';
import 'package:todo/features/settings/settings_page.dart';
import 'package:todo/features/tasks/task_providers.dart';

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

void main() {
  setUpAll(() async {
    await _loadFonts();
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> pumpPreview(WidgetTester tester, {required bool dark}) async {
    tester.view.physicalSize = const Size(400 * 2, 860 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: const ChangelogPage(),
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

  testWidgets('preview: 更新日志（浅色）', (tester) async {
    await pumpPreview(tester, dark: false);
    await captureGolden(tester, 'changelog_light');
  });

  testWidgets('preview: 更新日志（深色）', (tester) async {
    await pumpPreview(tester, dark: true);
    await captureGolden(tester, 'changelog_dark');
  });

  // 老版本卡片也走同一套分组，翻下去看一张，确认和历史内容放在一起不难看。
  testWidgets('preview: 更新日志（翻到很早的一版）', (tester) async {
    await pumpPreview(tester, dark: false);
    await tester.scrollUntilVisible(
      find.text('v0.16.17'),
      600,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await captureGolden(tester, 'changelog_history');
  });

  testWidgets('preview: 设置页（备份 + 数据视图入口）', (tester) async {
    // 存一个旧版本号，让入口挂上「新」徽章
    SharedPreferences.setMockInitialValues({
      'changelog_seen_version': '0.9.0',
    });
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        // 设置页里的自动备份会订阅数据库；测试环境没有 path_provider，
        // 用内存库顶掉真实文件连接。
        databaseProvider.overrideWith((ref) => db),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(400 * 2, 860 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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

    // 截图对准备份卡片和新的「数据视图」入口
    await tester.scrollUntilVisible(
      find.text('数据视图'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await captureGolden(tester, 'settings_changelog_entry');
  });
}
