// 小组件外观设置的模型层：默认值、序列化往返、区间收敛、配色派生。
//
// 这些规则必须和原生 WidgetAppearance.kt / WidgetLook 保持一致，
// 否则设置页的预览是一种颜色、桌面上画出来是另一种。
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/widget_appearance.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('默认值', () {
    test('出厂设置就是默认值', () {
      expect(WidgetAppearance.defaults.isDefault, isTrue);
      expect(WidgetAppearance.defaults.opacity, 100);
      expect(WidgetAppearance.defaults.fontScale, 1);
      expect(WidgetAppearance.defaults.cardColor, isNull);
      expect(WidgetAppearance.defaults.accent, isNull);
    });

    test('任何一项改动都不再是默认值', () {
      final cases = <WidgetAppearance>[
        WidgetAppearance.defaults.copyWith(opacity: 80),
        WidgetAppearance.defaults.copyWith(fontScale: 1.2),
        WidgetAppearance.defaults.copyWith(cardColor: 0xFF1C2422),
        WidgetAppearance.defaults.copyWith(accent: 0xFF3A6FB0),
        WidgetAppearance.defaults.copyWith(showTitle: false),
        WidgetAppearance.defaults.copyWith(showSort: false),
        WidgetAppearance.defaults.copyWith(showCount: false),
        WidgetAppearance.defaults.copyWith(showAdd: false),
        WidgetAppearance.defaults.copyWith(showSettings: false),
        WidgetAppearance.defaults.copyWith(showTag: false),
        WidgetAppearance.defaults.copyWith(showMessage: false),
        WidgetAppearance.defaults.copyWith(popupFollow: false),
        WidgetAppearance.defaults.copyWith(popupBg: 0xFF101010),
        WidgetAppearance.defaults.copyWith(popupAccent: 0xFFD9534F),
      ];
      for (final value in cases) {
        expect(value.isDefault, isFalse);
      }
    });
  });

  group('序列化', () {
    test('toMap / fromMap 往返不丢字段', () {
      const source = WidgetAppearance(
        cardColor: 0xFF20242A,
        opacity: 64,
        accent: 0xFF4F86F7,
        fontScale: 1.15,
        showTitle: false,
        showSort: true,
        showCount: false,
        showAdd: true,
        showSettings: false,
        showTag: false,
        showMessage: true,
        popupFollow: false,
        popupBg: 0xFF101010,
        popupAccent: 0xFFD9534F,
      );
      final round = WidgetAppearance.fromMap(source.toMap());
      expect(round.cardColor, source.cardColor);
      expect(round.opacity, source.opacity);
      expect(round.accent, source.accent);
      expect(round.fontScale, source.fontScale);
      expect(round.showTitle, isFalse);
      expect(round.showCount, isFalse);
      expect(round.showSettings, isFalse);
      expect(round.showTag, isFalse);
      expect(round.popupFollow, isFalse);
      expect(round.popupBg, 0xFF101010);
      expect(round.popupAccent, 0xFFD9534F);
    });

    test('缺字段 / 类型不对时回到默认值', () {
      final value = WidgetAppearance.fromMap(<Object?, Object?>{
        'opacity': null,
        'fontScale': 'big',
        'showTitle': null,
      });
      expect(value.opacity, 100);
      expect(value.fontScale, 1);
      expect(value.showTitle, isTrue);
      expect(value.showSettings, isTrue, reason: '缺字段时齿轮默认显示');
      expect(value.cardColor, isNull);
    });
  });

  group('区间收敛', () {
    test('不透明度低于下限时抬到 35，字号收进 0.85–1.30', () {
      expect(
        const WidgetAppearance(opacity: 0).normalized().opacity,
        WidgetAppearance.minOpacity,
      );
      expect(
        const WidgetAppearance(fontScale: 3).normalized().fontScale,
        WidgetAppearance.maxFontScale,
      );
      expect(
        const WidgetAppearance(fontScale: 0.1).normalized().fontScale,
        WidgetAppearance.minFontScale,
      );
    });

    test('fromMap 也会收敛（防手改的偏好文件）', () {
      final value = WidgetAppearance.fromMap(<Object?, Object?>{
        'opacity': -20,
        'fontScale': 9,
      });
      expect(value.opacity, WidgetAppearance.minOpacity);
      expect(value.fontScale, WidgetAppearance.maxFontScale);
    });
  });

  group('配色派生', () {
    test('没自定义底色时跟随系统深浅', () {
      final light = WidgetAppearance.defaults.paletteFor(Brightness.light);
      final dark = WidgetAppearance.defaults.paletteFor(Brightness.dark);
      expect(light.card, WidgetPalette.light.card);
      expect(light.text, WidgetPalette.light.text);
      expect(light.accent, WidgetPalette.light.accent);
      expect(dark.card, WidgetPalette.dark.card);
      expect(dark.text, WidgetPalette.dark.text);
      expect(dark.accent, WidgetPalette.dark.accent);
    });

    test('自定义深色底时文字换成深色模式那一套（哪怕系统是浅色）', () {
      const value = WidgetAppearance(cardColor: 0xFF101010);
      final palette = value.paletteFor(Brightness.light);
      expect(palette.isDark, isTrue);
      expect(palette.text, WidgetPalette.dark.text);
      expect(palette.title, WidgetPalette.dark.title);
    });

    test('自定义浅色底时文字是深色', () {
      const value = WidgetAppearance(cardColor: 0xFFF6EEE8);
      final palette = value.paletteFor(Brightness.dark);
      expect(palette.isDark, isFalse);
      expect(palette.text, WidgetPalette.light.text);
    });

    test('自定义强调色会覆盖品牌绿', () {
      const value = WidgetAppearance(accent: 0xFF4F86F7);
      expect(value.paletteFor(Brightness.light).accent, const Color(0xFF4F86F7));
    });
  });

  group('弹窗配色', () {
    test('跟随卡片时不透明，且不会跟着不透明度一起变透', () {
      const value = WidgetAppearance(opacity: 50);
      final look = value.popupLookFor(Brightness.light);
      expect(look.background.a, 1);
      expect(look.background, WidgetPalette.light.card);
    });

    test('不跟随时用自己选的颜色', () {
      const value = WidgetAppearance(
        popupFollow: false,
        popupBg: 0xFF1C2422,
        popupAccent: 0xFFE0A03A,
      );
      final look = value.popupLookFor(Brightness.light);
      expect(look.background, const Color(0xFF1C2422));
      expect(look.accent, const Color(0xFFE0A03A));
      // 深底 → 浅字
      expect(look.text, WidgetPalette.dark.text);
    });
  });
}
