import 'package:material_ui/material_ui.dart';

/// 按标签分组时的组头：标签名；未分类用灰色竖条区分。
///
/// 「全部待办」和首页 / 收件箱的列表共用这一个组头，样式保持一致。
/// 分组顺序支持长按拖动：传了 [dragIndex] 时整行挂上拖拽监听并显示拖动手柄；
/// 传了 [wrapWithHandle] 时用它把整行包成拖拽把手（新的拖拽实现，
/// 不受组高差异影响）。
///
/// 传了 [onToggle] 时这一组可以折叠：整行可点，右侧多一个箭头，
/// 收起后箭头朝右并补上组内条数（[count]）——收起来之后还得看得见
/// 里面有几条，不然只能一组组点开试。
class TagGroupHeader extends StatelessWidget {
  const TagGroupHeader({
    super.key,
    required this.tag,
    this.dragIndex,
    this.wrapWithHandle,
    this.collapsed = false,
    this.count,
    this.onToggle,
  });

  /// 标签名；null 或空串表示「未分类」。
  final String? tag;

  /// 在可排序分组列表里的下标；null 表示这个分组不能拖（如未分类）。
  final int? dragIndex;

  /// 把整个组头行包成拖拽把手（见 TagGroupReorderSliver）。
  /// 传了就不再走 ReorderableList 的内置监听——后者在组高差异大时会跳动。
  final Widget Function(Widget child)? wrapWithHandle;

  /// 这一组现在是不是收着的。
  final bool collapsed;

  /// 组内待办条数，只在收起时显示。
  final int? count;

  /// 点组头收起 / 展开；null 表示这一组不提供折叠。
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final untagged = (tag ?? '').trim().isEmpty;
    final label = untagged ? '未分类' : tag!;
    final collapsible = onToggle != null;
    final count = this.count ?? 0;

    Widget header = Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: untagged ? scheme.outlineVariant : scheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: untagged ? scheme.onSurfaceVariant : scheme.onSurface,
              ),
            ),
          ),
          // 收起时补上条数：这一组看不见内容了，至少知道里面压着几条。
          if (collapsible && collapsed && count > 0) ...[
            Text(
              '$count 项',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 2),
          ],
          if (collapsible)
            AnimatedRotation(
              turns: collapsed ? -0.25 : 0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: Icon(
                Icons.keyboard_arrow_down,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
            ),
          if (wrapWithHandle == null && dragIndex != null)
            Icon(
              Icons.drag_indicator,
              size: 18,
              color: scheme.outlineVariant,
            ),
        ],
      ),
    );
    // 整行都是折叠的点击区域：组头本来就只有这一行高，
    // 只让箭头可点的话手指得瞄得很准。
    if (collapsible) {
      header = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        child: header,
      );
    }
    if (wrapWithHandle != null) return wrapWithHandle!(header);
    if (dragIndex == null) return header;
    return ReorderableDelayedDragStartListener(
      index: dragIndex!,
      child: header,
    );
  }
}