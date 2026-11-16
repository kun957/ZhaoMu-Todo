import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import 'all_tasks_page.dart';
import 'date_strip.dart';
import 'inbox_page.dart';
import 'task_providers.dart';
import 'widgets/quick_add_bar.dart';
import 'widgets/task_list_view.dart';

/// 首页：日期条 + 选中那天的任务。
///
/// 「今天」「明天」不再是两个 tab——底部只留一个首页，
/// 想看哪天就点日期条上的哪天。
class DayPage extends ConsumerWidget {
  const DayPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final asyncTasks = ref.watch(dayTasksProvider(selected));
    final inboxCount = ref.watch(inboxTasksProvider).valueOrNull?.length ?? 0;

    final title = _titleFor(selected, today);
    final pendingCount = asyncTasks.maybeWhen(
      data: (tasks) => tasks.where((t) => !t.done).length,
      orElse: () => null,
    );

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
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: theme.textTheme.headlineMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              headerDateLabel(selected),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (pendingCount != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Text(
                            pendingCount == 0 ? '已清空' : '待办 $pendingCount',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      _AllTasksButton(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const AllTasksPage(),
                          ),
                        ),
                      ),
                      _InboxButton(
                        count: inboxCount,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const InboxPage(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const DateStrip(),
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
                    data: (tasks) => TaskListView(
                      tasks: tasks,
                      today: today,
                      emptyTitle:
                          isSameDay(selected, today) ? '这一天是空的' : '这天还没有安排',
                      emptyHint: '留白也是一种安排，或者现在就加一条',
                    ),
                  ),
                ),
                QuickAddBar(
                  dueAt: selected,
                  hint: '为$title添加任务，回车即可',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _titleFor(DateTime selected, DateTime today) {
    if (isSameDay(selected, today)) return '今天';
    if (isSameDay(selected, addDays(today, 1))) return '明天';
    if (isSameDay(selected, addDays(today, -1))) return '昨天';
    return '${selected.month}月${selected.day}日';
  }
}

/// 「全部待办」入口：一屏看完所有未完成的。
class _AllTasksButton extends StatelessWidget {
  const _AllTasksButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: '全部待办',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Icon(
            Icons.format_list_bulleted,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// 收件箱入口：没安排日期的任务都在这儿，带数量角标。
class _InboxButton extends StatelessWidget {
  const _InboxButton({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: '收件箱',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.inbox_outlined,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              if (count > 0) ...[
                const SizedBox(width: 4),
                Text(
                  '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
