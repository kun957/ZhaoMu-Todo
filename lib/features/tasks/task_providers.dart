import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bulk_move.dart';
import '../../core/day.dart';
import '../../core/task_sort.dart';
import '../../core/theme_controller.dart';
import '../../features/focus/pomodoro_session_store.dart';
import '../../data/backup_service.dart';
import '../../data/database.dart';
import '../../data/note_attachments.dart';
import '../../data/public_backup_exporter.dart';
import '../../data/space.dart';
import '../../data/space_store.dart';
import '../../data/task_repository.dart';

/// 当前空间：本机，或某个登录账号的独立空间。
///
/// 登录 / 退出 / 手动切换都会改它，而 [databaseProvider] 等所有依赖数据库的
/// provider 都 watch 它，所以换空间会自动重建整条数据链（旧的库被关掉、
/// 新的库被打开），页面不需要感知细节。
final activeSpaceProvider =
    StateNotifierProvider<ActiveSpaceController, Space>((ref) {
  final store = SpaceStore(ref.watch(sharedPreferencesProvider));
  return ActiveSpaceController(store, store.loadActive());
});

class ActiveSpaceController extends StateNotifier<Space> {
  ActiveSpaceController(this._store, Space initial) : super(initial);

  final SpaceStore _store;

  /// 切到另一个空间：先落盘再改状态，保证下次启动记住。
  Future<void> switchTo(Space space) async {
    if (state.id == space.id) return;
    await _store.saveActive(space);
    if (mounted) state = space;
  }

  /// 回到本机空间（退出登录时用）。
  Future<void> switchToLocal() async {
    final local = _store.loadAll().firstWhere(
          (space) => space.isLocal,
          orElse: SpaceStore.defaultLocal,
        );
    await switchTo(local);
  }
}

/// 当前空间的数据库实例，随应用生命周期关闭。
final databaseProvider = Provider<AppDatabase>((ref) {
  final space = ref.watch(activeSpaceProvider);
  final db = AppDatabase(name: space.dbName);
  ref.onDispose(db.close);
  return db;
});

final taskRepositoryProvider = Provider<TaskRepository>(
  (ref) => TaskRepository(ref.watch(databaseProvider)),
);

/// 备份写入/读取的公共目录（Android 的「文档/朝暮Todo」等，卸载不会删）。
///
/// 带上当前空间的子目录：每个空间的备份各写各的文件夹，不会互相覆盖。
final publicBackupExporterProvider = Provider<PublicBackupExporter>((ref) {
  final space = ref.watch(activeSpaceProvider);
  return PublicBackupExporter(
    subdir: space.backupSubdir,
    // 本机空间要能读回老版本写在根目录的备份；账号空间不回退，
    // 免得把别人的备份当成自己的数据恢复进来。
    fallbackToRoot: space.isLocal,
  );
});

/// 是否已经拿到备份目录的 SAF 授权。
///
/// 首页顶部的提醒条读它：未授权时一直显示「去授权」，授权成功后
/// `ref.invalidate(folderAccessProvider)` 就会立刻消失。
///
/// 注意 Android 的持久目录授权在**卸载时会被系统清掉**，所以重装后
/// 这里必然是 false —— 这是系统安全模型，App 自己无法恢复。
final folderAccessProvider = FutureProvider<bool>(
  (ref) => ref.watch(publicBackupExporterProvider).hasFolderAccess(),
);

/// 备份 / 恢复。导入后数据库是同一个连接，drift 的 stream 会自动把新数据推给界面。
final backupServiceProvider = Provider<BackupService>((ref) {
  final space = ref.watch(activeSpaceProvider);
  return BackupService(
    ref.watch(databaseProvider),
    publicExporter: ref.watch(publicBackupExporterProvider),
    // 备份文件里记下「这是哪个空间的数据」，导入时才能提示跨空间。
    spaceId: space.id,
    spaceLabel: space.label,
    // 图片也按空间分目录：本机用老位置，账号用 spaces/<id>。
    attachmentsDirectory: () =>
        NoteAttachments.root(subdir: space.attachmentsSubdir),
  );
});

/// 「今天」的 00:00。由 HomeShell 在跨零点时刷新。
final todayProvider = StateProvider<DateTime>(
  (ref) => startOfDay(DateTime.now()),
);

/// 首页当前选中的日期。日期条、日历页都改它。
final selectedDateProvider = StateProvider<DateTime>(
  (ref) => ref.read(todayProvider),
);

/// 「专注」在 HomeShell 底部导航里的下标（对应 IndexedStack 的第 3 页）。
const int kFocusTabIndex = 2;

/// 底部导航当前的下标。日历页点某天要跳回首页，所以状态放到全局。
///
/// 冷启动时若上一次番茄专注还没结束，直接落在专注页，第一眼就延续那一轮
/// 倒计时 UI，而不是停在首页还要再点一次；已结束 / 已放弃则照常回首页。
final homeTabProvider = StateProvider<int>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return PomodoroSessionStore(prefs).hasUnfinishedSession(DateTime.now())
      ? kFocusTabIndex
      : 0;
});

/// 首页当前显示的月份（日历页用）。
final visibleMonthProvider = StateProvider<DateTime>(
  (ref) => startOfMonth(ref.read(todayProvider)),
);

/// 某一天的任务流。
final dayTasksProvider = StreamProvider.family<List<Task>, DateTime>(
  (ref, day) => ref.watch(taskRepositoryProvider).watchDay(day),
);

/// 单条任务流。
///
/// 笔记页读它拿最新的标题；弹层里的「笔记」入口读它拿最新的笔记摘要，
/// 这样在笔记页里存完内容，退回来弹层上的「N 张图」就已经是新的了。
final taskByIdProvider = StreamProvider.family<Task?, String>(
  (ref, id) => ref.watch(taskRepositoryProvider).watchById(id),
);

/// 笔记图片目录（应用私有目录下的 `attachments/`，按空间分）。
///
/// 每个空间只创建一次，渲染器和插入图片都从这里拿路径。
final attachmentsDirProvider = FutureProvider<Directory>((ref) {
  final space = ref.watch(activeSpaceProvider);
  return NoteAttachments.root(subdir: space.attachmentsSubdir);
});

/// 批量移动面板里「选中的若干天」对应的任务流。
///
/// key 是 [DaySelection]（值对象），点选日期不会重复订阅；
/// autoDispose 让面板关掉后这些临时查询自动回收。
final daysTasksProvider = StreamProvider.autoDispose
    .family<List<Task>, DaySelection>((ref, selection) {
  return ref.watch(taskRepositoryProvider).watchOnDays(selection.days);
});

/// 某个月的任务流，日历页按天分组渲染。
final monthTasksProvider = StreamProvider.family<List<Task>, DateTime>(
  (ref, month) => ref.watch(taskRepositoryProvider).watchMonth(month),
);

/// 没有安排日期的任务（收件箱）。
final inboxTasksProvider = StreamProvider<List<Task>>(
  (ref) => ref.watch(taskRepositoryProvider).watchInbox(),
);

/// 所有未完成的任务，供「全部待办」页按日期分组展示。
final openTasksProvider = StreamProvider<List<Task>>(
  (ref) => ref.watch(taskRepositoryProvider).watchOpen(),
);

/// 所有标签，按首次使用时间排；标签分组和标签选择器共用。
final tagOrderProvider = StreamProvider<List<String>>(
  (ref) => ref.watch(taskRepositoryProvider).watchTagOrder(),
);

/// 实际显示的分组顺序：用户手动拖出来的顺序优先，新标签接在后面。
final effectiveTagOrderProvider = Provider<List<String>>((ref) {
  final derived = ref.watch(tagOrderProvider).valueOrNull ?? const <String>[];
  final manual = ref.watch(taskTagOrderProvider);
  return mergeTagOrder(derived, manual);
});

/// 回收站里的任务（已软删除，最近删的在前）。
///
/// 设置页的入口副标题和回收站页共用它：在任何页面删掉任务，
/// 这里都会立刻推一版新的，不用手动刷新。
final trashTasksProvider = StreamProvider<List<Task>>(
  (ref) => ref.watch(taskRepositoryProvider).watchTrash(),
);

/// 今天之前还没完成的待办（昨天遗留 + 更早的逾期）。
///
/// 首页每天第一眼的「要不要移到今天」读它；跨过零点时 [todayProvider] 一变，
/// 这条流会跟着重新订阅，刚变成「昨天」的那天才算进来。
final overdueTasksProvider = StreamProvider<List<Task>>((ref) {
  final today = ref.watch(todayProvider);
  return ref.watch(taskRepositoryProvider).watchOverdueBefore(today);
});
