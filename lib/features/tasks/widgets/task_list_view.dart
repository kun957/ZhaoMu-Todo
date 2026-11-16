import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/database.dart';
import '../task_providers.dart';
import 'task_tile.dart';

/// 任务列表：未完成的排在上面、可以拖拽调整顺序，已完成折叠在下方。
///
/// 首页、收件箱共用这一份实现，差别只在空态文案和是否允许拖拽。
class TaskListView extends ConsumerWidget {
  const TaskListView({
    super.key,
    required this.tasks,
    required this.today,
    this.allowReorder = true,
    this.emptyTitle = '这一天是空的',
    this.emptyHint = '留白也是一种安排，或者现在就加一条',
    this.allDoneText = '全部完成，休息一下 ☕',
  });

  final List<Task> tasks;
  final DateTime today;
  final bool allowReorder;
  final String emptyTitle;
  final String emptyHint;
  final String allDoneText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tasks.isEmpty) {
      return EmptyTasks(title: emptyTitle, hint: emptyHint);
    }

    final pending = tasks.where((t) => !t.done).toList();
    final done = tasks.where((t) => t.done).toList();
    final repository = ref.read(taskRepositoryProvider);
    final wide = MediaQuery.sizeOf(context).width >= 900;

    return CustomScrollView(
      slivers: [
        if (pending.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Text(allDoneText),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: allowReorder
                ? SliverReorderableList(
                    itemCount: pending.length,
                    onReorderItem: (oldIndex, newIndex) {
                      final ids = pending.map((t) => t.id).toList();
                      final moved = ids.removeAt(oldIndex);
                      ids.insert(newIndex, moved);
                      repository.reorder(ids);
                    },
                    itemBuilder: (context, index) {
                      final task = pending[index];
                      return ReorderableDelayedDragStartListener(
                        key: ValueKey(task.id),
                        index: index,
                        child: TaskTile(
                          task: task,
                          today: today,
                          showDragHandle: wide,
                          dragIndex: index,
                          onToggle: () => repository.toggle(task),
                          onTap: () => openTaskEditor(context, task),
                        ),
                      );
                    },
                  )
                : SliverList.builder(
                    itemCount: pending.length,
                    itemBuilder: (context, index) => TaskTile(
                      key: ValueKey(pending[index].id),
                      task: pending[index],
                      today: today,
                      onToggle: () => repository.toggle(pending[index]),
                      onTap: () => openTaskEditor(context, pending[index]),
                    ),
                  ),
          ),
        if (done.isNotEmpty)
          SliverToBoxAdapter(
            child: _DoneSection(tasks: done, today: today),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}

/// 已完成区域默认折叠，避免占满视线，但随时可以回看。
class _DoneSection extends ConsumerWidget {
  const _DoneSection({required this.tasks, required this.today});

  final List<Task> tasks;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final repository = ref.read(taskRepositoryProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(horizontal: 4),
          childrenPadding: EdgeInsets.zero,
          title: Text(
            '已完成 · ${tasks.length}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          children: [
            for (final task in tasks)
              TaskTile(
                key: ValueKey('done_${task.id}'),
                task: task,
                today: today,
                onToggle: () => repository.toggle(task),
                onTap: () => openTaskEditor(context, task),
              ),
          ],
        ),
      ),
    );
  }
}
