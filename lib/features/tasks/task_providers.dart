import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bulk_move.dart';
import '../../core/day.dart';
import '../../data/backup_service.dart';
import '../../data/database.dart';
import '../../data/note_attachments.dart';
import '../../data/public_backup_exporter.dart';
import '../../data/task_repository.dart';

/// 全局唯一的数据库实例，随应用生命周期关闭。
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final taskRepositoryProvider = Provider<TaskRepository>(
  (ref) => TaskRepository(ref.watch(databaseProvider)),
);

/// 备份写入/读取的公共目录（Android 的「文档/朝暮Todo」等，卸载不会删）。
final publicBackupExporterProvider = Provider<PublicBackupExporter>(
  (ref) => const PublicBackupExporter(),
);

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
final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(
    ref.watch(databaseProvider),
    publicExporter: ref.watch(publicBackupExporterProvider),
  ),
);

/// 「今天」的 00:00。由 HomeShell 在跨零点时刷新。
final todayProvider = StateProvider<DateTime>(
  (ref) => startOfDay(DateTime.now()),
);

/// 首页当前选中的日期。日期条、日历页都改它。
final selectedDateProvider = StateProvider<DateTime>(
  (ref) => ref.read(todayProvider),
);

/// 底部导航当前的下标。日历页点某天要跳回首页，所以状态放到全局。
final homeTabProvider = StateProvider<int>((ref) => 0);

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

/// 笔记图片目录（应用私有目录下的 `attachments/`）。
///
/// 全局只创建一次，渲染器和插入图片都从这里拿路径。
final attachmentsDirProvider = FutureProvider<Directory>(
  (ref) => NoteAttachments.root(),
);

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
