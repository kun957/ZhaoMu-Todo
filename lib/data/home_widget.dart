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
///    * 点「打开详情」时，由首页打开具体任务。
///
/// 另外还同步「排序方式」：它全局只有一份（见 `core/task_sort.dart`），
/// App 里改了推给原生，在桌面上点了排序按钮则由 App 采纳 —— 两边的顺序
/// 始终一致，不会出现「桌面按紧急、列表按时间」。
///
/// 原生写入是**另一个连接**写的库，drift 感知不到这笔改动。所以处理完回执后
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
import '../core/task_sort.dart';
import '../features/tasks/task_providers.dart';
import 'database.dart';
import 'space.dart';
import 'task_repository.dart';
import 'widget_appearance.dart';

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

  /// 告诉原生「列表按哪种方式排」，传的是 [TaskSortMode.name]。
  ///
  /// 原生自己按这个值拼 SQL 的 ORDER BY，所以改完要让桌面重画一次。
  Future<void> setSortMode(String mode) async {
    if (mode.isEmpty) return;
    await _call<bool>('setSortMode', <String, Object?>{'mode': mode});
  }

  /// 告诉原生「是否按标签分组」，传的是 [TaskGrouping.name]（`none` / `tag`）。
  Future<void> setGroupMode(String mode) async {
    if (mode.isEmpty) return;
    await _call<bool>('setGroupMode', <String, Object?>{'mode': mode});
  }

  /// 告诉原生标签分组的显示顺序（已按用户手动拖动排好）。
  Future<void> setTagOrder(List<String> order) async {
    await _call<bool>('setTagOrder', <String, Object?>{'order': order});
  }

  /// 在桌面上点了排序按钮之后，取回那边选好的排序方式；没有就返回 null。
  ///
  /// 取一次就清空（原生那边同样先取后清），所以调用方拿到值就该用掉它。
  Future<TaskSortMode?> takeSortMode() async {
    final raw = await _call<String>('takeSortMode');
    if (raw == null || raw.isEmpty) return null;
    for (final mode in TaskSortMode.values) {
      if (mode.name == raw) return mode;
    }
    // 认不出来（以后删掉了一种排序）就当没这回事，别把 App 的排序改成默认值。
    return null;
  }

  /// 让桌面上的所有小组件立即重画一次。
  Future<void> refresh() async {
    await _call<bool>('refreshWidgets');
  }

  /// 读取小组件外观设置；平台不支持或原生没实现时给默认值。
  Future<WidgetAppearance> loadAppearance() async {
    final raw = await _call<Map<Object?, Object?>>('getWidgetAppearance');
    return WidgetAppearance.fromMap(raw);
  }

  /// 写入外观设置。返回 true 表示真的变了 —— 原生那边已经顺手重画了桌面。
  ///
  /// 注意这里不 await 之后又调 [refresh]：原生写完会自己刷新一次，
  /// 再发一条只是让桌面白重画。
  Future<bool> saveAppearance(WidgetAppearance appearance) async =>
      await _call<bool>('setWidgetAppearance', appearance.toMap()) ?? false;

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

  /// 这次进 App 是不是因为点了卡片上的齿轮（要打开外观设置页）。取一次就清空。
  Future<bool> takeLaunchSettings() async =>
      await _call<bool>('takeLaunchSettings') ?? false;

  /// 桌面新增、编辑、撤销都要刷新界面。只有完成操作需要补生成重复任务。
  Future<({bool changed, List<String> completed})> takeChanges(
    String database,
  ) async {
    final raw = await _call<Map<Object?, Object?>>(
      'takeWidgetChanges',
      <String, Object?>{'name': database},
    );
    final ids = raw?['completed'];
    return (
      changed: raw?['changed'] == true,
      completed: ids is List ? ids.whereType<String>().toList() : <String>[],
    );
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
    TaskSortMode sortMode = TaskSortMode.custom,
    void Function(TaskSortMode mode)? applySortMode,
    TaskGrouping grouping = TaskGrouping.none,
    List<String> tagOrder = const <String>[],
    HomeWidgetBridge bridge = const HomeWidgetBridge(),
    this.debounce = const Duration(milliseconds: 600),
    bool? enabled,
  })  : _db = db,
        _space = space,
        _repository = repository,
        _openDay = openDay,
        _sortMode = sortMode,
        _applySortMode = applySortMode,
        _grouping = grouping,
        _tagOrder = List<String>.from(tagOrder),
        _bridge = bridge,
        _enabled = enabled ?? HomeWidgetBridge.supported;

  final AppDatabase _db;
  final Space _space;
  final TaskRepository _repository;
  final void Function(DateTime day) _openDay;
  final HomeWidgetBridge _bridge;

  /// 桌面上点了排序按钮时，把那边选的排序方式交回 App（写偏好 + 改列表顺序）。
  final void Function(TaskSortMode mode)? _applySortMode;

  /// 是否真的去操作桌面小组件。默认跟平台走；测试里可以显式打开。
  final bool _enabled;

  /// 写入很密集（拖动排序、批量移动、同步拉取）时，合并成一次刷新。
  final Duration debounce;

  StreamSubscription<Set<TableUpdate>>? _updates;
  Timer? _timer;
  bool _started = false;

  /// 小组件当前使用的排序方式，和 App 列表是同一份设置。
  TaskSortMode _sortMode;

  /// 上一次真正推给原生的值。相同的值不用再推 —— 那只会让桌面白重画一次。
  String? _pushedSortMode;

  /// 小组件是否按标签分组，以及分组显示顺序；都和 App 列表共用。
  TaskGrouping _grouping;
  List<String> _tagOrder;
  String? _pushedGrouping;
  List<String>? _pushedTagOrder;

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

  /// 把当前库名、排序、分组方式和分组顺序同步给原生，并立刻重画一次
  /// （切空间后桌面要换数据）。
  Future<void> _syncDatabase() async {
    await _bridge.setDatabase(_space.dbName);
    await _pushSortMode();
    await _pushGroupMode();
    await _pushTagOrder();
    await _bridge.refresh();
  }

  /// 排序方式变了（App 里点了排序，或桌面选了另一种）：告诉原生并重排。
  ///
  /// 顺序由原生拼 SQL 决定，所以只推值不重画是不够的，必须紧跟一次刷新。
  Future<void> updateSortMode(TaskSortMode mode) async {
    _sortMode = mode;
    if (!await _pushSortMode()) return;
    await _bridge.refresh();
  }

  /// 推给原生；返回 true 表示这次真的推了一个新值。
  Future<bool> _pushSortMode() async {
    final name = _sortMode.name;
    if (_pushedSortMode == name) return false;
    _pushedSortMode = name;
    await _bridge.setSortMode(name);
    return true;
  }

  /// 分组方式变了（App 里点了「按标签分组」开关）：推给原生并重画。
  Future<void> updateGrouping(TaskGrouping grouping) async {
    _grouping = grouping;
    if (!await _pushGroupMode()) return;
    await _bridge.refresh();
  }

  Future<bool> _pushGroupMode() async {
    final name = _grouping.name;
    if (_pushedGrouping == name) return false;
    _pushedGrouping = name;
    await _bridge.setGroupMode(name);
    return true;
  }

  /// 用户拖动了分组顺序（或标签改名 / 删除导致顺序变化）：推给原生并重画。
  Future<void> updateTagOrder(List<String> order) async {
    _tagOrder = List<String>.from(order);
    if (!await _pushTagOrder()) return;
    await _bridge.refresh();
  }

  static bool _sameOrder(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<bool> _pushTagOrder() async {
    final previous = _pushedTagOrder;
    if (previous != null && _sameOrder(previous, _tagOrder)) return false;
    _pushedTagOrder = List<String>.from(_tagOrder);
    await _bridge.setTagOrder(_tagOrder);
    return true;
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
  /// 再采纳桌面上选的排序方式，最后才处理「点击的是哪条任务」——否则跳过去
  /// 看到的是旧的完成状态。
  ///
  /// [openWidgetSettings] 对应卡片右上角的齿轮：用户在桌面上想调外观，
  /// 单靠原生做不出 Flutter 那套设置页，只能回到 App 再推过去。它和
  /// 「点某条任务」互斥 —— 齿轮的 Intent 不带任务 id，这里只做保险。
  Future<void> onAppResumed({
    void Function(Task)? openDetails,
    void Function()? openWidgetSettings,
  }) async {
    if (!_started) return;

    final changes = await _bridge.takeChanges(_space.dbName);
    if (!_started) return;
    if (changes.changed || changes.completed.isNotEmpty) {
      for (final id in changes.completed) {
        // 非重复任务在这里会被直接跳过，只剩「通知 drift」这一件事要做。
        await _repository.spawnNextAfterCompletion(id);
      }
      // 原生是另一个数据库连接，drift 不会自己知道。补一条表变更通知：
      // 首页列表、回收站、自动备份、自动同步都会据此重算。
      _db.markTablesUpdated([_db.tasks, _db.attachments, _db.attachmentUploads]);
    }

    // 桌面上点过排序按钮的话，把那边选的排序方式也切到 App 里。
    // 两处顺序必须一致，否则用户会以为桌面和列表看到的是两份数据。
    final widgetSort = await _bridge.takeSortMode();
    if (widgetSort != null) {
      _applySortMode?.call(widgetSort);
      await updateSortMode(widgetSort);
    }

    final wantsSettings = await _bridge.takeLaunchSettings();
    if (!_started) return;
    if (wantsSettings) {
      openWidgetSettings?.call();
    } else {
      final taskId = await _bridge.takeLaunchTaskId();
      if (taskId != null && _started) {
        await _openTask(taskId, openDetails);
      }
    }

    // 用户可能刚在桌面勾了几条，回到 App 时桌面还停在上一次的画面。
    unawaited(_bridge.refresh());
  }

  /// 打开前重读当前空间，不用卡片缓存的旧标题、日期或已删除的任务。
  Future<void> _openTask(String taskId, void Function(Task)? openDetails) async {
    final task = await (_db.select(_db.tasks)
          ..where((t) => t.id.equals(taskId) & t.deleted.equals(false)))
        .getSingleOrNull();
    if (task == null || !_started) return;
    _openDay(task.dueAt ?? DateTime.now());
    openDetails?.call(task);
  }

  void dispose() {
    _started = false;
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
    // 排序方式全局一份：启动时连同库名一起推给原生，保证桌面和列表同一套顺序。
    sortMode: ref.read(taskSortProvider),
    // 分组方式与分组顺序同样和 App 列表共用。
    grouping: ref.read(taskGroupingProvider),
    tagOrder: ref.read(effectiveTagOrderProvider),
    // 在桌面上换了排序：写回偏好（三个列表页立刻跟着变），
    // 偏好一变下面的 listen 再把新值推回原生 —— 两边永远同步在同一个值上。
    applySortMode: (mode) => ref.read(taskSortProvider.notifier).select(mode),
    openDay: (day) {
      ref.read(homeTabProvider.notifier).state = 0;
      ref.read(todayProvider.notifier).state = startOfDay(DateTime.now());
      ref.read(selectedDateProvider.notifier).state = startOfDay(day);
    },
  );
  // 用 listen 而不是 watch：watch 会让整个 controller 跟着排序一起重建，
  // 白白断掉数据库监听和防抖计时器。
  ref.listen<TaskSortMode>(taskSortProvider, (previous, next) {
    unawaited(controller.updateSortMode(next));
  });
  ref.listen<TaskGrouping>(taskGroupingProvider, (previous, next) {
    unawaited(controller.updateGrouping(next));
  });
  ref.listen<List<String>>(effectiveTagOrderProvider, (previous, next) {
    unawaited(controller.updateTagOrder(next));
  });
  controller.start();
  ref.onDispose(controller.dispose);
  return controller;
});
