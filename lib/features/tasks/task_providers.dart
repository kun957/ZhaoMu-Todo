import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../data/database.dart';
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
