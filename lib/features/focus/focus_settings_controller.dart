import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme_controller.dart';
import 'pomodoro_engine.dart';

/// 用户选定的番茄钟时长（专注 5–120 分钟），存本地，重启后还在。
final focusPresetProvider =
    StateNotifierProvider<FocusPresetController, PomodoroPreset>((ref) {
  return FocusPresetController(ref.watch(sharedPreferencesProvider));
});

class FocusPresetController extends StateNotifier<PomodoroPreset> {
  FocusPresetController(this._prefs) : super(_read(_prefs));

  final SharedPreferences _prefs;

  static const _focusKey = 'pomodoro_focus_minutes';
  static const _breakKey = 'pomodoro_break_minutes';

  /// 存的是分钟数的整数，读的时候重新夹一遍范围 —— 万一旧版本的脏数据
  /// 或手工改过的偏好文件里存了 1000，进界面时也不能炸。
  static PomodoroPreset _read(SharedPreferences prefs) {
    final focus = prefs.getInt(_focusKey);
    if (focus == null) return PomodoroPreset.fallback;

    final clamped = PomodoroPreset.clampFocusMinutes(focus);
    final hintedBreak = prefs.getInt(_breakKey);
    return hintedBreak == null || hintedBreak <= 0
        ? PomodoroPreset().copyWithFocusMinutes(clamped)
        : PomodoroPreset(
            focusMinutes: clamped,
            breakMinutes: hintedBreak,
          );
  }

  /// 拖动滑块途中高频调用：只更新内存里的值，界面立刻跟着变。
  void preview(int focusMinutes) {
    final next = state.copyWithFocusMinutes(focusMinutes);
    if (next == state) return;
    state = next;
  }

  /// 松手 / 点快捷预设时落盘。
  Future<void> persist() async {
    await _prefs.setInt(_focusKey, state.focusMinutes);
    await _prefs.setInt(_breakKey, state.breakMinutes);
  }

  /// 一次设定好（快捷预设用；拖动滑块不用它，避免每帧写一次磁盘）。
  Future<void> select(PomodoroPreset preset) async {
    if (preset == state) return;
    state = preset;
    await persist();
  }

  Future<void> reset() => select(PomodoroPreset.fallback);
}
