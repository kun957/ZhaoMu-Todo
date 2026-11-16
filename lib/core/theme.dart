import 'package:material_ui/material_ui.dart';

/// 品牌主色：低饱和的青绿（马尔斯绿一路），长时间注视不刺眼。
const Color kBrandGreen = Color(0xFF2E8B75);

/// 卡片与输入框共用的圆角，统一成一套，视觉上才「像一个产品」。
const double kRadius = 12;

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

/// 全局主题。
///
/// 参考主流待办应用的几条通则：
/// * 背景用浅灰绿、卡片用纯白，靠**色差**分层，不靠阴影；
/// * 强调色只出现在可交互元素上，不铺大面积；
/// * 字号层级拉开（标题 28 / 正文 16 / 次要 12），行距给足；
/// * 圆角统一，边框用极低对比的描边代替投影。
class AppTheme {
  const AppTheme._();

  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final scheme = ColorScheme.fromSeed(
      seedColor: kBrandGreen,
      brightness: brightness,
    ).copyWith(
      surface: isLight ? Colors.white : const Color(0xFF1A1F1D),
      surfaceContainerHighest:
          isLight ? const Color(0xFFEFF3F1) : const Color(0xFF262C2A),
    );

    final radius = BorderRadius.circular(kRadius);

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          isLight ? const Color(0xFFF5F7F6) : const Color(0xFF121614),
      splashFactory: InkRipple.splashFactory,
      visualDensity: VisualDensity.standard,

      // 标题收紧一点字距，正文行距放到 1.4
      textTheme: Typography.material2021()
          .black
          .apply(
            bodyColor: scheme.onSurface,
            displayColor: scheme.onSurface,
          )
          .copyWith(
            headlineMedium: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.6,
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
              height: 1.4,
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
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.primary, width: 1.4),
        ),
      ),

      // 底部导航：选中项用浅色胶囊，字号小一点更像原生
      navigationBarTheme: NavigationBarThemeData(
        height: 66,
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

      chipTheme: ChipThemeData(
        side: BorderSide.none,
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        selectedColor: scheme.primaryContainer,
        labelStyle: TextStyle(fontSize: 13, color: scheme.onSurface),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),

      dividerTheme: DividerThemeData(
        space: 1,
        thickness: 1,
        color: scheme.outlineVariant.withValues(alpha: 0.5),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
