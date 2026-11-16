import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/focus_repository.dart';
import '../tasks/task_providers.dart';
import 'pomodoro_controller.dart';

final focusRepositoryProvider = Provider<FocusRepository>(
  (ref) => FocusRepository(ref.watch(databaseProvider)),
);

/// 番茄钟控制器：页面销毁后仍应继续走，所以挂在全局 Provider 上。
final pomodoroProvider =
    StateNotifierProvider<PomodoroController, PomodoroViewState>((ref) {
  return PomodoroController(ref.watch(focusRepositoryProvider));
});

/// 今日专注汇总，随数据库变化自动刷新。
final todayFocusStatsProvider = StreamProvider<FocusStats>((ref) {
  final repository = ref.watch(focusRepositoryProvider);
  return repository.watchDay(ref.watch(todayProvider));
});
