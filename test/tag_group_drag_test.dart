// 回归：按标签分组的组头长按拖动。
//
// 1) 有分组在屏幕外时也要能启动拖动 —— 旧实现要求所有分组都取到
//    RenderBox，只要有一个在屏幕外就整体放弃，表现为「长按完全没反应」。
// 2) 手指拖到上下边缘时列表要自动滚动，否则没法把分组拖到屏幕外，
//    也拖不回来。落点用 sliver 内容坐标判定，滚动不会让它错位。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/features/tasks/widgets/tag_group_reorder.dart';

void main() {
  final tags = List.generate(8, (i) => 'tag$i');

  Widget app({
    required ScrollController controller,
    void Function(int, int)? onReorder,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: CustomScrollView(
          controller: controller,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: TagGroupReorderSliver(
                tags: tags,
                onReorder: onReorder ?? (_, __) {},
                itemBuilder: (context, index, wrapWithHandle) =>
                    wrapWithHandle(
                  SizedBox(height: 200, child: Text('tag$index')),
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 400)),
          ],
        ),
      ),
    );
  }

  testWidgets('有分组在屏幕外时仍能长按启动拖动', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller: controller));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byIcon(Icons.drag_indicator), findsOneWidget,
        reason: '拖动浮层出现 = 拖动已启动');
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('拖到屏幕下边缘时列表自动向下滚', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller: controller));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(const Offset(100, 580));
    await tester.pump(const Duration(milliseconds: 600));

    expect(controller.offset, greaterThan(100),
        reason: '手指停在下边缘应持续向下滚动');
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('拖到屏幕上边缘时列表自动向上滚', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller: controller));
    controller.jumpTo(600);
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(const Offset(100, 20));
    await tester.pump(const Duration(milliseconds: 600));

    expect(controller.offset, lessThan(500),
        reason: '手指停在上边缘应持续向上滚动');
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('自动滚到底部后松手能把首组排到末尾', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final reorderCalls = <List<int>>[];
    await tester.pumpWidget(
      app(
        controller: controller,
        onReorder: (oldIndex, newIndex) =>
            reorderCalls.add([oldIndex, newIndex]),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(const Offset(100, 580));
    await tester.pump(const Duration(milliseconds: 1500));
    await gesture.moveTo(const Offset(100, 300));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(reorderCalls, isNotEmpty, reason: '应触发一次排序');
    expect(reorderCalls.first[0], 0, reason: '拖的是第一组');
    expect(reorderCalls.first[1], greaterThan(4), reason: '应落到靠后位置');
  });
}
