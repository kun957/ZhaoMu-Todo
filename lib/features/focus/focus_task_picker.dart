import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../data/database.dart';
import '../tasks/task_providers.dart';
import 'focus_providers.dart';

/// 「轻触选择专注事件」：把这一轮专注关联到某件待办上。
///
/// 用底部弹层而不是整页，是为了保持「专注」这件事本身不被打断 ——
/// 选完立刻回到计时界面，不用多一次返回。
Future<void> showFocusTaskPicker(BuildContext context, WidgetRef ref) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _FocusTaskPickerSheet(),
  );
}

class _FocusTaskPickerSheet extends ConsumerWidget {
  const _FocusTaskPickerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(pomodoroProvider);
    final linked = state.linkedTask;

    // 未完成的任务按截止日期排好；今天到期的排在最前面更好找
    final tasks = ref.watch(openTasksProvider).valueOrNull ?? const <Task>[];
    final today = ref.watch(todayProvider);

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.link_rounded, size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '选择本轮要专注的事件',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (linked != null)
                    TextButton(
                      onPressed: () {
                        ref.read(pomodoroProvider.notifier).linkTask(null);
                        Navigator.of(context).pop();
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.onSurfaceVariant,
                      ),
                      child: const Text('取消关联'),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                '关联之后，这一轮专注会记在对应任务名下',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: tasks.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 36, 20, 40),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.playlist_add_check,
                            size: 44,
                            color: scheme.outlineVariant,
                          ),
                          const SizedBox(height: 10),
                          Text('没有未完成的待办', style: theme.textTheme.titleMedium),
                          const SizedBox(height: 4),
                          Text(
                            '去「首页」加一条待办，就能关联到专注了',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 12),
                      itemCount: tasks.length,
                      itemBuilder: (context, index) {
                        final task = tasks[index];
                        final selected = task.id == linked?.id;
                        return _TaskRow(
                          task: task,
                          selected: selected,
                          isToday: task.dueAt != null &&
                              isSameDay(task.dueAt!, today),
                          onTap: () {
                            ref
                                .read(pomodoroProvider.notifier)
                                .linkTask(selected ? null : task);
                            Navigator.of(context).pop();
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.selected,
    required this.isToday,
    required this.onTap,
  });

  final Task task;
  final bool selected;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final due = task.dueAt;

    return ListTile(
      onTap: onTap,
      selected: selected,
      selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.35),
      leading: Icon(
        selected ? Icons.link_rounded : Icons.link_outlined,
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
      ),
      title: Text(
        task.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      subtitle: due == null
          ? const Text('收件箱')
          : Text(
              isToday ? '今天' : '${due.month} 月 ${due.day} 日',
              style: TextStyle(
                color: isToday ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: isToday ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
      trailing:
          selected ? Icon(Icons.check_circle, color: scheme.primary) : null,
    );
  }
}
