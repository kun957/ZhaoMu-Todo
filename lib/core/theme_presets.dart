import 'package:material_ui/material_ui.dart';

/// 可选的配色方案。
///
/// 三套手调色：墨绿（默认）、雾蓝、陶土。
/// 外加一个 [auto] —— Android 12+ 跟随壁纸取色（Material You）。
enum AppThemeSeed { auto, green, blue, clay }

/// 一套配色的具体数值。
///
/// 不用 `ColorScheme.fromSeed` 一把梭，是因为自动生成的色板偏「平」：
/// 主色不够沉、容器色偏灰。这里只覆盖几个关键角色，其余交给 M3 算法兜底，
/// 既能保证对比度合规，又能让每套配色有自己的气质。
class ThemePreset {
  const ThemePreset({
    required this.seed,
    required this.label,
    required this.light,
    required this.dark,
  });

  final AppThemeSeed seed;
  final String label;
  final ThemeTone light;
  final ThemeTone dark;

  ThemeTone toneFor(Brightness brightness) =>
      brightness == Brightness.light ? light : dark;

  /// 选择器上显示的小色块。
  Color previewColor(Brightness brightness) => toneFor(brightness).primary;

  static const green = ThemePreset(
    seed: AppThemeSeed.green,
    label: '墨绿',
    light: ThemeTone(
      primary: Color(0xFF1F6F5C),
      primaryContainer: Color(0xFFB7E6D4),
      onPrimaryContainer: Color(0xFF00201A),
      surface: Color(0xFFFCFEFC),
      surfaceHighest: Color(0xFFE6ECE8),
      background: Color(0xFFF4F7F5),
    ),
    dark: ThemeTone(
      primary: Color(0xFF8FD5BE),
      primaryContainer: Color(0xFF00513F),
      onPrimaryContainer: Color(0xFFB7E6D4),
      surface: Color(0xFF111614),
      surfaceHighest: Color(0xFF3C4642),
      background: Color(0xFF0C100E),
    ),
  );

  static const blue = ThemePreset(
    seed: AppThemeSeed.blue,
    label: '雾蓝',
    light: ThemeTone(
      primary: Color(0xFF2C5A85),
      primaryContainer: Color(0xFFCFE4FA),
      onPrimaryContainer: Color(0xFF001D33),
      surface: Color(0xFFFCFDFF),
      surfaceHighest: Color(0xFFE4E9F0),
      background: Color(0xFFF4F6F9),
    ),
    dark: ThemeTone(
      primary: Color(0xFF9FCAF0),
      primaryContainer: Color(0xFF113F62),
      onPrimaryContainer: Color(0xFFCFE4FA),
      surface: Color(0xFF12161A),
      surfaceHighest: Color(0xFF3A424B),
      background: Color(0xFF0D1115),
    ),
  );

  static const clay = ThemePreset(
    seed: AppThemeSeed.clay,
    label: '陶土',
    light: ThemeTone(
      primary: Color(0xFFA34E37),
      primaryContainer: Color(0xFFFFDBCF),
      onPrimaryContainer: Color(0xFF3A0B00),
      surface: Color(0xFFFFFCFA),
      surfaceHighest: Color(0xFFEFE5DE),
      background: Color(0xFFFAF6F3),
    ),
    dark: ThemeTone(
      primary: Color(0xFFFFB59E),
      primaryContainer: Color(0xFF7C3320),
      onPrimaryContainer: Color(0xFFFFDBCF),
      surface: Color(0xFF171210),
      surfaceHighest: Color(0xFF4A403B),
      background: Color(0xFF120E0C),
    ),
  );

  static const List<ThemePreset> values = [green, blue, clay];

  static ThemePreset of(AppThemeSeed seed) {
    switch (seed) {
      case AppThemeSeed.blue:
        return blue;
      case AppThemeSeed.clay:
        return clay;
      case AppThemeSeed.green:
      case AppThemeSeed.auto:
        return green;
    }
  }

  /// 用这套配色生成一个完整的 [ColorScheme]。
  ColorScheme toScheme(Brightness brightness) {
    final tone = toneFor(brightness);
    final base = ColorScheme.fromSeed(
      seedColor: tone.primary,
      brightness: brightness,
    );
    return base.copyWith(
      primary: tone.primary,
      onPrimary: brightness == Brightness.light
          ? Colors.white
          : const Color(0xFF00382C),
      primaryContainer: tone.primaryContainer,
      onPrimaryContainer: tone.onPrimaryContainer,
      surface: tone.surface,
      surfaceContainerHighest: tone.surfaceHighest,
    );
  }

  Color backgroundFor(Brightness brightness) => toneFor(brightness).background;
}

class ThemeTone {
  const ThemeTone({
    required this.primary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.surface,
    required this.surfaceHighest,
    required this.background,
  });

  final Color primary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color surface;
  final Color surfaceHighest;
  final Color background;
}
