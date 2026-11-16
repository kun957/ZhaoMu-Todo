import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/desktop_shell.dart';
import 'core/notification_service.dart';
import 'core/theme_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 主题偏好要同步可读，所以先把 SharedPreferences 实例准备好再 runApp
  final prefs = await SharedPreferences.getInstance();
  await NotificationService.instance.init();
  // 桌面端：托盘 + 全局快捷键 + 开机自启；移动端直接短路
  await DesktopShell.instance.init();
  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const QingdanApp(),
    ),
  );
}
