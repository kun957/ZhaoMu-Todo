import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../data/database.dart';
import 'task_providers.dart';
import 'widgets/quick_add_bar.dart';
import 'widgets/task_tile.dart';

/// 三种视图共用同一个页面骨架，差别只在数据源与文案。
enum TaskViewMode { today, tomorrow, all }

/// 任务列表页：手机上是单列，桌面上会自动收窄居中，不做两套 UI。
class TaskListPage extends ConsumerWidget {
  const TaskListPage({super.key, required this.mode});

  final TaskViewMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final theme = Theme.of(context);

    final asyncTasks = switch (mode) {
      TaskViewMode.today => ref.watch(dayTasksProvider(0)),
      TaskViewMode.tomorrow => ref.watch(dayTasksProvider(1)),
      TaskViewMode.all => ref.watch(allTasksProvider),
    };

    final (title, subtitle, addHint, dueAt) = switch (mode) {
      TaskViewMode.today => (
          '今天',
          headerDateLabel(today),
          '添加今天的任务，回车即可',
          today,
        ),
      TaskViewMode.tomorrow => (
          '明天',
          headerDateLabel(addDays(today, 1)),
          '为明天先排上几件事',
          addDays(today, 1),
        ),
      TaskViewMode.all => (
          '全部',
          '按日期排列，收件箱在最前',
          '丢进收件箱，稍后再安排',
          null,
        ),
    };

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      asyncTasks.maybeWhen(
                        data: (tasks) {
                          final left = tasks.where((t) => !t.done).length;
                          return Text(
                            left == 0 ? '已清空' : '待办 $left',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          );
                        },
                        orElse: () => const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: asyncTasks.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (error, _) => Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text('数据读取失败：$error'),
                      ),
                    ),
                    data: (tasks) => _TaskListView(
                      tasks: tasks,
                      mode: mode,
                      today: today,
                    ),
                  ),
                ),
                QuickAddBar(dueAt: dueAt, hint: addHint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskListView extends ConsumerWidget {
  const _TaskListView({
    required this.tasks,
    required this.mode,
    required this.today,
  });

  final List<Task> tasks;
  final TaskViewMode mode;
  final DateTime today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tasks.isEmpty) {
      return EmptyTasks(
        title: mode == TaskViewMode.all ? '还什么都没有' : '这一天是空的',
        hint: mode == TaskViewMode.all ? '在下方输入框写下第一件事吧' : '留白也是一种安排，或者现在就加一条',
      );
    }

    final pending = tasks.where((t) => !t.done).toList();
    final done = tasks.where((t) => t.done).toList();
    final repository = ref.read(taskRepositoryProvider);
    final wide = MediaQuery.sizeOf(context).width >= 900;

    return CustomScrollView(
      slivers: [
        if (pending.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Text('全部完成，休息一下 ☕'),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            // 「全部」视图按日期排序，跨日拖拽没有意义，因此关闭拖拽。
            sliver: mode == TaskViewMode.all
                ? SliverList.builder(
                    itemCount: pending.length,
                    itemBuilder: (context, index) => TaskTile(
                      key: ValueKey(pending[index].id),
                      task: pending[index],
                      today: today,
                      onToggle: () => repository.toggle(pending[index]),
                      onTap: () => openTaskEditor(context, pending[index]),
                    ),
                  )
                : SliverReorderableList(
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
