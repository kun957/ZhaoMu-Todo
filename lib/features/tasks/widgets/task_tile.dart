import 'package:material_ui/material_ui.dart';

import '../../../core/day.dart';
import '../../../core/theme.dart';
import '../../../data/database.dart';
import 'task_editor_sheet.dart';

/// 单条任务。点击勾选框完成，点击整行编辑，长按拖拽排序。
class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.today,
    required this.onToggle,
    required this.onTap,
    this.showDragHandle = false,
    this.dragIndex,
    this.showDue = true,
  });

  final Task task;
  final DateTime today;
  final VoidCallback onToggle;
  final VoidCallback onTap;
  final bool showDragHandle;
  final int? dragIndex;

  /// 在「全部待办」这类已经按日期分组的页面里，卡片上再显示一次日期是冗余的。
  final bool showDue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = task.done;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          // 已完成的任务整块降低存在感，视线自然落到没做完的上面
          color: done
              ? theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.45)
              : theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(kRadius),
          border: Border.all(
            color: done
                ? theme.colorScheme.outlineVariant.withValues(alpha: 0.25)
                : theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 10, 10, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  IconButton(
                    onPressed: onToggle,
                    tooltip: done ? '标记为未完成' : '标记为已完成',
                    icon: Icon(
                      done ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: done
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outline,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                            decoration:
                                done ? TextDecoration.lineThrough : null,
                            color: done
                                ? theme.colorScheme.onSurfaceVariant
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                        if (showDue ||
                            task.priority > 0 ||
                            task.recurrence.isNotEmpty ||
                            task.notes.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              if (task.priority > 0) ...[
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: priorityColor(task.priority),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              if (showDue)
                                Text(
                                  dueLabel(task.dueAt, today),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              if (task.recurrence.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.repeat,
                                  size: 12,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ],
                              if (task.notes.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.notes,
                                  size: 12,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ],
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (showDragHandle && dragIndex != null)
                    ReorderableDragStartListener(
                      index: dragIndex!,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Icon(
                          Icons.drag_indicator,
                          size: 18,
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 空白状态：区分「今天还没安排」与「全部清空」两种语气。
class EmptyTasks extends StatelessWidget {
  const EmptyTasks({super.key, required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.check_circle_outline,
            size: 56,
            color: theme.colorScheme.outlineVariant,
          ),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            hint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 打开任务编辑面板：窄屏用底部弹层，宽屏用对话框。
Future<void> openTaskEditor(BuildContext context, Task task) async {
  final wide = MediaQuery.sizeOf(context).width >= 900;
  if (wide) {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: TaskEditorPanel(task: task),
        ),
      ),
    );
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: TaskEditorPanel(task: task),
    ),
  );
}
