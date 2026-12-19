import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// 已知各组在屏幕上的顶边与高度，拖某个组时据此判定落点。
///
/// 关键：**只用拖拽开始那一刻测到的基准几何**判定插入位置，
/// 不掺入让位平移后的位置。否则被让位的组一边移动、判定一边变化，
/// 插入点会反复横跳，松手时落在错误位置（这正是 ReorderableList
/// 在「高组经过矮组」时把矮组推飞、松手又弹回的根因）。
@visibleForTesting
int computeTagGroupInsertIndex({
  required List<double> tops,
  required List<double> heights,
  required double fingerY,
}) {
  // 以手指位置为拖动代表点，与各组的基准中线比较：越过谁的中线，
  // 就插到谁后面。基准几何（tops/heights）在拖拽开始时一次性测好、
  // 全程不变，所以同一位置永远得到同一结果，绝不横跳；
  // 中线比较只看一个点，也不存在「高组的洞跨度太大、两个分支都不匹配」
  // 的盲区。返回的 insert 是原始索引空间里的插入点（0..n）。
  var insert = 0;
  for (var i = 0; i < tops.length; i++) {
    if (fingerY > tops[i] + heights[i] / 2) insert = i + 1;
  }
  return insert;
}

/// 拖拽过程中每个组应该平移的距离。
///
/// 被拖组从原位置「挖走」，留下它那么大的洞，落在它前面/后面的组
/// 各自让开一个被拖组的高度；被拖组的占位块则平滑移到目标位置。
/// [insertIndex] 是原始索引空间里的落点（0..n，与 Flutter
/// ReorderableList 的 insertIndex 语义一致）。
@visibleForTesting
List<double> computeTagGroupOffsets({
  required List<double> heights,
  required int draggingIndex,
  required int insertIndex,
}) {
  final n = heights.length;
  final offsets = List<double>.filled(n, 0);
  if (draggingIndex < 0 || draggingIndex >= n) return offsets;
  final ins = insertIndex.clamp(0, n);
  // 还在原位（或紧邻自己的下一格），不需要任何让位。
  if (ins == draggingIndex || ins == draggingIndex + 1) return offsets;

  final draggedHeight = heights[draggingIndex];
  if (ins < draggingIndex) {
    var moveUp = 0.0;
    for (var k = ins; k < draggingIndex; k++) {
      offsets[k] = draggedHeight;
      moveUp += heights[k];
    }
    offsets[draggingIndex] = -moveUp;
  } else {
    var moveDown = 0.0;
    for (var k = draggingIndex + 1; k < ins; k++) {
      offsets[k] = -draggedHeight;
      moveDown += heights[k];
    }
    offsets[draggingIndex] = moveDown;
  }
  return offsets;
}

/// 把整个组头行变成拖拽把手：长按任意位置启动拖动，之后手指移动跟随。
///
/// 用户习惯是按住分组标题（不一定是右侧图标）就能拖，所以手势覆盖整行。
///
/// 被拖起来之后 [keepAlive] 会置 true：边缘自动滚动会把这个组带出屏幕，
/// SliverList 本来会回收它、连同 GestureDetector 一起销毁，松手就再也不会
/// 回调 [onEnd]。KeepAlive 让它留在树里，手势能一直跟到手指抬起。
class GroupDragHandle extends StatefulWidget {
  const GroupDragHandle({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.keepAlive,
    required this.child,
  });

  final void Function(Offset globalPosition) onStart;
  final void Function(Offset globalPosition) onUpdate;
  final VoidCallback onEnd;

  /// 是否在本组被拖动期间保活，避免滚出屏幕后手势被回收。
  final bool keepAlive;
  final Widget child;

  @override
  State<GroupDragHandle> createState() => _GroupDragHandleState();
}

class _GroupDragHandleState extends State<GroupDragHandle>
    with AutomaticKeepAliveClientMixin<GroupDragHandle> {
  @override
  bool get wantKeepAlive => widget.keepAlive;

  @override
  void didUpdateWidget(covariant GroupDragHandle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keepAlive != widget.keepAlive) updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // AutomaticKeepAliveClientMixin 要求
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (details) => widget.onStart(details.globalPosition),
      onLongPressMoveUpdate: (details) => widget.onUpdate(details.globalPosition),
      onLongPressEnd: (_) => widget.onEnd(),
      child: widget.child,
    );
  }
}

/// 可长按拖动排序的分组 sliver。
///
/// 与 Flutter 的 ReorderableList 不同：**只按组头这一行判定落点**，
/// 让位动画用被拖组的实际高度，各组的基准几何在拖动开始时一次性测好、
/// 全程不变。组高差异再大也不会跳动，松手落点也稳定。
///
/// 基准几何取自 `SliverMultiBoxAdaptorParentData.layoutOffset`（sliver
/// 内容坐标），不取屏幕坐标：这样列表滚动后判定依然成立，也让拖到
/// 上下边缘时可以自动滚动 —— 屏幕外的分组滚进视野后再补测即可。
///
/// [itemBuilder] 构造一个分组块（组头 + 组内卡片），并把传入的
/// [dragHandle] 放到组头里。每个块会被自动包上 GlobalKey，供拖动时测量。
class TagGroupReorderSliver extends StatefulWidget {
  const TagGroupReorderSliver({
    super.key,
    required this.tags,
    required this.onReorder,
    required this.itemBuilder,
    this.headerHeight = 40,
  });

  /// 参与拖动的分组标签，按当前顺序（不含固定在最后的未分类）。
  final List<String> tags;

  /// 拖完回调：[oldIndex] 为原始下标，[newIndex] 已按「移除 oldIndex 后」
  /// 调整，与 Flutter ReorderableList 的 onReorderItem 语义一致。
  final void Function(int oldIndex, int newIndex) onReorder;

  /// 构造第 [index] 个分组块；[dragHandle] 需放进组头行内。
  final Widget Function(BuildContext context, int index,
      Widget Function(Widget child) wrapWithHandle) itemBuilder;

  /// 组头行高度，用于定位跟随手指的浮层。
  final double headerHeight;

  @override
  State<TagGroupReorderSliver> createState() => _TagGroupReorderSliverState();
}

class _TagGroupReorderSliverState extends State<TagGroupReorderSliver> {
  final Map<String, GlobalKey> _keys = {};

  /// 每个分组在 sliver 内容坐标系里的顶边 / 高度。只测已经布局出来的
  /// 分组；屏幕外的先空着，拖到边缘自动滚进来后再补测。
  final Map<String, double> _baseTops = {};
  final Map<String, double> _baseHeights = {};

  /// sliver 内容原点在屏幕上的 y（对应 [_startScrollOffset] 那一刻）。
  double? _originScreenY;
  double? _startScrollOffset;
  ScrollPosition? _scrollPosition;
  double _viewportTop = 0;
  double _viewportBottom = 0;

  Offset _pointer = Offset.zero;
  int? _draggingIndex;
  int? _insertIndex;
  OverlayEntry? _overlay;

  Timer? _autoScrollTimer;
  double _autoScrollSpeed = 0;

  /// 手指离视口上下边缘多近开始自动滚，以及每 16ms 滚多少。
  static const double _edgeZone = 72;
  static const int _autoScrollTickMs = 16;

  GlobalKey _keyFor(String tag) => _keys.putIfAbsent(tag, () => GlobalKey());

  @override
  void dispose() {
    _stopAutoScroll();
    _overlay?.remove();
    _overlay?.dispose();
    _overlay = null;
    super.dispose();
  }

  /// 补测当前已经布局出来的分组。
  ///
  /// `KeyedSubtree` 挂在 Transform / Opacity 内层，parentData 要往外找
  /// 到 SliverList 直接 child 那层，才是 [SliverMultiBoxAdaptorParentData]。
  /// 它的 layoutOffset 不随滚动、也不随让位动画变化，正是稳定的基准。
  void _measureVisible() {
    for (final tag in widget.tags) {
      if (_baseTops.containsKey(tag)) continue;
      RenderObject? ro = _keys[tag]?.currentContext?.findRenderObject();
      while (ro != null && ro.parentData is! SliverMultiBoxAdaptorParentData) {
        ro = ro.parent;
      }
      if (ro is! RenderBox || !ro.attached || !ro.hasSize) continue;
      final data = ro.parentData;
      if (data is! SliverMultiBoxAdaptorParentData) continue;
      final layoutOffset = data.layoutOffset;
      if (layoutOffset == null) continue;
      _baseTops[tag] = layoutOffset;
      _baseHeights[tag] = ro.size.height;
    }
  }

  /// 还没滚进视野的分组，让位动画先用已知分组的平均高度兜底。
  double get _fallbackHeight {
    if (_baseHeights.isEmpty) return widget.headerHeight + 72;
    return _baseHeights.values.reduce((a, b) => a + b) /
        _baseHeights.length;
  }

  void _startDrag(int index, Offset globalPosition) {
    if (_draggingIndex != null || index >= widget.tags.length) return;
    final scrollable = Scrollable.maybeOf(context);
    final viewport = scrollable?.context.findRenderObject();
    if (viewport is! RenderBox) return;
    final viewportTopLeft = viewport.localToGlobal(Offset.zero);
    _viewportTop = viewportTopLeft.dy;
    _viewportBottom = viewportTopLeft.dy + viewport.size.height;
    _scrollPosition = scrollable?.position;

    _baseTops.clear();
    _baseHeights.clear();
    _measureVisible();

    final draggedTag = widget.tags[index];
    final top = _baseTops[draggedTag];
    if (top == null) return; // 被拖的组自己必须看得见

    // 此刻还没有让位平移，localToGlobal 拿到的就是原始屏幕位置。
    final draggedBox = _keys[draggedTag]?.currentContext?.findRenderObject();
    if (draggedBox is! RenderBox) return;
    _originScreenY = draggedBox.localToGlobal(Offset.zero).dy - top;
    _startScrollOffset = _scrollPosition?.pixels ?? 0;

    _pointer = globalPosition;
    setState(() {
      _draggingIndex = index;
      _insertIndex = index;
    });
    _overlay = OverlayEntry(builder: _buildDragOverlay);
    Overlay.of(context).insert(_overlay!);
    _updateAutoScrollSpeed();
  }

  void _updateDrag(Offset globalPosition) {
    if (_draggingIndex == null) return;
    _pointer = globalPosition;
    _measureVisible();
    _recomputeInsert();
    _updateAutoScrollSpeed();
    _overlay?.markNeedsBuild();
  }

  /// 手指的屏幕 y 换算成 sliver 内容坐标：内容原点随滚动上移，
  /// 所以要补上相对拖动开始时多滚出去的那段距离。
  double _fingerContentY() {
    final origin = _originScreenY;
    if (origin == null) return _pointer.dy;
    final start = _startScrollOffset ?? 0;
    final now = _scrollPosition?.pixels ?? 0;
    return _pointer.dy - origin + (now - start);
  }

  void _recomputeInsert() {
    if (_draggingIndex == null) return;
    final fingerY = _fingerContentY();
    var insert = 0;
    double? prevTop;
    double? prevHeight;
    for (var i = 0; i < widget.tags.length; i++) {
      final tag = widget.tags[i];
      var top = _baseTops[tag];
      var height = _baseHeights[tag];
      if (top == null || height == null) {
        // 还没滚进视野的组按上一个已知组推算；滚进来后会被真实值替换。
        if (prevTop == null || prevHeight == null) continue;
        top = prevTop + prevHeight;
        height = prevHeight;
      }
      prevTop = top;
      prevHeight = height;
      if (fingerY > top + height / 2) insert = i + 1;
    }
    if (insert != _insertIndex) setState(() => _insertIndex = insert);
  }

  void _updateAutoScrollSpeed() {
    final y = _pointer.dy;
    var speed = 0.0;
    if (y < _viewportTop + _edgeZone) {
      final depth = (_viewportTop + _edgeZone - y).clamp(0.0, _edgeZone);
      speed = -(4 + 12 * depth / _edgeZone);
    } else if (y > _viewportBottom - _edgeZone) {
      final depth = (y - (_viewportBottom - _edgeZone)).clamp(0.0, _edgeZone);
      speed = 4 + 12 * depth / _edgeZone;
    }
    if (speed == 0) {
      _stopAutoScroll();
      return;
    }
    _autoScrollSpeed = speed;
    _autoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: _autoScrollTickMs),
      (_) => _tickAutoScroll(),
    );
  }

  void _tickAutoScroll() {
    final position = _scrollPosition;
    if (position == null || position.context.notificationContext == null) {
      _stopAutoScroll();
      return;
    }
    final before = position.pixels;
    final after = (before + _autoScrollSpeed).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (after == before) return; // 已到顶 / 到底
    position.jumpTo(after);
    _measureVisible();
    _recomputeInsert();
    _overlay?.markNeedsBuild();
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollSpeed = 0;
  }

  void _endDrag() {
    final index = _draggingIndex;
    final insert = _insertIndex;
    _stopAutoScroll();
    _overlay?.remove();
    _overlay?.dispose();
    _overlay = null;
    _scrollPosition = null;
    _originScreenY = null;
    _startScrollOffset = null;
    _baseTops.clear();
    _baseHeights.clear();
    setState(() {
      _draggingIndex = null;
      _insertIndex = null;
    });
    if (index == null || insert == null) return;
    if (insert == index || insert == index + 1) return;
    var newIndex = insert;
    if (newIndex > index) newIndex -= 1;
    widget.onReorder(index, newIndex);
  }

  Widget _buildDragOverlay(BuildContext context) {
    final index = _draggingIndex;
    if (index == null || index >= widget.tags.length) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Positioned(
      left: _pointer.dx - 12,
      top: _pointer.dy - widget.headerHeight / 2,
      child: IgnorePointer(
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(10),
          color: theme.colorScheme.surface,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 220),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.drag_indicator,
                  size: 18,
                  color: theme.colorScheme.outlineVariant,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    widget.tags[index],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final heights = [
      for (final tag in widget.tags) _baseHeights[tag] ?? _fallbackHeight,
    ];
    final offsets = _draggingIndex == null
        ? List<double>.filled(widget.tags.length, 0)
        : computeTagGroupOffsets(
            heights: heights,
            draggingIndex: _draggingIndex!,
            insertIndex: _insertIndex ?? 0,
          );
    return SliverList.builder(
      itemCount: widget.tags.length,
      itemBuilder: (context, index) {
        final tag = widget.tags[index];
        Widget wrapWithHandle(Widget child) => GroupDragHandle(
              onStart: (position) => _startDrag(index, position),
              onUpdate: _updateDrag,
              onEnd: _endDrag,
              keepAlive: index == _draggingIndex,
              child: child,
            );
        final child = widget.itemBuilder(context, index, wrapWithHandle);
        return TweenAnimationBuilder<double>(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          tween: Tween<double>(end: offsets[index]),
          builder: (context, value, child) => Transform.translate(
            offset: Offset(0, value),
            child: child,
          ),
          child: Opacity(
            opacity: index == _draggingIndex ? 0.25 : 1,
            child: KeyedSubtree(key: _keyFor(tag), child: child),
          ),
        );
      },
    );
  }
}
