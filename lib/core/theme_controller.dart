import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'theme_presets.dart';

/// 在 main() 里预先加载并 override，避免同步读取时的空窗。
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) =>
      throw UnimplementedError('sharedPreferencesProvider 必须在 main 里 override'),
);

/// 当前选中的配色。选 [AppThemeSeed.auto] 时 Android 12+ 跟随壁纸取色。
final themeSeedProvider =
    StateNotifierProvider<ThemeSeedController, AppThemeSeed>((ref) {
  return ThemeSeedController(ref.watch(sharedPreferencesProvider));
});

/// 当前生效的配色预设（auto 时回落到墨绿，作为动态色的兜底）。
final activePresetProvider = Provider<ThemePreset>((ref) {
  final seed = ref.watch(themeSeedProvider);
  return ThemePreset.of(seed);
});

class ThemeSeedController extends StateNotifier<AppThemeSeed> {
  ThemeSeedController(this._prefs) : super(_read(_prefs));

  final SharedPreferences _prefs;
  static const _key = 'theme_seed';

  static AppThemeSeed _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    return AppThemeSeed.values.firstWhere(
      (seed) => seed.name == raw,
      orElse: () => AppThemeSeed.green,
    );
  }

  Future<void> select(AppThemeSeed seed) async {
    state = seed;
    await _prefs.setString(_key, seed.name);
  }
}

/// 深浅模式：跟随系统 / 一直浅色 / 一直深色。
///
/// 默认跟随系统，和以前一样；设成固定浅色或深色的人多半是嫌系统切换时
/// 界面跟着跳（夜里看任务突然变全黑），所以这一项必须能钉死。
final themeModeProvider =
    StateNotifierProvider<ThemeModeController, ThemeMode>((ref) {
  return ThemeModeController(ref.watch(sharedPreferencesProvider));
});

class ThemeModeController extends StateNotifier<ThemeMode> {
  ThemeModeController(this._prefs) : super(_read(_prefs));

  final SharedPreferences _prefs;
  static const _key = 'theme_mode';

  static ThemeMode _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    return ThemeMode.values.firstWhere(
      (mode) => mode.name == raw,
      orElse: () => ThemeMode.system,
    );
  }

  Future<void> select(ThemeMode mode) async {
    state = mode;
    await _prefs.setString(_key, mode.name);
  }
}
