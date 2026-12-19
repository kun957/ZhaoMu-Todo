import 'package:material_ui/material_ui.dart';

import '../../../core/theme.dart';

/// 拖动待办卡片时的浮起样式。
///
/// material_ui 的 ReorderableList 默认给被拖的 item 套一个
/// `Material(elevation: 0→6)`：直角、带 surface 底色，拖起来就会看到
/// 一圈白色直角框，跟卡片本身的圆角描边对不上，很突兀。
///
/// 这里让卡片保持自己的圆角和描边，只补一层淡淡的圆角阴影 +
/// 一点点放大来表达「拿起来了」，不额外画背景色。
Widget taskDragProxyDecorator(
  Widget child,
  int index,
  Animation<double> animation,
) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final t = Curves.easeOut.transform(animation.value);
      return Transform.scale(
        scale: 1 + 0.02 * t,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadius),
            boxShadow: t <= 0
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.18 * t),
                      blurRadius: 20 * t,
                      offset: Offset(0, 6 * t),
                    ),
                  ],
          ),
          child: child,
        ),
      );
    },
    child: child,
  );
}
