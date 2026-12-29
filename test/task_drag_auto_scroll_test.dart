import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/features/tasks/widgets/task_auto_scroll.dart';

void main() {
  Future<void> pumpFrames(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('标签分组内嵌列表：按住下面的待办移到顶部边缘会自动向上滚，松手落到上方位置',
      (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final autoScroller = TaskDragAutoScroller();
    addTearDown(autoScroller.dispose);
    final items = [for (var i = 0; i < 30; i++) '任务 $i'];
    final reorders = <List<int>>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskDragAutoScrollScope(
            child: CustomScrollView(
              controller: controller,
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      const SizedBox(height: 40, child: Text('标签组 A')),
                      ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: EdgeInsets.zero,
                        buildDefaultDragHandles: false,
                        itemCount: items.length,
                        onReorderStart: (_) => autoScroller.start(),
                        onReorderEnd: (_) => autoScroller.stop(),
                        onReorderItem: (oldIndex, newIndex) {
                          reorders.add([oldIndex, newIndex]);
                        },
                        itemBuilder: (context, index) => TaskDragPointerListener(
                          key: ValueKey(items[index]),
                          autoScroller: autoScroller,
                          child: ReorderableDelayedDragStartListener(
                            index: index,
                            child: SizedBox(
                              height: 60,
                              child: Text(items[index]),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 200)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 先滑到靠下位置，模拟「滑下去想把某个待办移动上来」。
    controller.jumpTo(600);
    await tester.pumpAndSettle();
    final startOffset = controller.offset;

    // 第 14 条原本在 40 + 14*60 = 880，滚过 600 后屏幕 y ≈ 280（中部偏上）。
    final gesture = await tester.startGesture(const Offset(200, 290));
    await tester.pump(const Duration(milliseconds: 600)); // 长按达成

    // 手指移到顶部边缘（卡片顶边此时仍在屏幕内，框架自带滚动不会触发）。
    await gesture.moveTo(const Offset(200, 24));
    await pumpFrames(tester, 50); // 50 * 16ms = 800ms

    expect(
      controller.offset,
      lessThan(startOffset - 200),
      reason: '手指停在上边缘 72dp 内应持续滚动外层 CustomScrollView',
    );

    // 再移回中部靠上位置松手，验证落点随滚动更新到了前面。
    await gesture.moveTo(const Offset(200, 120));
    await pumpFrames(tester, 2);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(reorders, isNotEmpty, reason: '拖动应正常完成并触发 onReorderItem');
    expect(reorders.first.first, greaterThan(5), reason: '拖的是原本靠后的待办');
    expect(
      reorders.first.last,
      lessThan(reorders.first.first),
      reason: '自动滚上来后落点应该已经更新到更靠前的位置，而不是原来的位置',
    );

    // 松手后自动滚动必须停止。
    final offsetAfterDrop = controller.offset;
    await pumpFrames(tester, 30);
    expect(controller.offset, offsetAfterDrop, reason: '松手后不能再继续自动滚');
  });

  testWidgets('平铺列表：手指移到边缘、卡片边缘尚未出屏时也能自动向下滚',
      (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final autoScroller = TaskDragAutoScroller();
    addTearDown(autoScroller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskDragAutoScrollScope(
            child: CustomScrollView(
              controller: controller,
              slivers: [
                SliverReorderableList(
                  itemCount: 30,
                  onReorderStart: (_) => autoScroller.start(),
                  onReorderEnd: (_) => autoScroller.stop(),
                  onReorderItem: (_, __) {},
                  itemBuilder: (context, index) => TaskDragPointerListener(
                    key: ValueKey('flat-$index'),
                    autoScroller: autoScroller,
                    child: ReorderableDelayedDragStartListener(
                      index: index,
                      child: SizedBox(
                        height: 60,
                        child: Text('item $index'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 卡片高 60，手指按在中心 y≈290（卡片顶边在 260 左右）。
    final gesture = await tester.startGesture(const Offset(200, 290));
    await tester.pump(const Duration(milliseconds: 600));

    // 手指移到距底部边缘 20dp 处（y = 600 - 20 = 580），卡片底边也还没出屏幕。
    await gesture.moveTo(const Offset(200, 580));
    await pumpFrames(tester, 30);

    expect(
      controller.offset,
      greaterThan(80),
      reason: '手指靠近下边缘就应自动向下滚，不必把整张卡片底边推出屏幕',
    );

    await gesture.up();
    await tester.pumpAndSettle();
  });
}
