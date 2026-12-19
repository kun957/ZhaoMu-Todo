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
class GroupDragHandle extends StatelessWidget {
  const GroupDragHandle({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.child,
  });

  final void Function(Offset globalPosition) onStart;
  final void Function(Offset globalPosition) onUpdate;
  final VoidCallback onEnd;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (details) => onStart(details.globalPosition),
      onLongPressMoveUpdate: (details) => onUpdate(details.globalPosition),
      onLongPressEnd: (_) => onEnd(),
      child: child,
    );
  }
}

/// 可长按拖动排序的分组 sliver。
///
/// 与 Flutter 的 ReorderableList 不同：**只按组头这一行判定落点**，
/// 让位动画用被拖组的实际高度，各组的基准几何在拖动开始时一次性测好、
/// 全程不变。组高差异再大也不会跳动，松手落点也稳定。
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

  List<double> _baseTops = const [];
  List<double> _baseHeights = const [];
  Offset _pointer = Offset.zero;
  int? _draggingIndex;
  int? _insertIndex;
  OverlayEntry? _overlay;

  GlobalKey _keyFor(String tag) => _keys.putIfAbsent(tag, () => GlobalKey());

  @override
  void dispose() {
    _overlay?.remove();
    _overlay?.dispose();
    _overlay = null;
    super.dispose();
  }

  void _startDrag(int index, Offset globalPosition) {
    if (_draggingIndex != null) return;
    final tops = <double>[];
    final heights = <double>[];
    for (final tag in widget.tags) {
      final renderObject = _keys[tag]?.currentContext?.findRenderObject();
      if (renderObject is! RenderBox) return;
      tops.add(renderObject.localToGlobal(Offset.zero).dy);
      heights.add(renderObject.size.height);
    }
    if (index >= heights.length) return;

    _baseTops = tops;
    _baseHeights = heights;
    _pointer = globalPosition;
    setState(() {
      _draggingIndex = index;
      _insertIndex = index;
    });
    _overlay = OverlayEntry(builder: _buildDragOverlay);
    Overlay.of(context).insert(_overlay!);
  }

  void _updateDrag(Offset globalPosition) {
    final index = _draggingIndex;
    if (index == null) return;
    final insert = computeTagGroupInsertIndex(
      tops: _baseTops,
      heights: _baseHeights,
      fingerY: globalPosition.dy,
    );
    _pointer = globalPosition;
    if (insert != _insertIndex) {
      setState(() => _insertIndex = insert);
    }
    _overlay?.markNeedsBuild();
  }

  void _endDrag() {
    final index = _draggingIndex;
    final insert = _insertIndex;
    _overlay?.remove();
    _overlay?.dispose();
    _overlay = null;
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
    final offsets = _draggingIndex == null
        ? List<double>.filled(widget.tags.length, 0)
        : computeTagGroupOffsets(
            heights: _baseHeights,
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
