// 回归：拖动待办时的装饰是「圆角 + 柔和阴影」，而不是 material_ui 默认的
// 直角 Material(elevation) 白框。直接把装饰函数套在一个动画上，检查拖起后
// (animation.value = 1) 的结构，防止以后有人改回默认样式又出现那圈长方形。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/features/tasks/widgets/reorder_proxy.dart';

void main() {
  testWidgets('拖起的卡片带圆角阴影，不再是直角白框', (tester) async {
    final controller = AnimationController(
      vsync: tester,
      lowerBound: 0,
      upperBound: 1,
      value: 1,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: taskDragProxyDecorator(
          const SizedBox(key: Key('tile'), width: 100, height: 80),
          0,
          controller,
        ),
      ),
    );

    final decorated = tester.widget<DecoratedBox>(find.byType(DecoratedBox));
    final box = decorated.decoration as BoxDecoration;

    // 圆角跟卡片本身一致（kRadius），不是直角框。
    expect(box.borderRadius, BorderRadius.circular(kRadius));
    expect(box.border, isNull, reason: '不该再画一圈描边边框');
    // 拖起后有柔和阴影；静止（t=0）时不该有，避免平时也拖着一层灰。
    expect(box.boxShadow, isNotNull);
    expect(box.boxShadow!.length, 1);
    expect(box.boxShadow!.first.blurRadius, greaterThan(0));

    // 轻微放大表达「拿起来了」，但幅度很小，不会撑破布局。
    final transform = tester.widget<Transform>(find.byType(Transform));
    final scale = transform.transform.getMaxScaleOnAxis();
    expect(scale, greaterThan(1));
    expect(scale, lessThan(1.05));
  });

  testWidgets('静止时没有阴影', (tester) async {
    final controller = AnimationController(
      vsync: tester,
      lowerBound: 0,
      upperBound: 1,
      value: 0,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: taskDragProxyDecorator(
          const SizedBox(key: Key('tile'), width: 100, height: 80),
          0,
          controller,
        ),
      ),
    );

    final decorated = tester.widget<DecoratedBox>(find.byType(DecoratedBox));
    final box = decorated.decoration as BoxDecoration;
    expect(box.boxShadow, isNull);
  });
}
