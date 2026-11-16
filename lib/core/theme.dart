import 'package:material_ui/material_ui.dart';

/// 品牌主色：低饱和的青绿（马尔斯绿一路），长时间注视不刺眼。
const Color kBrandGreen = Color(0xFF2E8B75);

/// 卡片圆角。
const double kRadius = 14;

/// 胶囊形：底部快捷输入、按钮这类「强调输入」的元素用。
const double kPillRadius = 28;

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

/// 全局主题，按 Material 3（含 Dynamic Color）的规范搭。
///
/// 几条落到实处的规则：
/// * Android 12+ 用壁纸取色（[dynamicScheme]），其他平台回落到品牌绿；
/// * 背景浅灰、卡片纯白，靠**色差**分层，不用投影；
/// * 字号拉开三级（标题 30 / 正文 16 / 次要 11–12），行高 1.45；
/// * 圆角分两档：卡片 14、输入类 28，不随手写 10/12/16 混用。
class AppTheme {
  const AppTheme._();

  static ThemeData light([ColorScheme? dynamicScheme]) =>
      _build(Brightness.light, dynamicScheme);

  static ThemeData dark([ColorScheme? dynamicScheme]) =>
      _build(Brightness.dark, dynamicScheme);

  static ThemeData _build(Brightness brightness, ColorScheme? dynamicScheme) {
    final isLight = brightness == Brightness.light;
    final base = dynamicScheme ??
        ColorScheme.fromSeed(seedColor: kBrandGreen, brightness: brightness);
    // 只保留动态色的语义色（primary/secondary/tertiary），
    // 表面色固定成中性白/深灰，保证内容区永远是干净的画布。
    final scheme = base.copyWith(
      surface: isLight ? Colors.white : const Color(0xFF1A1F1D),
      surfaceContainerHighest:
          isLight ? const Color(0xFFEFF3F1) : const Color(0xFF262C2A),
    );

    final fieldRadius = BorderRadius.circular(16);

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          isLight ? const Color(0xFFF5F7F6) : const Color(0xFF121614),
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,

      textTheme: Typography.material2021()
          .black
          .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)
          .copyWith(
            displaySmall: TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.2,
              color: scheme.onSurface,
            ),
            headlineMedium: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.8,
              color: scheme.onSurface,
            ),
            headlineSmall: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.3,
              color: scheme.onSurface,
            ),
            titleMedium: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
              color: scheme.onSurface,
            ),
            bodyLarge: TextStyle(
              fontSize: 16,
              height: 1.45,
              color: scheme.onSurface,
            ),
            bodyMedium: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: scheme.onSurface,
            ),
            bodySmall: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: scheme.onSurfaceVariant,
            ),
            labelSmall: TextStyle(
              fontSize: 11,
              letterSpacing: 0.2,
              color: scheme.onSurfaceVariant,
            ),
          ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        isDense: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        border: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: fieldRadius,
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),

      // 底部导航：M3 的胶囊指示器，选中项文字加重
      navigationBarTheme: NavigationBarThemeData(
        height: 68,
        elevation: 0,
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer.withValues(alpha: 0.55),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 11,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
            color: states.contains(WidgetState.selected)
                ? scheme.primary
                : scheme.onSurfaceVariant,
          ),
        ),
      ),

      // 侧边导航（桌面）：选中项同样用胶囊
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surface,
        indicatorColor: scheme.primaryContainer.withValues(alpha: 0.55),
        selectedIconTheme: IconThemeData(color: scheme.primary, size: 22),
        unselectedIconTheme:
            IconThemeData(color: scheme.onSurfaceVariant, size: 22),
        selectedLabelTextStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: scheme.primary,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontSize: 13,
          color: scheme.onSurfaceVariant,
        ),
      ),

      chipTheme: ChipThemeData(
        side: BorderSide.none,
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        selectedColor: scheme.primaryContainer,
        labelStyle: TextStyle(fontSize: 13, color: scheme.onSurface),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadius + 2),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),

      dividerTheme: DividerThemeData(
        space: 1,
        thickness: 1,
        color: scheme.outlineVariant.withValues(alpha: 0.5),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
    );
  }
}
