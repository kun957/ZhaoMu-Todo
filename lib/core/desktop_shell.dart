// 这几个插件的最新版本把 API 迁到了 nativeapi，同时保留了 legacy 兼容层。
// 先用兼容层把功能跑通（官方明确说 legacy 会保留一段时间），
// 等它们的 native API 稳定后再迁移。下面统一忽略相关告警。
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/legacy.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';

/// 桌面端（Windows / macOS / Linux）的窗口与托盘集成。
///
/// 移动端不初始化任何东西，[isDesktop] 会直接短路。
class DesktopShell with TrayListener, WindowListener {
  DesktopShell._();

  static final DesktopShell instance = DesktopShell._();

  bool _ready = false;

  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  bool get isReady => _ready;

  /// 全局快捷键：Ctrl+Shift+Space 呼出窗口。
  static const String quickHotkeyName = 'qingdan-quick-open';

  Future<void> init() async {
    if (!isDesktop) return;
    try {
      await windowManager.ensureInitialized();
      const options = WindowOptions(
        size: Size(1200, 800),
        minimumSize: Size(900, 600),
        center: true,
        title: '朝暮Todo',
        titleBarStyle: TitleBarStyle.normal,
      );
      // 注意：这里不能 await —— 它会一直等到窗口真正显示出来，
      // 而窗口要等 runApp 之后才会渲染，await 会把启动流程卡死。
      // 全局热键也要等窗口就绪后再注册，否则拿不到消息循环。
      unawaited(
        windowManager.waitUntilReadyToShow(options, () async {
          await windowManager.show();
          await windowManager.focus();
          await windowManager.setPreventClose(true);
          await _setupHotkey();
        }),
      );
      windowManager.addListener(this);

      await _setupTray();
      _setupAutoStart();

      _ready = true;
    } catch (error, stack) {
      debugPrint('桌面集成初始化失败: $error\n$stack');
      _ready = false;
    }
  }

  Future<void> _setupTray() async {
    await trayManager.setIcon('assets/icon/app_icon.ico');
    await trayManager.setToolTip('朝暮Todo');
    await trayManager.setContextMenu(
      Menu(
        items: [
          // 快捷键只在托盘菜单里提示一次：设置页那两行静态说明已经删掉，
          // 放这里既不占设置页空间，又能在用户找「怎么快速呼出」时看到。
          MenuItem(key: 'show', label: '打开朝暮Todo（Ctrl+Shift+Space）'),
          MenuItem(key: 'hide', label: '隐藏到托盘'),
          MenuItem.separator(),
          MenuItem(key: 'exit', label: '退出'),
        ],
      ),
    );
    trayManager.addListener(this);
  }

  Future<void> _setupHotkey() async {
    try {
      await hotKeyManager.register(
        HotKey(
          key: PhysicalKeyboardKey.space,
          modifiers: const [HotKeyModifier.control, HotKeyModifier.shift],
          scope: HotKeyScope.system,
        ),
        keyDownHandler: (_) => showWindow(),
      );
      debugPrint('全局快捷键已注册: Ctrl+Shift+Space');
    } catch (error) {
      // 热键注册失败不影响托盘和其他功能
      debugPrint('全局快捷键注册失败: $error');
    }
  }

  void _setupAutoStart() {
    launchAtStartup.setup(
      appName: '朝暮Todo',
      appPath: Platform.resolvedExecutable,
    );
  }

  Future<void> showWindow() async {
    if (!isDesktop) return;
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> hideToTray() async {
    if (!isDesktop) return;
    await windowManager.hide();
  }

  Future<void> quit() async {
    await trayManager.destroy();
    await windowManager.setPreventClose(false);
    exit(0);
  }

  Future<bool> isAutoStartEnabled() async {
    if (!isDesktop) return false;
    try {
      launchAtStartup.setup(
        appName: '朝暮Todo',
        appPath: Platform.resolvedExecutable,
      );
      return await launchAtStartup.isEnabled();
    } catch (_) {
      return false;
    }
  }

  Future<bool> setAutoStart(bool enabled) async {
    if (!isDesktop) return false;
    try {
      launchAtStartup.setup(
        appName: '朝暮Todo',
        appPath: Platform.resolvedExecutable,
      );
      final ok = enabled
          ? await launchAtStartup.enable()
          : await launchAtStartup.disable();
      return ok;
    } catch (_) {
      return false;
    }
  }

  // ---- TrayListener ----

  @override
  void onTrayIconMouseDown() => showWindow();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show':
        showWindow();
      case 'hide':
        hideToTray();
      case 'exit':
        quit();
    }
  }

  // ---- WindowListener ----

  @override
  void onWindowClose() {
    // 点右上角关闭 = 收进托盘，不是退出
    hideToTray();
  }
}
