// 截图/调试专用入口：直接打开「云同步」页并自动同步一次。
//
// 用法：
//   flutter build apk --debug --target-platform android-x64 `
//     -t tool/sync_preview_main.dart --dart-define=SYNC_TOKEN=<同步码>
//
// 不是发布入口，`flutter build apk --release` 默认走 lib/main.dart，不受影响。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:todo/core/theme_controller.dart';
import 'package:todo/features/settings/sync_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();

  // 预置服务地址，但不预置同步码：这样打开就是「未配置」的引导状态。
  await prefs.setString('sync_base_url', 'http://10.0.2.2:8787');
  const token = String.fromEnvironment('SYNC_TOKEN');
  if (token.isNotEmpty) {
    await prefs.setString('sync_token', token);
  }
  await prefs.setString('sync_device_name', 'Pixel 8 模拟器');

  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const _PreviewApp(),
    ),
  );
}

class _PreviewApp extends ConsumerStatefulWidget {
  const _PreviewApp();

  @override
  ConsumerState<_PreviewApp> createState() => _PreviewAppState();
}

class _PreviewAppState extends ConsumerState<_PreviewApp> {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '云同步预览',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E6F5E)),
        useMaterial3: true,
      ),
      home: const SyncPage(),
    );
  }
}
