// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/update_banner_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下：首页横幅的浅色/深色/大字号，以及设置页里
// 「检查更新」出现新版本时的样子。
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/changelog.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/core/version_check.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/settings/settings_page.dart';
import 'package:todo/features/settings/widgets/check_update_tile.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/update_banner.dart';

/// 字体必须和 App 用同一个族，否则出图全是方块。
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

/// 一条足够长的说明，用来检验两行 + 省略号的表现。
const _info = UpdateInfo(
  version: '0.19.15',
  url:
      'https://github.com/kun957/ZhaoMu-Todo/releases/download/v0.19.15/zhaomu-todo-0.19.15.apk',
  size: 48031651,
  notes: ['首页横幅现在会显示这一版的说明，最长能到两行'],
  page: 'https://github.com/kun957/ZhaoMu-Todo/releases/tag/v0.19.15',
);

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

  Future<void> pumpBanner(
    WidgetTester tester, {
    required bool dark,
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(360 * 2, 150 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            // 真机上横幅顶在状态栏下面，出图也该带着这块高度
            padding: const EdgeInsets.only(top: 24),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              UpdateBanner(
                info: _info,
                isFirst: true,
                onOpen: () {},
                onDismiss: () {},
              ),
            ],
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

  testWidgets('preview: 更新横幅（浅色）', (tester) async {
    await pumpBanner(tester, dark: false);
    await captureGolden(tester, 'update_banner_light');
  });

  testWidgets('preview: 更新横幅（深色）', (tester) async {
    await pumpBanner(tester, dark: true);
    await captureGolden(tester, 'update_banner_dark');
  });

  testWidgets('preview: 更新横幅（大字号）', (tester) async {
    await pumpBanner(tester, dark: false, scale: 1.4);
    await captureGolden(tester, 'update_banner_large_text');
  });

  testWidgets('preview: 设置页的「关于」入口与关于页', (tester) async {
    SharedPreferences.setMockInitialValues({
      'changelog_seen_version': kAppVersion,
      'update_checked_at_ms': DateTime(2026, 12, 6, 1).millisecondsSinceEpoch,
      // 缓存里放一份「最新版本」，设置页据此显示「新版本 0.19.15」
      'update_latest_result': jsonEncode(_info.toJson()),
    });
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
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

    // 「关于」在页面底部：先把这一行带进画面，再点进去截关于页
    await tester.dragUntilVisible(
      find.text('关于朝暮Todo'),
      find.byType(Scrollable).first,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await captureGolden(tester, 'settings_about_entry');

    await tester.tap(find.text('关于朝暮Todo'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'about_page_update');
  });

  testWidgets('preview: 「检查更新」的四种状态', (tester) async {
    final checkedAt = DateTime.now().subtract(const Duration(minutes: 3));

    /// 一组「说明文字 + 那一行」，说明文字只是给看图的人看的，不算界面。
    Widget group(String caption, UpdateCheckState state) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 4),
            child: Text(
              caption,
              style: const TextStyle(fontSize: 11, color: Color(0xFF8B8B8B)),
            ),
          ),
          Material(
            color: Colors.white,
            child: CheckUpdateTileView(state: state, onTap: () {}),
          ),
        ],
      );
    }

    tester.view.physicalSize = const Size(400 * 2, 500 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: Scaffold(
          backgroundColor: const Color(0xFFF3F3F3),
          body: Column(
            children: [
              group('正在检查（此刻不可再点）', const UpdateCheckState(checking: true)),
              group('已是最新（自动检查也照跑过）', UpdateCheckState(checkedAt: checkedAt)),
              group(
                '有新版本（带大小和「新」徽章）',
                UpdateCheckState(latest: _info, checkedAt: checkedAt),
              ),
              group(
                '没连上网络，但之前查到过新版',
                UpdateCheckState(
                  latest: _info,
                  checkedAt: checkedAt,
                  error: UpdateCheckError.network,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // 检查中的进度圈一直在转，不能用 pumpAndSettle
    await tester.pump();

    await captureGolden(tester, 'check_update_states');
  });
}
