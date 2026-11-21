import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/task_sort.dart';

/// 排序方式对应的图标：时间和紧急程度用「钟 / 旗」，自定义用上下箭头表示
/// 「顺序可以调」——不用拖动把手那个点阵，免得和卡片上的拖拽图标撞脸。
IconData _iconFor(TaskSortMode mode) {
  switch (mode) {
    case TaskSortMode.dueDate:
      return Icons.schedule;
    case TaskSortMode.priority:
      return Icons.flag_outlined;
    case TaskSortMode.custom:
      return Icons.swap_vert;
  }
}

/// 列表右上角的排序入口：点开选「时间 / 紧急程度 / 自定义」。
///
/// 图标跟着当前排序方式变，非自定义时染成主题色——列表顺序被改过这件事，
/// 不用点开菜单也能一眼看到。排序方式全局只有一份，三个列表页共用。
class TaskSortButton extends ConsumerWidget {
  const TaskSortButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final mode = ref.watch(taskSortProvider);

    return PopupMenuButton<TaskSortMode>(
      tooltip: '排序：${mode.label}',
      initialValue: mode,
      position: PopupMenuPosition.under,
      color: theme.colorScheme.surface,
      // 选中即生效并落盘，不弹底部提示条：菜单里的勾已经说明当前用的是哪种，
      // 列表顺序的变化本身就够直观了。
      onSelected: (value) => ref.read(taskSortProvider.notifier).select(value),
      itemBuilder: (context) => [
        for (final option in TaskSortMode.values)
          PopupMenuItem<TaskSortMode>(
            value: option,
            // 两行（名称 + 一句话说明），比纯文字更省得猜「时间排序」到底按什么排。
            height: 62,
            child: _SortOptionTile(
              mode: option,
              selected: option == mode,
            ),
          ),
      ],
      // 和首页顶栏那几个图标按钮对齐：同样的 8/4 内边距、20dp 图标。
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Icon(
          _iconFor(mode),
          size: 20,
          color: mode.manual
              ? theme.colorScheme.onSurfaceVariant
              : theme.colorScheme.primary,
        ),
      ),
    );
  }
}

/// 菜单里的一行：名称 + 说明；当前生效的那一行打勾并加重。
class _SortOptionTile extends StatelessWidget {
  const _SortOptionTile({required this.mode, required this.selected});

  final TaskSortMode mode;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // 固定宽度：PopupMenu 会按内容做 IntrinsicWidth，两层文字给个明确宽度
    // 比让它自己去猜稳当（说明文字也不会把菜单撑到屏幕外）。
    return SizedBox(
      width: 224,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                _iconFor(mode),
                size: 18,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Text(
                mode.label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 6),
                Icon(Icons.check, size: 16, color: scheme.primary),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Text(
              mode.hint,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
