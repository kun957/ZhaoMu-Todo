import 'package:material_ui/material_ui.dart';

import 'theme_presets.dart';

/// 应用字体族：全平台统一用 Noto Sans SC（思源黑体，SIL OFL 1.1，免费商用）。
///
/// 选它的理由是对比出来的：把第三方待办 App 的截图和几个候选字族逐字比对，
/// 笔画结构（"跟"的足字旁、"统"的绞丝旁、"面"的内部）和思源黑体完全一致，
/// 字形方正饱满、横画平直。MiSans 偏瘦长，Noto 的字面更宽、更像「印刷体」。
///
/// 三个字重都是真字体（400/500/600），不是引擎合成粗体，所以笔画边缘干净。
/// 字体随包发布，缺字（如 ★→ 这类符号）由系统字体逐字回退，不会出现豆腐块。
const String kAppFontFamily = 'NotoSansSC';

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

/// 待办的标记色（8 档）。
///
/// 参照滴答清单「按清单上色」和 Google 日历「按日历上色」的做法：
/// 颜色不是装饰，是分类——工作一色、生活一色，翻月视图时不用读字就知道
/// 这个月被什么占满了。这里不预设语义（哪一档是工作），只给一组明度接近、
/// 在浅色底和深色底上都读得清的中间调；用户自己决定每档代表什么。
const List<Color> kTaskAccentColors = <Color>[
  Color(0xFFD9534F), // 珊瑚
  Color(0xFFE08A2E), // 橙
  Color(0xFFC2A11E), // 金
  Color(0xFF3E9C6E), // 绿
  Color(0xFF2E8B9E), // 青
  Color(0xFF3C7ABF), // 蓝
  Color(0xFF7A6AC0), // 紫
  Color(0xFFC25E86), // 玫红
];

/// 标记色的名字，和 [kTaskAccentColors] 一一对应。
///
/// 只给提示文案（长按/悬停显示）和无障碍读屏用：界面上一排色块就够了，
/// 不额外标名字，否则第一个要显示中文的色板会挤成两行。
const List<String> kTaskAccentNames = <String>[
  '珊瑚',
  '橙',
  '金',
  '绿',
  '青',
  '蓝',
  '紫',
  '玫红',
];

/// 标记色的索引上限（1 起，0 / null 表示不指定）。
int get kTaskAccentCount => kTaskAccentColors.length;

/// 某条待办该用哪个强调色。
///
/// 优先级顺序：**用户选的标记色 > 高优先级红 > 主题主色**。
/// 中/低优先级不强行上橙黄：绝大多数任务都是默认的中优先级，全染成黄色
/// 会让月视图比现在还糊；不选色时就是干净的主色，选了色才有区分。
/// 深色模式下把标记色往白里提一点，否则深底上那几档暗色会糊成一团。
Color taskAccentColor({int? accent, int priority = 1, required ColorScheme scheme}) {
  if (accent != null && accent >= 1 && accent <= kTaskAccentColors.length) {
    final base = kTaskAccentColors[accent - 1];
    return scheme.brightness == Brightness.dark
        ? Color.lerp(base, Colors.white, 0.34)!
        : base;
  }
  if (priority >= 2) {
    return priorityColor(2);
  }
  return scheme.primary;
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

  static ThemeData light([ColorScheme? dynamicScheme, ThemePreset? preset]) =>
      _build(Brightness.light, dynamicScheme, preset);

  static ThemeData dark([ColorScheme? dynamicScheme, ThemePreset? preset]) =>
      _build(Brightness.dark, dynamicScheme, preset);

  static ThemeData _build(
    Brightness brightness,
    ColorScheme? dynamicScheme,
    ThemePreset? preset,
  ) {
    final effective = preset ?? ThemePreset.green;
    // 有动态色就用动态色（Android 12+），否则用当前选中的预设
    final scheme = dynamicScheme ?? effective.toScheme(brightness);

    final fieldRadius = BorderRadius.circular(16);
    // 全平台统一 MiSans（字体随包发布，缺字走系统回退）
    final fontFamily = kAppFontFamily;

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: effective.backgroundFor(brightness),
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,

      textTheme: Typography.material2021()
          .black
          .apply(
            bodyColor: scheme.onSurface,
            displayColor: scheme.onSurface,
            fontFamily: fontFamily,
          )
          .copyWith(
            displaySmall: TextStyle(
              fontFamily: fontFamily,
              fontSize: 34,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.2,
              color: scheme.onSurface,
            ),
            headlineMedium: TextStyle(
              fontFamily: fontFamily,
              fontSize: 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.8,
              color: scheme.onSurface,
            ),
            headlineSmall: TextStyle(
              fontFamily: fontFamily,
              fontSize: 22,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.3,
              color: scheme.onSurface,
            ),
            titleMedium: TextStyle(
              fontFamily: fontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
              color: scheme.onSurface,
            ),
            bodyLarge: TextStyle(
              fontFamily: fontFamily,
              fontSize: 16,
              height: 1.45,
              color: scheme.onSurface,
            ),
            bodyMedium: TextStyle(
              fontFamily: fontFamily,
              fontSize: 14,
              height: 1.45,
              color: scheme.onSurface,
            ),
            bodySmall: TextStyle(
              fontFamily: fontFamily,
              fontSize: 12,
              height: 1.4,
              color: scheme.onSurfaceVariant,
            ),
            labelSmall: TextStyle(
              fontFamily: fontFamily,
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
        // 单独给 chip 指定字体：labelStyle 不走 textTheme，不写就用系统默认字体，
        // 会和正文的 Noto Sans SC 不一样。
        labelStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 13,
          color: scheme.onSurface,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadius + 2),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          // textStyle 不走 textTheme，不写 fontFamily 就回落到系统默认字体，
          // 和正文的 Noto Sans SC 不是一套（chip 那边踩过同样的坑）。
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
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
