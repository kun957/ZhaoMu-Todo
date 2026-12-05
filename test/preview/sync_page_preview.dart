// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/sync_page_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下，用来肉眼检查云同步页三种状态的排版：
// 没登录、已登录、旧同步码连上的（待绑定账号）。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/attachment_blob_client.dart';
import 'package:todo/data/attachment_sync.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_controller.dart';
import 'package:todo/features/settings/sync_page.dart';
import 'package:todo/features/tasks/task_providers.dart';

/// 预览用的假服务端：只把 `/blob` 能力探测答成 supported，其余一律 404。
///
/// 预览不连真实服务，但 0.17.0 的云同步页会在初始化时自动同步、并探测图片
/// 通道。不 mock 就会渲染出「服务端返回 400 / 不支持图片同步」的失败态，
/// 出图没法用。
final http.Client _fakeBlobHttp = MockClient((request) async {
  if (request.url.path.endsWith('/blob')) {
    return http.Response(
      '{"blobs":true,"version":1}',
      200,
      headers: const {'content-type': 'application/json'},
    );
  }
  return http.Response('{"error":"not_found"}', 404);
});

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

/// 图标字体。
///
/// `flutter test` 的字体表里没有 MaterialIcons，不手动加载的话每个 Icon
/// 都会画成空心方块 —— 出图就完全看不出版式了。这里从 Flutter SDK 的
/// 缓存目录把它加载进来，跑测试的机器上一定有。
Future<void> _loadIconFont() async {
  final file = _findIconFont();
  if (file == null) return;
  final bytes = await file.readAsBytes();
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
  await loader.load();
}

File? _findIconFont() {
  // flutter_tester 在 <sdk>/bin/cache/artifacts/engine/<平台>/ 下，
  // 往上找几层就能碰到 material_fonts。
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

  Future<void> pumpSyncPage(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
    bool dark = false,
    double height = 900,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final shared = await SharedPreferences.getInstance();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(shared),
        databaseProvider.overrideWith((ref) => db),
        // syncControllerProvider 一被读到就会 startWatching（含一次启动同步），
        // 预览里改成「只 refresh 本地配置」，不发真实请求。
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
        // 图片通道探测走假服务端，否则会显示「当前服务地址不支持图片同步」。
        attachmentSyncProvider.overrideWith((ref) {
          final sync = AttachmentSync(
            db: ref.watch(databaseProvider),
            store: ref.watch(syncStoreProvider),
            clientFactory: (baseUrl, token) => AttachmentBlobClient(
              baseUrl: baseUrl,
              token: token,
              client: _fakeBlobHttp,
            ),
          );
          ref.onDispose(sync.dispose);
          return sync;
        }),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = Size(400 * 2, height * 2);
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
          home: const SyncPage(),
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

  testWidgets('preview: 云同步未登录', (tester) async {
    await pumpSyncPage(tester);
    await captureGolden(tester, 'sync_page_guest');
  });

  testWidgets('preview: 云同步已登录', (tester) async {
    await pumpSyncPage(
      tester,
      prefs: {
        'sync_base_url': 'https://sync.example.com',
        'sync_token': 'tok-demo-1234567890',
        'sync_account_name': 'xiaoming',
        'sync_device_name': 'Android 手机',
      },
      height: 1000,
    );
    await captureGolden(tester, 'sync_page_signed_in');
  });

  testWidgets('preview: 云同步旧同步码连接', (tester) async {
    await pumpSyncPage(
      tester,
      prefs: {
        'sync_base_url': 'https://sync.example.com',
        'sync_token': 'tok-legacy-abcdefg',
        'sync_device_name': 'Android 手机',
      },
      height: 1000,
    );
    await captureGolden(tester, 'sync_page_legacy');
  });

  testWidgets('preview: 云同步未登录（展开连接设置）', (tester) async {
    await pumpSyncPage(tester, height: 1100);
    await tester.tap(find.text('连接设置'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'sync_page_guest_advanced');
  });

  testWidgets('preview: 云同步已登录（展开连接设置）', (tester) async {
    await pumpSyncPage(
      tester,
      prefs: {
        'sync_base_url': 'https://sync.example.com',
        'sync_token': 'tok-demo-1234567890',
        'sync_account_name': 'xiaoming',
        'sync_device_name': 'Android 手机',
      },
      height: 1000,
    );
    await tester.tap(find.text('连接设置'));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'sync_page_signed_in_advanced');
  });
}
