/// 桌面小组件（Android 主屏 widget）的 Dart 侧。
///
/// 小组件本身是原生实现（android/app/src/main/kotlin/.../TodoWidget.kt），
/// 数据由原生直接读本地 SQLite —— 这样 **App 没启动时**（开机、系统定时刷新、
/// 桌面一直放着）也能正常显示，不需要为了看两条待办先把 Flutter 引擎拉起来。
///
/// 这里只做原生做不了、或者必须由 Dart 决定的三件事：
/// 1. 把「当前空间用哪个库」告诉原生：切账号等于换库，小组件要跟着换；
/// 2. 数据一变就让桌面重画：监听 drift 的 [AppDatabase.tableUpdates]，
///    防抖后发一次刷新（原生每次刷新都会重新读库）；
/// 3. 接管两个「从桌面发起」的动作：
///    * 在桌面上勾掉的**重复任务**，要在回到前台时补生成下一次；
///    * 点某条任务打开 App 时，跳到那条任务所在的日期。
///
/// 原生勾选是**另一个连接**写的库，drift 感知不到这笔改动。所以处理完回执后
/// 要调用 [AppDatabase.markTablesUpdated]，否则界面、自动备份、自动同步都
/// 还以为那一条没动过。
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/day.dart';
import '../features/tasks/task_providers.dart';
import 'database.dart';
import 'space.dart';
import 'task_repository.dart';

/// 和原生 `cn.lighttodo.todo/widget` 通道对话的瘦封装。
///
/// 非 Android 平台、模拟器、单元测试里所有调用都安静地返回空值：
/// 调用方不需要到处写 `if (Platform.isAndroid)`。
class HomeWidgetBridge {
  const HomeWidgetBridge();

  static const MethodChannel _channel =
      MethodChannel('cn.lighttodo.todo/widget');

  /// 这个宿主有没有桌面小组件。Web / iOS / 桌面端都是 false。
  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// 告诉原生「当前空间用的是哪个库文件」（不带 `.sqlite` 后缀）。
  Future<void> setDatabase(String name) async {
    if (name.isEmpty) return;
    await _call<bool>('setDatabase', <String, Object?>{'name': name});
  }

  /// 让桌面上的所有小组件立即重画一次。
  Future<void> refresh() async {
    await _call<bool>('refreshWidgets');
  }

  /// 当前启动器是否支持「一键把小组件钉到桌面」（Android 8.0+）。
  Future<bool> canPin() async => await _call<bool>('canPinWidget') ?? false;

  /// 请求钉到桌面。返回 true 只代表系统弹出了确认框。
  Future<bool> requestPin() async =>
      await _call<bool>('requestPinWidget') ?? false;

  /// 冷启动时小组件带来的任务 id；没有就返回 null。取一次就清空。
  Future<String?> takeLaunchTaskId() async {
    final id = await _call<String>('takeLaunchTaskId');
    if (id == null || id.isEmpty) return null;
    return id;
  }

  /// 在桌面上勾掉的待办 id 列表（原生只记回执，补「下一次」由 Dart 做）。
  ///
  /// 不管有没有重复规则都会记：非重复任务也要让 drift 知道库被改过。
  Future<List<String>> takeCompletedTaskIds() async {
    final raw = await _call<List<Object?>>('takeCompletedTaskIds');
    if (raw == null) return const <String>[];
    return <String>[
      for (final item in raw)
        if (item != null && '$item'.isNotEmpty) '$item',
    ];
  }

  /// 统一吞掉「插件不存在 / 平台不支持」的异常：小组件是锦上添花，
  /// 绝不能因为它把主流程弄崩。
  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

/// 桌面小组件的运行期协调者：数据变化驱动刷新、回前台补账、处理桌面点击。
class HomeWidgetController {
  HomeWidgetController({
    required AppDatabase db,
    required Space space,
    required TaskRepository repository,
    required void Function(DateTime day) openDay,
    HomeWidgetBridge bridge = const HomeWidgetBridge(),
    this.debounce = const Duration(milliseconds: 600),
    bool? enabled,
  })  : _db = db,
        _space = space,
        _repository = repository,
        _openDay = openDay,
        _bridge = bridge,
        _enabled = enabled ?? HomeWidgetBridge.supported;

  final AppDatabase _db;
  final Space _space;
  final TaskRepository _repository;
  final void Function(DateTime day) _openDay;
  final HomeWidgetBridge _bridge;

  /// 是否真的去操作桌面小组件。默认跟平台走；测试里可以显式打开。
  final bool _enabled;

  /// 写入很密集（拖动排序、批量移动、同步拉取）时，合并成一次刷新。
  final Duration debounce;

  StreamSubscription<Set<TableUpdate>>? _updates;
  Timer? _timer;
  bool _started = false;

  /// 开始监听。非 Android 平台直接什么都不做。
  void start() {
    if (_started || !_enabled) return;
    _started = true;
    unawaited(_syncDatabase());
    _updates = _db.tableUpdates().listen(
      (_) => _scheduleRefresh(),
      // 切空间时旧库会被关掉，这个订阅可能在关闭瞬间报错；忽略即可，
      // 新空间的 controller 会重新订阅新库。
      onError: (Object error, StackTrace stack) {},
    );
  }

  /// 把当前库名同步给原生，并立刻重画一次（切空间后桌面要换成新空间的数据）。
  Future<void> _syncDatabase() async {
    await _bridge.setDatabase(_space.dbName);
    await _bridge.refresh();
  }

  /// 数据刚写完，可以稍后再刷新（供跨零点这类非数据库变化调用）。
  void refreshSoon() {
    if (!_started) return;
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(_bridge.refresh()));
  }

  /// App 回到前台（以及冷启动）时调用。
  ///
  /// 顺序有讲究：先把桌面勾选的重复任务补生成，再通知 drift 这些表变了，
  /// 最后才处理「点击的是哪条任务」——否则跳过去看到的是旧的完成状态。
  Future<void> onAppResumed() async {
    if (!_started) return;

    final completed = await _bridge.takeCompletedTaskIds();
    if (completed.isNotEmpty) {
      for (final id in completed) {
        // 非重复任务在这里会被直接跳过，只剩「通知 drift」这一件事要做。
        await _repository.spawnNextAfterCompletion(id);
      }
      // 原生是另一个数据库连接，drift 不会自己知道。补一条表变更通知：
      // 首页列表、回收站、自动备份、自动同步都会据此重算。
      _db.markTablesUpdated([_db.tasks]);
    }

    final taskId = await _bridge.takeLaunchTaskId();
    if (taskId != null) {
      await _openTask(taskId);
    }

    // 用户可能刚在桌面勾了几条，回到 App 时桌面还停在上一次的画面。
    unawaited(_bridge.refresh());
  }

  /// 跳到某条任务所在的日期。
  ///
  /// 只做「导航」而不是直接弹编辑面板：小组件可能停在很久以前的逾期条目上，
  /// 先把用户带到那一天的列表，比强行打开一个弹层更不容易出错。
  Future<void> _openTask(String taskId) async {
    final task = await (_db.select(_db.tasks)
          ..where((t) => t.id.equals(taskId) & t.deleted.equals(false)))
        .getSingleOrNull();
    if (task == null) return;
    _openDay(task.dueAt ?? DateTime.now());
  }

  void dispose() {
    _updates?.cancel();
    _updates = null;
    _timer?.cancel();
    _timer = null;
  }
}

/// 全局唯一的桌面小组件协调者。
///
/// 依赖 `databaseProvider` / `activeSpaceProvider`：切空间时整个 provider
/// 重建（旧库关掉、旧监听取消），新实例会把新库名同步给原生。
final homeWidgetProvider = Provider<HomeWidgetController>((ref) {
  final space = ref.watch(activeSpaceProvider);
  final controller = HomeWidgetController(
    db: ref.watch(databaseProvider),
    space: space,
    repository: ref.watch(taskRepositoryProvider),
    openDay: (day) {
      ref.read(homeTabProvider.notifier).state = 0;
      ref.read(todayProvider.notifier).state = startOfDay(DateTime.now());
      ref.read(selectedDateProvider.notifier).state = startOfDay(day);
    },
  );
  controller.start();
  ref.onDispose(controller.dispose);
  return controller;
});
