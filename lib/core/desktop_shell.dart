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

  /// 悬浮小窗模式。
  ///
  /// 只用 ValueNotifier 而不是 Riverpod：托盘菜单、全局快捷键都在
  /// ProviderScope 之外，两边都要能直接读写它。界面那边（HomeShell）
  /// 监听这个值，换成 [FloatingCard] 还是正常界面。
  final ValueNotifier<bool> floatingMode = ValueNotifier<bool>(false);

  bool get isFloating => floatingMode.value;

  /// 悬浮小窗的尺寸（逻辑像素）。够放 4~5 条待办，不挡屏幕。
  static const Size floatingSize = Size(340, 520);

  /// 正常窗口的最小尺寸；进小窗前会临时放宽，退出时恢复。
  static const Size normalMinimumSize = Size(900, 600);

  /// 进小窗前的窗口位置，退出时还原到原来的地方（多屏/挪过位置都适用）。
  Rect? _normalBounds;

  /// 进小窗前窗口是不是最大化的；是的话退出时要恢复最大化。
  bool _wasMaximized = false;

  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  bool get isReady => _ready;

  /// 全局快捷键：Ctrl+Shift+Space 呼出窗口。
  static const String quickHotkeyName = 'qingdan-quick-open';

  /// 全局快捷键：Ctrl+Shift+F 切换悬浮小窗。
  static const String floatingHotkeyName = 'qingdan-floating-toggle';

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
    await _refreshTrayMenu();
    trayManager.addListener(this);
  }

  /// 重建托盘菜单。
  ///
  /// 进出悬浮小窗后那一行的文案要跟着变（「悬浮小窗」↔「退出悬浮小窗」），
  /// 所以单独抽出来，切换模式时再调一次。
  Future<void> _refreshTrayMenu() async {
    final floating = floatingMode.value;
    await trayManager.setContextMenu(
      Menu(
        items: [
          // 快捷键只在托盘菜单里提示一次：设置页那两行静态说明已经删掉，
          // 放这里既不占设置页空间，又能在用户找「怎么快速呼出」时看到。
          MenuItem(key: 'show', label: '打开朝暮Todo（Ctrl+Shift+Space）'),
          MenuItem(
            key: 'floating',
            label: floating ? '退出悬浮小窗（Ctrl+Shift+F）' : '悬浮小窗（Ctrl+Shift+F）',
          ),
          MenuItem(key: 'hide', label: '隐藏到托盘'),
          MenuItem.separator(),
          MenuItem(key: 'exit', label: '退出'),
        ],
      ),
    );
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
    // 快速切换悬浮小窗。单独 try：上面那个被别的软件占用时，这个不该跟着失效。
    try {
      await hotKeyManager.register(
        HotKey(
          key: PhysicalKeyboardKey.keyF,
          modifiers: const [HotKeyModifier.control, HotKeyModifier.shift],
          scope: HotKeyScope.system,
          identifier: floatingHotkeyName,
        ),
        keyDownHandler: (_) => toggleFloating(),
      );
      debugPrint('悬浮小窗快捷键已注册: Ctrl+Shift+F');
    } catch (error) {
      debugPrint('悬浮小窗快捷键注册失败: $error');
    }
  }

  void _setupAutoStart() {
    launchAtStartup.setup(
      appName: '朝暮Todo',
      appPath: Platform.resolvedExecutable,
    );
  }

  // ---- 悬浮小窗 ----

  /// 进入 / 退出悬浮小窗。
  ///
  /// 进入时把窗口变成一块无边框、置顶、不占任务栏的小卡片，停在屏幕右上角；
  /// 退出时把边框、尺寸、位置、置顶全部还原回去。
  ///
  /// 注意 `setTitleBarStyle(hidden)` 去掉的是**系统**标题栏和边框，Flutter
  /// 画的内容不受影响；要还原成带标题栏的普通窗口，调 normal 就行，不用重建窗口。
  Future<void> setFloating(bool value) async {
    if (!isDesktop || !_ready) return;
    if (floatingMode.value == value) return;

    if (value) {
      // 最大化时 getBounds() 拿到的是全屏尺寸，退出后恢复回来会变成一个
      // 占满屏幕的普通窗口；先还原成普通状态再记位置，并把最大化记住。
      _wasMaximized = await windowManager.isMaximized();
      if (_wasMaximized) await windowManager.unmaximize();
      _normalBounds = await windowManager.getBounds();
      // 先放开最小尺寸：不放的话 setSize(340x520) 会被 900x600 的下限挡住。
      await windowManager.setMinimumSize(const Size(300, 360));
      await windowManager.setResizable(false);
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setSkipTaskbar(true);
      floatingMode.value = true;
      await windowManager.setSize(floatingSize);
      await _moveToScreenCorner();
      await windowManager.show();
      await windowManager.focus();
    } else {
      floatingMode.value = false;
      await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setSkipTaskbar(false);
      await windowManager.setResizable(true);
      await windowManager.setMinimumSize(normalMinimumSize);
      final bounds = _normalBounds;
      _normalBounds = null;
      if (bounds != null) {
        await windowManager.setBounds(bounds);
      } else {
        await windowManager.setSize(const Size(1200, 800));
        await windowManager.center();
      }
      if (_wasMaximized) {
        _wasMaximized = false;
        await windowManager.maximize();
      }
      await windowManager.show();
      await windowManager.focus();
    }
    await _refreshTrayMenu();
  }

  Future<void> toggleFloating() => setFloating(!floatingMode.value);

  /// 把小窗放到屏幕右上角。
  ///
  /// 用 Flutter 的 display 拿屏幕尺寸（物理像素 ÷ 缩放 = 逻辑像素），
  /// 和 windowManager 的 setPosition 用的是同一套逻辑坐标。
  Future<void> _moveToScreenCorner() async {
    try {
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      final screen = view.display.size / view.devicePixelRatio;
      const margin = 24.0;
      await windowManager.setPosition(
        Offset(screen.width - floatingSize.width - margin, margin),
      );
    } catch (error) {
      // 拿不到屏幕信息就保持当前位置，不影响功能。
      debugPrint('悬浮小窗定位失败: $error');
    }
  }

  Future<void> showWindow() async {
    if (!isDesktop) return;
    // 在小窗里点「打开」= 想用完整界面，先把窗口还原成大窗口。
    if (isFloating) {
      await setFloating(false);
    }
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
      case 'floating':
        toggleFloating();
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
