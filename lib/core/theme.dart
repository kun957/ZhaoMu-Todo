import 'package:material_ui/material_ui.dart';

/// 品牌主色：低饱和的青绿（马尔斯绿一路），长时间注视不刺眼。
const Color kBrandGreen = Color(0xFF2E8B75);

/// 三档优先级对应的颜色，0 低 / 1 中 / 2 高。
Color priorityColor(int priority) {
  switch (priority) {
    case 2:
      return const Color(0xFFD9534F);
    case 1:
      return const Color(0xFFE0A03A);
    default:
      return const Color(0xFF8A9A94);
  }
}

class AppTheme {
  const AppTheme._();

  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: kBrandGreen,
      brightness: brightness,
    );
    final isLight = brightness == Brightness.light;

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          isLight ? const Color(0xFFF6F8F7) : const Color(0xFF121614),
      splashFactory: InkSparkle.splashFactory,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        isDense: true,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.4),
        ),
      ),
      dividerTheme: const DividerThemeData(space: 1, thickness: 1),
    );
  }
}
