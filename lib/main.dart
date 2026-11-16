import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/desktop_shell.dart';
import 'core/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.instance.init();
  // 桌面端：托盘 + 全局快捷键 + 开机自启；移动端直接短路
  await DesktopShell.instance.init();
  runApp(const ProviderScope(child: QingdanApp()));
}
