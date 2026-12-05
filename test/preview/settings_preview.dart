// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/settings_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查设置页顶部账号卡的排版：
// 未登录、已登录、深色、窄屏。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_controller.dart';
import 'package:todo/features/settings/settings_page.dart';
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
  await _loadIconFont();
}

/// 图标字体：`flutter test` 的字体表里没有 MaterialIcons。
Future<void> _loadIconFont() async {
  final file = _findIconFont();
  if (file == null) return;
  final bytes = await file.readAsBytes();
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
  await loader.load();
}

File? _findIconFont() {
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6; i++) {
    for (final candidate in [
      '${dir.path}/material_fonts/materialicons-regular.otf',
      '${dir.path}/cache/artifacts/material_fonts/materialicons-regular.otf',
      '${dir.path}/artifacts/material_fonts/materialicons-regular.otf',
    ]) {
      final file = File(candidate);
      if (file.existsSync()) return file;
    }
    dir = dir.parent;
  }
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final file = File(
        '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf');
    if (file.existsSync()) return file;
  }
  return null;
}

void main() {
  setUpAll(() async {
    await _loadFonts();
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
    bool dark = false,
    Size size = const Size(400, 1800),
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final shared = await SharedPreferences.getInstance();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(shared),
        databaseProvider.overrideWith((ref) => db),
        // 已登录时 syncController 一被读到就会触发一次启动同步；
        // 预览里只重读本地配置，不发真实请求。
        syncControllerProvider.overrideWith((ref) {
          final controller = SyncController(
            service: ref.watch(syncServiceProvider),
            webdav: ref.watch(webDavSyncServiceProvider),
            store: ref.watch(syncStoreProvider),
            db: ref.watch(databaseProvider),
          );
          Future<void>.microtask(controller.refresh);
          return controller;
        }),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = Size(size.width * 2, size.height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> captureGolden(WidgetTester tester, String name) async {
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('preview: 设置页未登录', (tester) async {
    await pumpSettings(tester);
    await captureGolden(tester, 'settings_guest');
  });

  testWidgets('preview: 设置页已登录', (tester) async {
    await pumpSettings(
      tester,
      prefs: {
        'sync_base_url': 'https://sync.example.com',
        'sync_token': 'tok-demo-1234567890',
        'sync_account_name': 'xiaoming',
        'sync_device_name': 'Android 手机',
      },
    );
    await captureGolden(tester, 'settings_signed_in');
  });

  testWidgets('preview: 设置页已登录（深色）', (tester) async {
    await pumpSettings(
      tester,
      prefs: {
        'sync_base_url': 'https://sync.example.com',
        'sync_token': 'tok-demo-1234567890',
        'sync_account_name': 'xiaoming',
        'sync_device_name': 'Android 手机',
      },
      dark: true,
    );
    await captureGolden(tester, 'settings_signed_in_dark');
  });

  testWidgets('preview: 设置页未登录（360dp 窄屏）', (tester) async {
    await pumpSettings(tester, size: const Size(360, 780));
    await captureGolden(tester, 'settings_guest_360');
  });
}
