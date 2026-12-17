// 桌面端用 window_manager 的 legacy 兼容层监听窗口焦点，见 [_hookDesktopWindow]。
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/legacy.dart';

import '../../core/day.dart';
import '../../core/desktop_shell.dart';
import '../../core/task_reminder_scheduler.dart';
import '../../core/theme_controller.dart';
import '../../core/version_check.dart';
import '../../data/attachment_sync.dart';
import '../../data/auto_backup.dart';
import '../../data/backup_service.dart';
import '../../data/home_widget.dart';
import '../../data/public_backup_exporter.dart';
import '../../data/sync_controller.dart';
import '../calendar/calendar_page.dart';
import '../calendar/calendar_providers.dart';
import '../focus/focus_page.dart';
import '../settings/purchase_page.dart';
import '../settings/settings_page.dart';
import '../settings/sync_page.dart';
import '../settings/widget_appearance_page.dart';
import '../stats/stats_page.dart';
import '../update/update_dialog.dart';
import '../update/update_install_dialog.dart';
import 'day_page.dart';
import 'floating_card.dart';
import 'task_providers.dart';
import 'widgets/task_tile.dart' show openTaskEditor;
import 'widgets/update_banner.dart';

/// 应用外壳：窄屏用底部导航，宽屏自动切成左侧导航栏。
///
/// 四个入口对应四个使用场景：看今天的任务、看整月安排、专注、设置。
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell>
    with WidgetsBindingObserver, WindowListener {
  Timer? _midnightTimer;

  /// 桌面小组件的协调者；非 Android 平台是 null（读一次 provider 也会返回
  /// 一个空壳，这里只是省得每处都判空）。
  HomeWidgetController? _homeWidget;

  /// 是否挂上了桌面端的窗口焦点监听（测试环境没有窗口插件，挂不上）。
  bool _windowHooked = false;

  /// 外观设置页是不是已经开着。
  ///
  /// 卡在桌面上时反复点齿轮会连续启动 Activity，回前台的回调也可能连发两次
  /// （冷启动 + resumed）；不加这道闸，设置页会一层层叠上去。
  bool _widgetAppearanceOpen = false;

  static const List<({String label, IconData icon, IconData selected})> _tabs =
      [
    (label: '首页', icon: Icons.home_outlined, selected: Icons.home),
    (
      label: '日历',
      icon: Icons.calendar_month_outlined,
      selected: Icons.calendar_month
    ),
    (label: '专注', icon: Icons.timer_outlined, selected: Icons.timer),
    (
      label: '统计',
      icon: Icons.bar_chart_outlined,
      selected: Icons.bar_chart,
    ),
    (label: '设置', icon: Icons.settings_outlined, selected: Icons.settings),
  ];

  static const List<Widget> _pages = [
    DayPage(),
    CalendarPage(),
    FocusPage(),
    StatsPage(),
    SettingsPage(),
  ];

  /// 截图 / 演示用开关，靠 `--dart-define` 注入，发布包默认为空、无任何影响。
  ///
  /// * `DEMO_PAGE=sync`：启动后直接打开「设置 → 云同步」，省掉手点。
  /// * `DEMO_REDEEM=<兑换码>`：页面停一会儿后自动兑换，用来截「续费后」。
  static const String _demoPage = String.fromEnvironment('DEMO_PAGE');
  static const String _demoRedeem = String.fromEnvironment('DEMO_REDEEM');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _hookDesktopWindow();
    // 启动自动备份：读一次 provider 就会创建控制器并开始监听数据库。
    // 放在这里而不是设置页，是因为用户可能从来不打开设置。
    ref.read(autoBackupProvider);
    // 云同步同理，而且它多了两个理由：
    // 1. 控制器负责「数据一改就自动上传」，晚创建就等于这段时间的改动不上传；
    // 2. 创建时会做一次启动拉取，把这期间另一端新增的任务拉下来 ——
    //    冷启动不会触发 resumed 回调，不在这里建就没有别的时机。
    ref.read(syncControllerProvider);
    // 待办定时提醒：读一次就常驻监听任务流。放这里而不是数据库打开前，
    // 是因为要等当前空间的库确定下来；流的第一版顺便重建开机清空的闹钟。
    ref.read(taskReminderSchedulerProvider);
    // 笔记图片补传：以本地目录为准，把「本机有、云端没有」的图补上去。
    // 历史上上传队列被清掉的那批图，只有这一步能找回来。
    unawaited(_backfillImages());
    // 桌面小组件：建立「数据变化 → 桌面重画」的监听，并取回上一次在桌面上
    // 勾掉的重复任务、以及「从桌面点进来」的那条任务。
    _resumeHomeWidget();
    _scheduleMidnightRefresh();
    // 版本检查：晚几秒再问，别和启动时的同步抢带宽、也别拖慢首屏。
    // 控制器内部有 6 小时一次的节流，失败静默，所以这里不用管结果。
    unawaited(_checkUpdateLater());
    // 等第一帧画完再弹「找到自动备份」的对话框，避免和启动动画抢焦点。
    // 演示模式下不弹：那会盖住要截的云同步页。
    if (_demoPage == 'sync') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openDemoSyncPage());
    } else if (_demoPage == 'purchase') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openDemoPurchasePage());
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _offerAutoRestore());
    }
  }

  /// 演示用：直接打开「开通专业版」页。
  Future<void> _openDemoPurchasePage() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const PurchasePage()),
    );
  }

  /// 演示用：直接打开云同步页；给了兑换码就停一会儿自动兑换一次。
  ///
  /// 两个状态各留够截图时间：前 14 秒是「试用中」，兑换后是「已续费」。
  Future<void> _openDemoSyncPage() async {
    if (!mounted) return;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SyncPage()),
      ),
    );
    if (_demoRedeem.isEmpty) return;
    await Future<void>.delayed(const Duration(seconds: 14));
    if (!mounted) return;
    try {
      await ref.read(syncControllerProvider.notifier).redeem(_demoRedeem);
      debugPrint('[demo] 兑换成功');
    } catch (error) {
      debugPrint('[demo] 兑换失败：$error');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unhookDesktopWindow();
    _midnightTimer?.cancel();
    super.dispose();
  }

  /// 桌面端：挂一个窗口焦点监听。
  ///
  /// 只靠 [didChangeAppLifecycleState] 不够 —— Windows/Linux 上
  /// 「切到别的程序再切回来」不一定映射成 `resumed`，实测点别的窗口再点
  /// 本窗口时回调根本不发，结果就是另一台设备删了任务，本机怎么切都不动。
  /// window_manager 直接听窗口的原生激活事件，比 lifecycle 可靠。
  void _hookDesktopWindow() {
    if (kIsWeb) return;
    final isDesktop = defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;
    if (!isDesktop) return;
    try {
      windowManager.addListener(this);
      _windowHooked = true;
    } catch (_) {
      // 测试环境 / 窗口插件不可用：退回只靠 lifecycle。
      _windowHooked = false;
    }
  }

  void _unhookDesktopWindow() {
    if (!_windowHooked) return;
    _windowHooked = false;
    try {
      windowManager.removeListener(this);
    } catch (_) {
      // 窗口已经销毁时移除会抛，忽略即可。
    }
  }

  /// 窗口重新拿到焦点：用户从别的程序切回来了。
  @override
  void onWindowFocus() => _syncFromUserAttention();

  /// 从最小化 / 托盘恢复：同样视为「用户回来了」。
  @override
  void onWindowRestore() => _syncFromUserAttention();

  /// 用户把注意力放回 App 时拉一次增量。
  ///
  /// 只拉不推：本地改动已经由自动推送负责，这里要的是对端的新东西。
  /// 节流在 [SyncController.syncOnResume] 里，重复触发不会打爆服务端。
  void _syncFromUserAttention() {
    if (!mounted) return;
    unawaited(ref.read(syncControllerProvider.notifier).syncOnResume());
    // 顺手补一次图片上传：用户在别的设备上插的图没传成功时，回到这台
    // 设备就补上（[_backfillImages] 内部有节流）。
    unawaited(_backfillImages());
  }

  /// 上次补传图片的时间，用来节流。
  DateTime? _lastBackfillAt;

  /// 把「本机有、云端没有」的笔记图片补传一遍。
  ///
  /// 正常插图会立刻入队上传，但队列有可能被清掉（老版本把图片目录写死成
  /// 根目录，账号空间的图在 `spaces/<id>` 下，找不到文件就被出队了），
  /// 那些图只存在于本地，另一端永远是「图片缺失」。以本地目录为准补一次，
  /// 才救得回来。
  ///
  /// 启动和回到前台各触发一次，10 分钟内不重复；未登录 / 断网静默跳过。
  Future<void> _backfillImages() async {
    final last = _lastBackfillAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 10)) {
      return;
    }
    _lastBackfillAt = DateTime.now();
    try {
      // 让启动时那次文字同步先走：补传可能一次好几 MB，不该和它抢带宽。
      await Future<void>.delayed(const Duration(seconds: 5));
      if (!mounted) return;
      await ref.read(attachmentSyncProvider).backfill();
    } catch (_) {
      // 图片是增强功能：没登录、断网都不该影响别的。
    }
  }

  /// 切空间后 controller 可能已经重建。冷启动也要等首页可用再弹详情。
  void _resumeHomeWidget() {
    final controller = ref.read(homeWidgetProvider);
    _homeWidget = controller;
    unawaited(controller.onAppResumed(
      openDetails: (task) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || ref.read(homeWidgetProvider) != controller) return;
          unawaited(openTaskEditor(context, task));
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      },
      // 桌面卡片右上角的齿轮：直接推外观设置页。用户是冲着「调外观」来的，
      // 让他停在首页再自己找「设置 → 桌面小组件」等于白点一次。
      openWidgetSettings: () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || ref.read(homeWidgetProvider) != controller) return;
          if (_widgetAppearanceOpen) return;
          _widgetAppearanceOpen = true;
          Navigator.of(context)
              .push(
                MaterialPageRoute<void>(
                  builder: (_) => const WidgetAppearancePage(),
                ),
              )
              .whenComplete(() => _widgetAppearanceOpen = false);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      },
    ));
  }

  /// App 回到前台时重读系统日历。
  ///
  /// 典型场景：用户在系统日历 App 里加了日程，再切回本 App——
  /// 系统日历不会给 Flutter 发变更通知，必须在这里主动刷新，
  /// 否则日历页会一直显示切走之前的旧数据。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refreshDeviceCalendar(ref);
      // 云同步的「拉」挂在这里：自动同步只推不拉，不加这一句，
      // 另一台设备刚加的任务就要手动点「立即同步」才看得到。
      _syncFromUserAttention();
      // 桌面小组件是在原生侧直接读写库的：回到前台时补生成重复任务的
      // 「下一次」，并让 drift 知道这些行变了（否则界面还是旧的完成状态）。
      _resumeHomeWidget();
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // 切到后台时立刻补写一次，别等 debounce —— 用户可能切走就直接卸载了
      unawaited(ref.read(autoBackupProvider.notifier).flushNow());
    }
  }

  /// 应用常驻过夜时，「今天」要跟着零点滚动。
  /// 如果用户当时正停在「今天」，选中日期也一起跳到新的一天。
  void _scheduleMidnightRefresh() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = addDays(startOfDay(now), 1);
    _midnightTimer = Timer(
      nextMidnight.difference(now) + const Duration(seconds: 1),
      () {
        final oldToday = ref.read(todayProvider);
        final selected = ref.read(selectedDateProvider);
        final newToday = startOfDay(DateTime.now());
        ref.read(todayProvider.notifier).state = newToday;
        if (isSameDay(selected, oldToday)) {
          ref.read(selectedDateProvider.notifier).state = newToday;
        }
        // 桌面上那张卡片写的也是「今天」，过了零点要立刻换成新一天的列表，
        // 不能等系统下一次 30 分钟的定时刷新。
        _homeWidget?.refreshSoon();
        _scheduleMidnightRefresh();
      },
    );
  }

  /// 切换底部/侧边导航。
  ///
  /// 切到「日历」（下标 1）时主动重读一次系统日历：
  /// 用户可能是先在系统日历里加了日程才切过来，IndexedStack 会保留旧状态。
  void _onTabSelected(int value) {
    ref.read(homeTabProvider.notifier).state = value;
    if (value == 1) refreshDeviceCalendar(ref);
    // 切页面也是「我看一眼有没有新东西」的时机：电脑上窗口一直开着、
    // 又不切走时，靠这一下就能拉到另一台设备的改动。
    _syncFromUserAttention();
  }

  /// 用户选过「不用了」就记一笔，本次安装不再问。
  static const String _autoRestoreOfferedKey = 'auto_restore_offered';

  /// 首次启动时处理「备份目录」这件事。
  ///
  /// 读得到备份就直接问要不要恢复；读不到（全新安装 / 卸载重装）就引导授权一次。
  /// 只在本地库为空时触发，避免正常使用中被反复打扰。
  Future<void> _offerAutoRestore() async {
    if (!mounted) return;
    // Web 没有 SAF，也没有「卸载」这个概念，备份目录这套流程不适用。
    if (kIsWeb) return;
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getBool(_autoRestoreOfferedKey) == true) return;

    final db = ref.read(databaseProvider);
    // 本地已经有数据就不打扰（正常升级、正常使用）
    if ((await db.select(db.tasks).get()).isNotEmpty) return;
    if ((await db.select(db.focusSessions).get()).isNotEmpty) return;
    if (!mounted) return;

    final content = await ref
        .read(publicBackupExporterProvider)
        .read(PublicBackupExporter.autoSaveFileName);
    if (!mounted) return;

    // 自动读不到时的兜底。Android 11+ 在卸载时会把公共文件里登记的归属包名
    // 清掉，重装后的新安装（uid 也变了）被系统挡在外面，MediaStore 查不到这一行。
    // 这是系统安全限制，App 绕不过去，只能引导用户授权一次目录。
    if (content == null || content.isEmpty) {
      await _offerFolderSetup();
      return;
    }

    final BackupPayload payload;
    try {
      payload = BackupPayload.fromJson(
        jsonDecode(content),
        currentSchemaVersion: db.schemaVersion,
      );
    } catch (_) {
      // 备份文件坏了就不打扰启动，用户还能在设置页手动导入
      return;
    }
    if (payload.tasks.isEmpty && payload.focusSessions.isEmpty) return;

    // 关键：询问期间冻结自动备份。
    // 否则用户在这个对话框还没处理时加的第一条任务，会在 2 秒后
    // 把这份「待恢复的备份」覆盖成只有一条记录的新库，数据就真没了。
    final autoBackup = ref.read(autoBackupProvider.notifier)..suspend();
    try {
      final restore = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('找到一份自动备份'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '备份时间：${_describeTime(payload.exportedAt)}\n'
                '内容：${payload.tasks.length} 条任务、'
                '${payload.focusSessions.length} 条专注记录',
              ),
              const SizedBox(height: 12),
              const Text('这是之前自动保存的一份备份，要恢复到这台设备上吗？'),
              const SizedBox(height: 8),
              Text(
                '如果不是你要的数据，点「不用了」即可，原备份文件不会被动。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('不用了'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('恢复'),
            ),
          ],
        ),
      );

      await prefs.setBool(_autoRestoreOfferedKey, true);
      if (restore != true || !mounted) return;

      final result = await ref
          .read(backupServiceProvider)
          .importContent(content, overwrite: true);
      if (!mounted) return;
      final missingImages =
          result.expectedAttachmentCount - result.attachmentCount;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '已恢复 ${result.taskCount} 条任务、'
              '${result.sessionCount} 条专注记录'
              '${result.attachmentCount > 0 ? '、${result.attachmentCount} 张笔记图片' : ''}'
              '${missingImages > 0 ? '；还有 $missingImages 张图片没读回来，'
                  '到设置页授权备份目录后重新导入一次可补回' : ''}',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('恢复失败：$error'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      // 无论恢复与否都解冻；导入成功后的 tableUpdates 会正常触发一次备份
      autoBackup.resume();
    }
  }

  /// 引导用户把「文档」目录授权给 App，只问一次。
  ///
  /// 覆盖两种首次使用的情形：
  /// * **全新安装**：授权后备份固定写同一个文件，不会越存越多；
  /// * **卸载重装**：卸载会清掉 MediaStore 归属和 SAF 持久授权，读不回旧文件，
  ///   授权一次才能把备份捞回来。
  ///
  /// 已经授权过就直接返回，不再打扰。
  Future<void> _offerFolderSetup() async {
    if (!mounted) return;
    final exporter = ref.read(publicBackupExporterProvider);
    if (await exporter.hasFolderAccess()) return;
    if (!mounted) return;

    final prefs = ref.read(sharedPreferencesProvider);
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('把备份目录授权给本 App'),
        content: const Text(
          '授权后，自动备份会固定写在「文档/朝暮Todo」并覆盖同一个文件；'
          '如果这是卸载后重装，还能从那里把上次的数据恢复回来。\n\n'
          '不授权也能正常使用，但重装后 App 读不回旧备份，'
          '文件也可能越存越多。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('以后再说'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('去授权'),
          ),
        ],
      ),
    );
    await prefs.setBool(_autoRestoreOfferedKey, true);
    if (go != true || !mounted) return;
    await _grantFolderAndTryRestore();
  }

  /// 请求目录授权，拿到后（如果库还是空的）尝试从备份里恢复。
  ///
  /// **必须冻住自动备份**：打开系统目录选择器会让 App 进入 paused，
  /// HomeShell 的生命周期回调会在那里触发一次强制写盘。如果此时库还是空的，
  /// 就会把「待恢复的那份备份」覆盖成空文件，数据真就没了。
  Future<void> _grantFolderAndTryRestore() async {
    final exporter = ref.read(publicBackupExporterProvider);
    final autoBackup = ref.read(autoBackupProvider.notifier)..suspend();
    try {
      final granted = await exporter.requestFolderAccess();
      if (!granted || !mounted) return;
      ref.invalidate(folderAccessProvider);

      // 只有空库才自动恢复：用户已经在用的数据不能被一次授权覆盖掉。
      final db = ref.read(databaseProvider);
      final empty = (await db.select(db.tasks).get()).isEmpty &&
          (await db.select(db.focusSessions).get()).isEmpty;
      if (!empty) {
        _tellUser('已授权，备份会固定覆盖「文档/朝暮Todo」里的同一个文件');
        return;
      }

      final content =
          await exporter.read(PublicBackupExporter.autoSaveFileName);
      if (!mounted) return;
      if (content == null || content.isEmpty) {
        _tellUser('已授权。目录里暂时没有备份，之后会自动写到这里');
        return;
      }

      final result = await ref
          .read(backupServiceProvider)
          .importContent(content, overwrite: true);
      if (!mounted) return;
      _tellUser(
        '已恢复 ${result.taskCount} 条任务、${result.sessionCount} 条专注记录'
        '${result.attachmentCount > 0 ? '、${result.attachmentCount} 张笔记图片' : ''}',
      );
    } on PublicExportException catch (error) {
      _tellUser(error.message);
    } catch (error) {
      if (!mounted) return;
      _tellUser('恢复失败：$error');
    } finally {
      // 恢复成功后 tableUpdates 会正常触发一次备份，所以这里直接解冻即可。
      autoBackup.resume();
    }
  }

  void _tellUser(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// 启动后延迟几秒再查版本。
  ///
  /// 放到首帧之后：同步在启动时会拉一轮网络，版本检查没必要跟它抢带宽；
  /// 用户也不会在开屏那一两秒里就去找「有新版本」。
  Future<void> _checkUpdateLater() async {
    await Future<void>.delayed(const Duration(seconds: 5));
    if (!mounted) return;
    await ref.read(updateCheckProvider.notifier).checkIfDue();
    if (!mounted) return;
    await _maybePromptUpdate();
  }

  /// 自动查到新版本时弹更新橱窗。
  ///
  /// 判断走 [UpdateCheckState.shouldAutoPrompt]，而不是「这次查到了才弹」：
  /// 断网启动时检查会被节流跳过，但缓存里已知的版本照样该提醒 —— 用户没网
  /// 不代表他不想装新版。
  Future<void> _maybePromptUpdate() async {
    final notifier = ref.read(updateCheckProvider.notifier);
    final state = ref.read(updateCheckProvider);
    final info = state.latest;
    if (info == null || !state.shouldAutoPrompt) return;

    final action = await showUpdateDialog(
      context,
      info,
      // 自动弹的才给「今天不再提醒」「忽略此版本」：用户没主动问，
      // 打扰他了就该有出口
      autoPrompted: true,
    );
    if (!mounted) return;

    switch (action) {
      case UpdateAction.download:
        await _openUpdate(info);
      case UpdateAction.later:
        notifier.snoozeThisSession();
      case UpdateAction.muteToday:
        await notifier.muteToday();
      case UpdateAction.ignoreVersion:
        await notifier.ignoreThisVersion();
      case null:
        // 点外部或返回键关掉：当作「稍后」，但这一版 banner 还挂着
        break;
    }
  }

  /// 首页顶部的「有新版本」提示条（外观见 [UpdateBanner]）。
  Widget _updateBanner({required bool isFirst}) {
    final info = ref.watch(updateCheckProvider).latest;
    if (info == null) return const SizedBox.shrink();
    return UpdateBanner(
      info: info,
      isFirst: isFirst,
      onOpen: () => _openUpdate(info),
      onDismiss: () => ref.read(updateCheckProvider.notifier).dismissBanner(),
    );
  }

  /// 打开下载页；打不开就把链接复制到剪贴板，别让用户对着一条点不动的横幅。
  /// 用户要更新：Android 走应用内下载 + 系统安装器，桌面把安装包交给系统。
  ///
  /// 具体分派见 `startUpdateInstall` —— 首页横幅、设置页、手动检查三条路
  /// 共用同一套行为，不各自实现一遍。
  Future<void> _openUpdate(UpdateInfo info) async {
    if (!mounted) return;
    await startUpdateInstall(context, info);
  }

  /// 首页顶部的「备份目录未授权」提示条。
  ///
  /// 背景一直铺到状态栏下面，所以顶部 padding 加上了状态栏高度。
  Widget _backupFolderHint() {
    final theme = Theme.of(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final onColor = theme.colorScheme.onSecondaryContainer;
    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: InkWell(
        onTap: _grantFolderAndTryRestore,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, topInset + 10, 8, 10),
          child: Row(
            children: [
              Icon(Icons.folder_off_outlined, size: 18, color: onColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '备份目录未授权，卸载重装后可能找不回数据',
                  style: theme.textTheme.bodySmall?.copyWith(color: onColor),
                ),
              ),
              TextButton(
                onPressed: _grantFolderAndTryRestore,
                child: const Text('去授权'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _describeTime(DateTime value) {
    final local = value.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    // 悬浮小窗模式：整个窗口只画一张待办卡片，导航栏和各页面都不显示。
    // 切换动作可能来自托盘菜单 / 设置页（都不经过 Riverpod），所以用
    // ValueListenableBuilder 盯 DesktopShell 里的那个开关。
    return ValueListenableBuilder<bool>(
      valueListenable: DesktopShell.instance.floatingMode,
      builder: (context, floating, _) {
        if (floating) return const FloatingCard();
        return _buildShell(context);
      },
    );
  }

  /// tab 图标；[dot] 为 true 时在右上角挂一个小圆点。
  ///
  /// 用圆点而不是数字角标：这不是「待办数量」，只是「设置里有东西可看」的
  /// 弱提示。用户把首页横幅关掉之后，也只有它还能告诉用户有新版本。
  Widget _tabIcon(IconData data, {required bool dot}) {
    final icon = Icon(data);
    return dot
        ? Badge(
            backgroundColor: Theme.of(context).colorScheme.error,
            smallSize: 7,
            child: icon,
          )
        : icon;
  }

  Widget _buildShell(BuildContext context) {
    final index = ref.watch(homeTabProvider);
    final wide = MediaQuery.sizeOf(context).width >= 900;

    // 未授权备份目录时，首页顶部常驻一条提醒。
    // 点一下就能授权，省得「重装后才发现备份没生效」。
    final folderAccess = ref.watch(folderAccessProvider);
    final showBackupHint =
        !kIsWeb && index == 0 && folderAccess.value == false;

    // 有新版本时，首页顶部挂一条不打断操作的横幅。
    // 只在首页出现：切到日历/专注时不占地方，也不打断正在进行的事。
    final updateState = ref.watch(updateCheckProvider);
    final showUpdateBanner = index == 0 && updateState.showBanner;
    // 设置 tab 上的小圆点：横幅关掉之后，这是唯一还能发现新版本的地方。
    // 不看 dismissed / 今天不再提醒：那两个关的是「提醒」，红点是「有新版本」
    // 这件事本身；「忽略此版本」是冲着这一版来的，红点一起收。
    final settingsDot = updateState.showUpdateHint;
    final hasHint = showBackupHint || showUpdateBanner;

    final pages = IndexedStack(index: index, children: _pages);
    final body = Column(
      children: [
        if (showBackupHint) _backupFolderHint(),
        if (showUpdateBanner) _updateBanner(isFirst: !showBackupHint),
        Expanded(
          // 提示条已经占掉了状态栏那块高度，页面自己就别再留一遍顶部 padding。
          child: hasHint
              ? MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: pages,
                )
              : pages,
        ),
      ],
    );

    if (!wide) {
      return Scaffold(
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: _onTabSelected,
          destinations: [
            for (var i = 0; i < _tabs.length; i++)
              NavigationDestination(
                icon: _tabIcon(
                  _tabs[i].icon,
                  dot: settingsDot && i == _tabs.length - 1,
                ),
                selectedIcon: _tabIcon(
                  _tabs[i].selected,
                  dot: settingsDot && i == _tabs.length - 1,
                ),
                label: _tabs[i].label,
              ),
          ],
        ),
      );
    }

    final theme = Theme.of(context);
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: true,
            minExtendedWidth: 220,
            backgroundColor: theme.colorScheme.surface,
            selectedIndex: index,
            onDestinationSelected: _onTabSelected,
            leading: Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: Image.asset(
                      'assets/icon/app_logo.png',
                      width: 32,
                      height: 32,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '朝暮Todo',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            destinations: [
              for (var i = 0; i < _tabs.length; i++)
                NavigationRailDestination(
                  icon: _tabIcon(
                    _tabs[i].icon,
                    dot: settingsDot && i == _tabs.length - 1,
                  ),
                  selectedIcon: _tabIcon(
                    _tabs[i].selected,
                    dot: settingsDot && i == _tabs.length - 1,
                  ),
                  label: Text(_tabs[i].label),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ],
      ),
    );
  }
}
