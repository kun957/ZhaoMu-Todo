import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import 'app.dart';
import 'core/changelog.dart';
import 'core/desktop_shell.dart';
import 'core/notification_service.dart';
import 'core/theme_controller.dart';
import 'data/space_store.dart';
import 'features/tasks/widget_note_dialog.dart';

@pragma('vm:entry-point')
Future<void> widgetNoteMain() => runWidgetNote();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 主题偏好要同步可读，所以先把 SharedPreferences 实例准备好再 runApp
  final prefs = await SharedPreferences.getInstance();
  // 赶在任何数据库打开之前确定「当前空间」：有哪几个空间、每个用哪个库名、
  // 老版本单库时代的同步配置归哪个账号。分配错了再改就要动文件。
  await SpaceStore(prefs).bootstrap();
  // 首次安装直接记为已读：更新日志只在升级之后提示「有新版本」
  await ChangelogSeenController.ensureInitialized(prefs);
  // 定时通知依赖时区库：不初始化的话 zonedSchedule 会直接抛异常，
  // 被通知服务吞掉后静默降级到 null —— 就是「到点没反应」。
  try {
    tzdata.initializeTimeZones();
  } catch (_) {
    // 时区库加载失败时番茄钟/提醒走非精确降级，不至于让 App 起不来。
  }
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
