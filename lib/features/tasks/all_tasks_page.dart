import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../data/database.dart';
import '../../data/task_repository.dart';
import 'task_providers.dart';
import 'widgets/task_tile.dart';

/// 全部待办：一屏看完所有没做完的事，按日期分组。
///
/// 和首页的区别是不按天翻页——日期只作为分组标题出现，
/// 组之间留白比卡片间距大一倍，避免一排排挤成表格。
class AllTasksPage extends ConsumerWidget {
  const AllTasksPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final async = ref.watch(openTasksProvider);
    final repository = ref.read(taskRepositoryProvider);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 8, 20, 6),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back),
                        tooltip: '返回',
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '全部待办',
                              style: theme.textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              async.maybeWhen(
                                data: (tasks) => '${tasks.length} 项未完成',
                                orElse: () => '正在读取…',
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: async.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (error, _) => Center(child: Text('读取失败：$error')),
                    data: (tasks) {
                      if (tasks.isEmpty) {
                        return const EmptyTasks(
                          title: '没有未完成的事',
                          hint: '都做完了，或者还没开始记',
                        );
                      }
                      return ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                        children: _buildGroups(
                          context,
                          tasks,
                          today,
                          repository,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildGroups(
    BuildContext context,
    List<Task> tasks,
    DateTime today,
    TaskRepository repository,
  ) {
    final grouped = <DateTime?, List<Task>>{};
    for (final task in tasks) {
      final due = task.dueAt;
      final key = due == null ? null : startOfDay(due);
      grouped.putIfAbsent(key, () => <Task>[]).add(task);
    }

    final children = <Widget>[];
    final dated = grouped.keys.whereType<DateTime>().toList()..sort();

    void emitGroup(DateTime? day, List<Task> items) {
      children.add(_GroupHeader(day: day, today: today, count: items.length));
      for (final task in items) {
        children.add(
          TaskTile(
            key: ValueKey(task.id),
            task: task,
            today: today,
            showDue: false,
            onToggle: () => repository.toggle(task),
            onTap: () => openTaskEditor(context, task),
          ),
        );
      }
      children.add(const SizedBox(height: 18));
    }

    for (final day in dated) {
      emitGroup(day, grouped[day]!);
    }
    final undated = grouped[null];
    if (undated != null) {
      emitGroup(null, undated);
    }
    return children;
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.day,
    required this.today,
    required this.count,
  });

  final DateTime? day;
  final DateTime today;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = day;
    final String label;
    if (date == null) {
      label = '无日期';
    } else if (isSameDay(date, today)) {
      label = '今天 · ${headerDateLabel(date)}';
    } else if (isSameDay(date, addDays(today, 1))) {
      label = '明天 · ${headerDateLabel(date)}';
    } else if (date.isBefore(today)) {
      label = '${headerDateLabel(date)} · 已过期';
    } else {
      label = headerDateLabel(date);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
      child: Row(
        children: [
          Text(
            label,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const Spacer(),
          Text(
            '$count 项',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
