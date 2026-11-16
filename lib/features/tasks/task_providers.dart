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

/// 「今天」的 00:00。由 HomeShell 在跨零点时刷新，避免应用挂着过夜后
/// 列表还停留在昨天的数据上。
final todayProvider = StateProvider<DateTime>(
  (ref) => startOfDay(DateTime.now()),
);

/// 相对今天偏移 [offset] 天的任务流：0 是今天，1 是明天。
final dayTasksProvider = StreamProvider.family<List<Task>, int>((ref, offset) {
  final today = ref.watch(todayProvider);
  final repo = ref.watch(taskRepositoryProvider);
  return repo.watchDay(addDays(today, offset));
});

/// 全部任务（含收件箱）。
final allTasksProvider = StreamProvider<List<Task>>((ref) {
  final repo = ref.watch(taskRepositoryProvider);
  return repo.watchAll();
});
