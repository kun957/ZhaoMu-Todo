import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

/// 允许鼠标 / 触控板拖拽的滚动行为。
///
/// Flutter 在桌面端默认只把触摸当拖拽来源（鼠标拖不动 `PageView`），
/// 而日期条、月历这些「左右滑动翻页」的控件在电脑上也得能用鼠标滑，
/// 所以统一在这里放开鼠标拖拽。
class DragAnywhereScrollBehavior extends MaterialScrollBehavior {
  const DragAnywhereScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.mouse,
      };
}
