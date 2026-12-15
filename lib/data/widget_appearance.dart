import 'dart:ui' show Brightness, Color;

/// 桌面小组件的**外观**设置（颜色、不透明度、字号、显示哪几块、弹窗配色）。
///
/// 和「这张卡片显示哪个清单」不同：范围是每张卡片各选各的，外观是**全局一份** ——
/// 桌面上放三张卡片时底色、字号、显示项都一致。设置页因此只需要一组控件，
/// 不用先问「要调哪张卡」。
///
/// 真正的落盘在原生 `SharedPreferences`（见 android/.../WidgetAppearance.kt）：
/// App 没启动时小组件也要按这套外观画，配置不能只存在 Flutter 这边。
/// 这个类只是那份数据的 Dart 镜像，外加一个给设置页画预览用的取色逻辑。
class WidgetAppearance {
  const WidgetAppearance({
    this.cardColor,
    this.opacity = 100,
    this.accent,
    this.fontScale = 1,
    this.showTitle = true,
    this.showSort = true,
    this.showCount = true,
    this.showAdd = true,
    this.showSettings = true,
    this.showTag = true,
    this.showMessage = true,
    this.popupFollow = true,
    this.popupBg,
    this.popupAccent,
  });

  /// 卡片底色；null = 跟随系统深浅（浅色白卡 / 深色墨绿卡）。
  final int? cardColor;

  /// 底色不透明度，百分比 35–100。只影响背景，不影响文字。
  final int opacity;

  /// 强调色（清单胶囊、排序胶囊、＋号）；null = 品牌绿（深色下提亮）。
  final int? accent;

  /// 字号倍率，范围见 [minFontScale]–[maxFontScale]。
  final double fontScale;

  /// 左上角清单名（点它切换清单）。
  final bool showTitle;

  /// 排序胶囊。
  final bool showSort;

  /// 日期 / 条数那一行。
  final bool showCount;

  /// 右上角「＋」。
  final bool showAdd;

  /// 右上角的齿轮：在桌面上直接弹出原生外观面板（不打开 App）。
  final bool showSettings;

  /// 每行末尾的「逾期 / 今天 / 日期」标签。
  final bool showTag;

  /// 列表为空时的提示。
  final bool showMessage;

  /// 点开后的弹窗是否跟随卡片配色。
  final bool popupFollow;

  /// 弹窗背景（[popupFollow] 为 false 时生效）。
  final int? popupBg;

  /// 弹窗强调色（[popupFollow] 为 false 时生效）。
  final int? popupAccent;

  static const int minOpacity = 35;
  static const double minFontScale = 0.85;
  static const double maxFontScale = 1.30;

  /// 出厂设置：跟随系统深浅 + 品牌绿 + 全部内容都显示。
  static const WidgetAppearance defaults = WidgetAppearance();

  /// 这个设置是不是就是默认值（设置页据此显示「恢复默认」是否可用）。
  bool get isDefault =>
      cardColor == null &&
      opacity == 100 &&
      accent == null &&
      fontScale == 1 &&
      showTitle &&
      showSort &&
      showCount &&
      showAdd &&
      showSettings &&
      showTag &&
      showMessage &&
      popupFollow &&
      popupBg == null &&
      popupAccent == null;

  /// 收进可用区间（和原生 `sanitized()` 对齐）：滑块的浮点误差不该画出
  /// 一张几乎看不见的卡片。
  WidgetAppearance normalized() => copyWith(
        opacity: opacity.clamp(minOpacity, 100).toInt(),
        fontScale: fontScale.clamp(minFontScale, maxFontScale).toDouble(),
      );

  /// 用一个哨兵区分「不传这个参数」和「显式传 null（恢复自动）」。
  ///
  /// 没有它就只能写四个 `withXxx` 方法，每个都要把十几个字段重抄一遍。
  static const Object _unset = Object();

  WidgetAppearance copyWith({
    Object? cardColor = _unset,
    int? opacity,
    Object? accent = _unset,
    double? fontScale,
    bool? showTitle,
    bool? showSort,
    bool? showCount,
    bool? showAdd,
    bool? showSettings,
    bool? showTag,
    bool? showMessage,
    bool? popupFollow,
    Object? popupBg = _unset,
    Object? popupAccent = _unset,
  }) {
    return WidgetAppearance(
      cardColor:
          identical(cardColor, _unset) ? this.cardColor : cardColor as int?,
      opacity: opacity ?? this.opacity,
      accent: identical(accent, _unset) ? this.accent : accent as int?,
      fontScale: fontScale ?? this.fontScale,
      showTitle: showTitle ?? this.showTitle,
      showSort: showSort ?? this.showSort,
      showCount: showCount ?? this.showCount,
      showAdd: showAdd ?? this.showAdd,
      showSettings: showSettings ?? this.showSettings,
      showTag: showTag ?? this.showTag,
      showMessage: showMessage ?? this.showMessage,
      popupFollow: popupFollow ?? this.popupFollow,
      popupBg: identical(popupBg, _unset) ? this.popupBg : popupBg as int?,
      popupAccent:
          identical(popupAccent, _unset) ? this.popupAccent : popupAccent as int?,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'cardColor': cardColor,
        'opacity': opacity,
        'accent': accent,
        'fontScale': fontScale,
        'showTitle': showTitle,
        'showSort': showSort,
        'showCount': showCount,
        'showAdd': showAdd,
        'showSettings': showSettings,
        'showTag': showTag,
        'showMessage': showMessage,
        'popupFollow': popupFollow,
        'popupBg': popupBg,
        'popupAccent': popupAccent,
      };

  /// 原生回来的 Map；字段缺了、类型不对（老版本、手改坏了）一律回默认值。
  factory WidgetAppearance.fromMap(Map<Object?, Object?>? raw) {
    if (raw == null) return defaults;

    // 逐项做类型检查而不是直接 `as`：偏好文件被手改过、或以后某个字段
    // 从 bool 改成枚举，都不该让整个设置页崩在类型转换上。
    int? color(String key) {
      final value = raw[key];
      return value is num ? value.toInt() : null;
    }

    double? number(String key) {
      final value = raw[key];
      return value is num ? value.toDouble() : null;
    }

    bool flag(String key) {
      final value = raw[key];
      return value is bool ? value : true;
    }

    WidgetAppearance value = WidgetAppearance(
      cardColor: color('cardColor'),
      opacity: number('opacity')?.toInt() ?? 100,
      accent: color('accent'),
      fontScale: number('fontScale') ?? 1,
      showTitle: flag('showTitle'),
      showSort: flag('showSort'),
      showCount: flag('showCount'),
      showAdd: flag('showAdd'),
      showSettings: flag('showSettings'),
      showTag: flag('showTag'),
      showMessage: flag('showMessage'),
      popupFollow: flag('popupFollow'),
      popupBg: color('popupBg'),
      popupAccent: color('popupAccent'),
    );
    // 原生那边存的是收进区间后的值；这里再 clamp 一次，防手改的偏好文件
    // 让预览画出「0 透明度」这种原生根本不会渲染的状态。
    value = value.normalized();
    return value;
  }

  /// 按当前系统深浅，解析出预览要用的那套颜色。
  ///
  /// 规则和原生 `WidgetLook` 一致：没自定义就跟随深浅；自定义了底色，文字颜色
  /// 由**底色亮度**决定（浅粉底配浅字等于什么都看不见）。
  WidgetPalette paletteFor(Brightness brightness) {
    final fallback =
        brightness == Brightness.dark ? WidgetPalette.dark : WidgetPalette.light;
    final base = cardColor == null ? fallback.card : Color(cardColor!);
    final dark = base.computeLuminance() < 0.45;
    final accentColor = accent == null
        ? (dark ? WidgetPalette.dark.accent : WidgetPalette.light.accent)
        : Color(accent!);
    return dark
        ? WidgetPalette(
            card: base,
            title: WidgetPalette.dark.title,
            text: WidgetPalette.dark.text,
            muted: WidgetPalette.dark.muted,
            accent: accentColor,
            overdue: WidgetPalette.dark.overdue,
            chipAlpha: 0x33 / 255,
            isDark: true,
          )
        : WidgetPalette(
            card: base,
            title: WidgetPalette.light.title,
            text: WidgetPalette.light.text,
            muted: WidgetPalette.light.muted,
            accent: accentColor,
            overdue: WidgetPalette.light.overdue,
            chipAlpha: 0x1F / 255,
            isDark: false,
          );
  }

  /// 弹窗预览用的颜色；规则和原生 `PopupLook` 一致。
  ({Color background, Color text, Color muted, Color accent, bool dark})
      popupLookFor(Brightness brightness) {
    final look = paletteFor(brightness);
    // 弹窗不能半透明：底下是壁纸和别的图标，字会和背景搅在一起。
    final background =
        popupFollow ? look.card : Color(popupBg ?? look.card.toARGB32());
    final dark = background.computeLuminance() < 0.45;
    final accentColor = popupFollow
        ? look.accent
        : Color(
            popupAccent ??
                accent ??
                (dark
                    ? WidgetPalette.dark.accent.toARGB32()
                    : WidgetPalette.light.accent.toARGB32()),
          );
    return (
      background: background,
      text: dark ? WidgetPalette.dark.text : WidgetPalette.light.text,
      muted: dark ? WidgetPalette.dark.muted : WidgetPalette.light.muted,
      accent: accentColor,
      dark: dark,
    );
  }
}

/// 一套解析好的卡片配色（预览用）。
class WidgetPalette {
  const WidgetPalette({
    required this.card,
    required this.title,
    required this.text,
    required this.muted,
    required this.accent,
    required this.overdue,
    required this.chipAlpha,
    required this.isDark,
  });

  final Color card;
  final Color title;
  final Color text;
  final Color muted;
  final Color accent;
  final Color overdue;

  /// 排序胶囊的底色 = 强调色 + 这层 alpha。
  final double chipAlpha;
  final bool isDark;

  /// 和 res/values/colors.xml、values-night/colors.xml 保持一致。
  static const WidgetPalette light = WidgetPalette(
    card: Color(0xFFFFFFFF),
    title: Color(0xFF1B2B26),
    text: Color(0xFF263A34),
    muted: Color(0xFF8A9A94),
    accent: Color(0xFF2E8B75),
    overdue: Color(0xFFD9534F),
    chipAlpha: 0x1F / 255,
    isDark: false,
  );

  static const WidgetPalette dark = WidgetPalette(
    card: Color(0xFF1C2422),
    title: Color(0xFFEDF3F0),
    text: Color(0xFFDCE6E2),
    muted: Color(0xFF93A49E),
    accent: Color(0xFF5CC7A8),
    overdue: Color(0xFFF08A85),
    chipAlpha: 0x33 / 255,
    isDark: true,
  );
}
