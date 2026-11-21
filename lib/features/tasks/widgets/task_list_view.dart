import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/task_sort.dart';
import '../../../core/theme.dart';
import '../../../data/database.dart';
import '../../../data/task_repository.dart';
import '../task_providers.dart';
import 'task_tile.dart';

/// 任务列表：未完成的排在上面、可以拖拽调整顺序；
/// 完成的**不折叠**，直接划掉变灰、放到列表最后。
///
/// 首页、收件箱共用这一份实现，差别只在空态文案。
///
/// 列表顺序由 [sortMode] 决定，**拖动范围也跟着排序方式走**：
/// * 时间：按截止日期排，不可拖。同一天里的先后本来就是「谁先加进来」，
///   想自己排顺序请切「自定义」；
/// * 紧急程度：按 高 / 中 / 低 分组，**只能在同一组内拖**（组与组之间有
///   标题隔开，拖出去会弹回），结果存在 `priorityRank` 里；
/// * 自定义：整列随便拖，结果存在 `sortOrder` 里。
///
/// 两种手动顺序分开存，所以「紧急程度里拖」不会弄乱「自定义」，
/// 反过来也不会。
class TaskListView extends ConsumerWidget {
  const TaskListView({
    super.key,
    required this.tasks,
    this.sortMode = TaskSortMode.custom,
    this.allowReorder = true,
    this.emptyTitle = '这一天是空的',
    this.emptyHint = '留白也是一种安排，或者现在就加一条',
    this.allDoneText = '全部完成，休息一下 ☕',
  });

  final List<Task> tasks;

  /// 当前排序方式，由页面从 [taskSortProvider] 读出来传进来。
  final TaskSortMode sortMode;

  /// 页面是否允许拖动。时间排序下即使传 true 也不会启用——
  /// 具体能拖哪里由 [sortMode] 决定。
  final bool allowReorder;

  final String emptyTitle;
  final String emptyHint;
  final String allDoneText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tasks.isEmpty) {
      return EmptyTasks(title: emptyTitle, hint: emptyHint);
    }

    // 先整体排一次序，再按完成状态拆成两段：未完成在前，已完成沉底。
    final sorted = sortedTasks(tasks, sortMode);
    final pending = <Task>[
      for (final task in sorted)
        if (!task.done) task,
    ];
    final done = <Task>[
      for (final task in sorted)
        if (task.done) task,
    ];
    // 时间排序没有可拖的「组」：同日先后由加入时间决定。
    final canReorder = allowReorder && sortMode != TaskSortMode.dueDate;

    final repository = ref.read(taskRepositoryProvider);
    final wide = MediaQuery.sizeOf(context).width >= 900;

    // 已完成里可能有刚勾掉的那条，会跨过「未完成」区域掉到后面：
    // 用 AnimatedList 做一次插入动画，让人知道它去哪儿了，而不是凭空消失。
    return CustomScrollView(
      slivers: [
        if (pending.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Text(allDoneText),
            ),
          )
        else if (sortMode == TaskSortMode.priority)
          ..._prioritySlivers(pending, repository, canReorder, wide)
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: canReorder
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
                          showDragHandle: wide,
                          dragIndex: index,
                          onToggle: () => repository.toggle(task),
                          onTap: () => openTaskEditor(context, task),
                          onDelete: () => repository.softDelete(task.id),
                        ),
                      );
                    },
                  )
                : SliverList.builder(
                    itemCount: pending.length,
                    itemBuilder: (context, index) => TaskTile(
                      key: ValueKey(pending[index].id),
                      task: pending[index],
                      onToggle: () => repository.toggle(pending[index]),
                      onTap: () => openTaskEditor(context, pending[index]),
                      onDelete: () => repository.softDelete(pending[index].id),
                    ),
                  ),
          ),
        if (done.isNotEmpty) ...[
          // 紧急程度下上面是 高 / 中 / 低 三个分组，已完成的再直接堆在后面
          // 会像是「低优先级」组里的一部分，所以单独标一条分隔。
          if (sortMode == TaskSortMode.priority && pending.isNotEmpty)
            const SliverToBoxAdapter(child: _DoneHeader()),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverAnimatedList(
              key: ValueKey('done_${done.map((t) => t.id).join('|')}'),
              initialItemCount: done.length,
              itemBuilder: (context, index, animation) {
                final task = done[index];
                return SizeTransition(
                  sizeFactor: animation,
                  child: FadeTransition(
                    opacity: animation,
                    child: TaskTile(
                      key: ValueKey('done_${task.id}'),
                      task: task,
                      onToggle: () => repository.toggle(task),
                      onTap: () => openTaskEditor(context, task),
                      onDelete: () => repository.softDelete(task.id),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        // 底部留出 FAB 的高度：滚到最底时最后一条不会被圆形按钮压住。
        const SliverToBoxAdapter(child: SizedBox(height: 96)),
      ],
    );
  }

  /// 紧急程度模式：按 高 / 中 / 低 拆成几段，每段一个独立的可拖列表。
  ///
  /// 分段的另一个好处是拖动天然被限制在组内——SliverReorderableList
  /// 只认识自己那一段，跨组拖会被弹回原处，不需要自己写越界判断。
  List<Widget> _prioritySlivers(
    List<Task> pending,
    TaskRepository repository,
    bool canReorder,
    bool wide,
  ) {
    final groups = <int, List<Task>>{};
    for (final task in pending) {
      groups.putIfAbsent(task.priority, () => <Task>[]).add(task);
    }
    // 只有一种优先级时不显示分组标题：列表本来就只有一组，
    // 也没有「拖出组」的问题，多一行标题反而占地方。
    final showHeaders = groups.length > 1;

    final slivers = <Widget>[];
    for (final level in const [2, 1, 0]) {
      final items = groups[level];
      if (items == null || items.isEmpty) continue;
      if (showHeaders) {
        slivers.add(
          SliverToBoxAdapter(
            key: ValueKey('priority-header-$level'),
            child: _PriorityHeader(priority: level),
          ),
        );
      }
      slivers.add(
        SliverPadding(
          key: ValueKey('priority-list-$level'),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: canReorder
              ? SliverReorderableList(
                  itemCount: items.length,
                  onReorderItem: (oldIndex, newIndex) {
                    final ids = [for (final task in items) task.id];
                    final moved = ids.removeAt(oldIndex);
                    ids.insert(newIndex, moved);
                    repository.reorderPriorityGroup(
                      priority: level,
                      orderedIds: ids,
                    );
                  },
                  itemBuilder: (context, index) {
                    final task = items[index];
                    return ReorderableDelayedDragStartListener(
                      key: ValueKey(task.id),
                      index: index,
                      child: TaskTile(
                        task: task,
                        showDragHandle: wide,
                        dragIndex: index,
                        onToggle: () => repository.toggle(task),
                        onTap: () => openTaskEditor(context, task),
                        onDelete: () => repository.softDelete(task.id),
                      ),
                    );
                  },
                )
              : SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) => TaskTile(
                    key: ValueKey(items[index].id),
                    task: items[index],
                    onToggle: () => repository.toggle(items[index]),
                    onTap: () => openTaskEditor(context, items[index]),
                    onDelete: () => repository.softDelete(items[index].id),
                  ),
                ),
        ),
      );
    }
    return slivers;
  }
}

/// 「已完成」分隔：只在紧急程度分组下面出现，色带用灰色，
/// 和上面的优先级色带区分开。
class _DoneHeader extends StatelessWidget {
  const _DoneHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: theme.colorScheme.outlineVariant,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '已完成',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 首页、收件箱在「按紧急程度」下的分组标题。
///
/// 比全部待办页的轻一档：只有一条色带和组名，不带条数——
/// 这两个页面要的是「这一组到哪儿结束」，不是统计。
class _PriorityHeader extends StatelessWidget {
  const _PriorityHeader({required this.priority});

  /// 0 低 / 1 中 / 2 高，和 [Task.priority] 一致。
  final int priority;

  String get _label {
    switch (priority) {
      case 2:
        return '高优先级';
      case 1:
        return '中优先级';
      default:
        return '低优先级';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // 左边 20 和页面标题对齐，右边 20 让标题不贴着滚动条。
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: priorityColor(priority),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _label,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
