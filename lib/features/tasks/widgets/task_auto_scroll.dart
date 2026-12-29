import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// 待办拖动时的边缘自动滚动，体验对齐分组拖动（[TagGroupReorderSliver]）。
///
/// 为什么不直接用框架自带的：
/// * 按标签分组时，组内是 `shrinkWrap: true` + `NeverScrollableScrollPhysics`
///   的内嵌 `ReorderableListView`：自带自动滚动器看到 `NeverScrollable`
///   直接放弃，而且它找到的 `Scrollable` 本来就是那个已全展开、滚不动的
///   内层列表，外层页面列表纹丝不动；
/// * 平铺 / 优先级分段的 `SliverReorderableList` 用自带自动滚动器时，只有
///   **被拖卡片的顶/底边越过视口边缘**才开始滚：手指按在卡片中间、已经抵到
///   屏幕上方，卡片顶边还在屏幕里，列表就不滚，没法把下面的待办拖上来。
///
/// 这里统一按**手指位置**判断：进入外层列表视口上下 [_edgeZone] 内就开始滚动
/// 外层列表。每次滚动后再补发一个 `delta` 为 0 的合成 [PointerMoveEvent]，
/// 让 `SliverReorderableList` 按滚动后的新卡片位置重算插入洞（落点）——
/// 只改外层列表 offset 时框架不会自己重算洞，不补这一下松手会落回旧位置。
class TaskDragAutoScroller {
  Timer? _timer;
  ScrollableState? _scrollable;
  Offset _pointer = Offset.zero;
  int? _pointerId;
  int _buttons = kPrimaryButton;
  Duration _timeStamp = Duration.zero;

  /// 手指离视口上下边缘多近开始自动滚（与分组拖动一致）。
  static const double _edgeZone = 72;
  static const int _tickMs = 16;

  /// 手指按下时记录位置并提前找好外层主列表的 [Scrollable]。
  ///
  /// 此刻 item 一定还在树上；后面自动滚远了原 item 可能被回收，但外层
  /// [Scrollable] 一直在，缓存它就能一直滚。
  void pointerDown(BuildContext itemContext, PointerDownEvent event) {
    _scrollable = _findOuterScrollable(itemContext);
    _pointerId = event.pointer;
    _pointer = event.position;
    _buttons = event.buttons;
    _timeStamp = event.timeStamp;
  }

  void pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointerId) return;
    _pointer = event.position;
    _timeStamp = event.timeStamp;
  }

  void pointerUp(PointerEvent event) {
    if (event.pointer != _pointerId) return;
    _pointerId = null;
    stop();
  }

  /// 拖动真正开始时调用（`onReorderStart`）。
  void start() {
    if (_scrollable == null || _pointerId == null) return;
    _timer ??= Timer.periodic(
      const Duration(milliseconds: _tickMs),
      (_) => _tick(),
    );
  }

  /// 松手（`onReorderEnd`）或拖动取消时调用，立即停止自动滚动。
  void stop() {
    _timer?.cancel();
    _timer = null;
    _scrollable = null;
  }

  void dispose() => stop();

  /// 从最近的 [TaskDragAutoScrollScope] 取出共享的自动滚动控制器。
  static TaskDragAutoScroller of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_InheritedAutoScroller>();
    assert(scope != null, 'TaskDragAutoScrollScope 必须包在可拖列表外面');
    return scope!.controller;
  }

  static ScrollableState? _findOuterScrollable(BuildContext context) {
    ScrollableState? found;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      // 内嵌在组里的 ReorderableListView 全是 shrinkWrap + NeverScrollable，
      // 跳过它们找到的第一个就是外层页面主列表。
      if (widget is Scrollable &&
          widget.physics is! NeverScrollableScrollPhysics) {
        final state = (element as StatefulElement).state;
        if (state is ScrollableState) {
          found = state;
          return false;
        }
      }
      return true;
    });
    return found;
  }

  void _tick() {
    final scrollable = _scrollable;
    final pointerId = _pointerId;
    if (scrollable == null || pointerId == null || !scrollable.mounted) {
      stop();
      return;
    }
    final box = scrollable.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final viewportTop = box.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + box.size.height;
    final y = _pointer.dy;

    var speed = 0.0;
    if (y < viewportTop + _edgeZone) {
      final depth = (viewportTop + _edgeZone - y).clamp(0.0, _edgeZone);
      speed = -(4 + 12 * depth / _edgeZone);
    } else if (y > viewportBottom - _edgeZone) {
      final depth = (y - (viewportBottom - _edgeZone)).clamp(0.0, _edgeZone);
      speed = 4 + 12 * depth / _edgeZone;
    }
    if (speed == 0) return;

    final position = scrollable.position;
    final before = position.pixels;
    final after = (before + speed).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (after == before) return; // 已到顶 / 到底
    position.jumpTo(after);

    // 合成事件 `synthesized: true`：MultiDragGestureRecognizer 会跳过速度统计，
    // delta 为 0 也不改变浮层跟手位置，只会触发 SliverReorderableList 重新
    // 用当前 item 的屏幕几何计算 `_insertIndex` 并刷新让位动画。
    GestureBinding.instance.handlePointerEvent(
      PointerMoveEvent(
        pointer: pointerId,
        position: _pointer,
        delta: Offset.zero,
        buttons: _buttons,
        timeStamp: _timeStamp,
        synthesized: true,
      ),
    );
  }
}

/// 给一页（或一个外层滚动列表）提供共享的 [TaskDragAutoScroller]，
/// 并在自身销毁时释放定时器。
class TaskDragAutoScrollScope extends StatefulWidget {
  const TaskDragAutoScrollScope({super.key, required this.child});

  final Widget child;

  @override
  State<TaskDragAutoScrollScope> createState() =>
      _TaskDragAutoScrollScopeState();
}

class _TaskDragAutoScrollScopeState extends State<TaskDragAutoScrollScope> {
  final TaskDragAutoScroller _controller = TaskDragAutoScroller();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _InheritedAutoScroller(controller: _controller, child: widget.child);
  }
}

/// 只观察指针位置、不抢手势的包裹层：给 [ReorderableDelayedDragStartListener]
/// 或右侧把手（内部 [ReorderableDragStartListener]）包一层即可让
/// [TaskDragAutoScroller] 跟到手指出现在屏幕边缘的位置。
class TaskDragPointerListener extends StatelessWidget {
  const TaskDragPointerListener({
    super.key,
    required this.autoScroller,
    required this.child,
  });

  final TaskDragAutoScroller autoScroller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (context) => Listener(
        behavior: HitTestBehavior.deferToChild,
        onPointerDown: (event) =>
            autoScroller.pointerDown(context, event),
        onPointerMove: autoScroller.pointerMove,
        onPointerUp: autoScroller.pointerUp,
        onPointerCancel: autoScroller.pointerUp,
        child: child,
      ),
    );
  }
}

class _InheritedAutoScroller extends InheritedWidget {
  const _InheritedAutoScroller({
    required this.controller,
    required super.child,
  });

  final TaskDragAutoScroller controller;

  @override
  bool updateShouldNotify(_InheritedAutoScroller oldWidget) =>
      controller != oldWidget.controller;
}
