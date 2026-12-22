import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme_controller.dart';
import '../../data/focus_repository.dart';
import '../tasks/task_providers.dart';
import 'focus_settings_controller.dart';
import 'pomodoro_controller.dart';
import 'pomodoro_session_store.dart';

final focusRepositoryProvider = Provider<FocusRepository>(
  (ref) => FocusRepository(ref.watch(databaseProvider)),
);

/// 番茄钟控制器：页面销毁后仍应继续走，所以挂在全局 Provider 上。
///
/// 时长由 [focusPresetProvider] 决定；用户改时长时先交给引擎判断
/// 能不能在保持进度的前提下生效，再把引擎实际采用的时长同步回设置里
/// （比如计时途中被锁定时，持久化的值要回滚到真实生效的那一份）。
final pomodoroProvider =
    StateNotifierProvider<PomodoroController, PomodoroViewState>((ref) {
  final preset = ref.watch(focusPresetProvider);
  final controller = PomodoroController(
    ref.watch(focusRepositoryProvider),
    preset: preset,
    sessionStore: PomodoroSessionStore(ref.watch(sharedPreferencesProvider)),
  );
  // 恢复出来的会话若和当前设置不一致，以用户最新设定为准对齐一次。
  if (controller.preset != preset) {
    controller.applyPreset(preset);
  }
  ref.listen(
    focusPresetProvider,
    (previous, next) => controller.applyPreset(next),
  );
  return controller;
});

/// 今日专注汇总，随数据库变化自动刷新。
final todayFocusStatsProvider = StreamProvider<FocusStats>((ref) {
  final repository = ref.watch(focusRepositoryProvider);
  return repository.watchDay(ref.watch(todayProvider));
});
