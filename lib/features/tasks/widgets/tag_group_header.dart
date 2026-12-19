import 'package:material_ui/material_ui.dart';

/// 按标签分组时的组头：标签名；未分类用灰色竖条区分。
///
/// 「全部待办」和首页 / 收件箱的列表共用这一个组头，样式保持一致。
/// 分组顺序支持长按拖动：传了 [dragIndex] 时整行挂上拖拽监听并显示拖动手柄；
/// 传了 [wrapWithHandle] 时用它把整行包成拖拽把手（新的拖拽实现，
/// 不受组高差异影响）。
class TagGroupHeader extends StatelessWidget {
  const TagGroupHeader({
    super.key,
    required this.tag,
    this.dragIndex,
    this.wrapWithHandle,
  });

  /// 标签名；null 或空串表示「未分类」。
  final String? tag;

  /// 在可排序分组列表里的下标；null 表示这个分组不能拖（如未分类）。
  final int? dragIndex;

  /// 把整个组头行包成拖拽把手（见 TagGroupReorderSliver）。
  /// 传了就不再走 ReorderableList 的内置监听——后者在组高差异大时会跳动。
  final Widget Function(Widget child)? wrapWithHandle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final untagged = (tag ?? '').trim().isEmpty;
    final label = untagged ? '未分类' : tag!;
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
          if (wrapWithHandle == null && dragIndex != null)
            Icon(
              Icons.drag_indicator,
              size: 18,
              color: scheme.outlineVariant,
            ),
        ],
      ),
    );
    if (wrapWithHandle != null) return wrapWithHandle!(header);
    if (dragIndex == null) return header;
    return ReorderableDelayedDragStartListener(
      index: dragIndex!,
      child: header,
    );
  }
}
