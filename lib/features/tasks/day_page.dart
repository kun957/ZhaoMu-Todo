import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/task_sort.dart';
import '../../data/sync_controller.dart';
import 'all_tasks_page.dart';
import 'bulk_move_page.dart';
import 'inbox_page.dart';
import 'task_providers.dart';
import 'widgets/add_task_fab.dart';
import 'widgets/back_to_today_button.dart';
import 'widgets/catch_up_prompt.dart';
import 'widgets/quick_add_sheet.dart';
import 'widgets/task_list_view.dart';
import 'widgets/task_sort_button.dart';
import 'widgets/workload_header.dart';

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
    final sortMode = ref.watch(taskSortProvider);
    final grouping = ref.watch(taskGroupingProvider);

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
                  // 标题区收紧：字号略降、上下留白压到最小，
                  // 省出来的高度全给下面的待办列表。
                  padding: const EdgeInsets.fromLTRB(20, 6, 12, 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontSize: 26,
                                height: 1.12,
                              ),
                            ),
                            const SizedBox(height: 1),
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
                            pendingCount == 0 ? '全部完成' : '待办 $pendingCount',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      // 排序方式：时间 / 紧急程度 / 自定义，和收件箱、全部待办共用。
                      const TaskGroupButton(),
                      const TaskSortButton(),
                      _BulkMoveButton(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const BulkMovePage(),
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
                // 顶部：工作量曲线 + 日期条，下拉展开工作量热力图
                const WorkloadHeader(),
                // 新的一天：昨天没做完的提示。有内容时占一块位置、处理完自己收起，
                // 列表跟着上下移动，而不是被浮层盖住第一条待办。
                const AnimatedSize(
                  duration: Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: CatchUpPrompt(),
                ),
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: asyncTasks.when(
                          loading: () =>
                              const Center(child: CircularProgressIndicator()),
                          error: (error, _) => Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text('数据读取失败：$error'),
                            ),
                          ),
                          data: (tasks) => RefreshIndicator(
                            // 下拉手动同步一次。前台一直挂着时想看另一台设备
                            // 刚加的任务，不用切后台；也刻意不给服务器加常驻
                            // 轮询——这是唯一「想立刻看到」的入口。
                            onRefresh: () => ref
                                .read(syncControllerProvider.notifier)
                                .syncNow(),
                            child: TaskListView(
                              tasks: tasks,
                              sortMode: sortMode,
                              groupByTag: grouping == TaskGrouping.tag,
                              // 能拖哪里由排序方式和分组决定：紧急程度下只能
                              // 在同一优先级组内拖，标签分组+自定义按标签组
                              // 各组内可拖，时间排序下不可拖。
                              allowReorder: true,
                              emptyTitle: isSameDay(selected, today)
                                  ? '这一天是空的'
                                  : '这天还没有安排',
                              emptyHint: '留白也是一种安排，或者点右下角的 + 加一条',
                            ),
                          ),
                        ),
                      ),
                      // 滑到别的周（或点到别的日期）之后，左下角浮出「回到今天」，
                      // 省掉一路滑回去的麻烦；右下角留给新增按钮。
                      Positioned(
                        left: 16,
                        bottom: 16,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: (child, animation) =>
                              ScaleTransition(
                            scale: animation,
                            child: FadeTransition(
                              opacity: animation,
                              child: child,
                            ),
                          ),
                          child: isSameDay(selected, today)
                              ? const SizedBox.shrink()
                              : BackToTodayButton(
                                  key: const ValueKey('back_to_today'),
                                  onTap: () => ref
                                      .read(selectedDateProvider.notifier)
                                      .state = today,
                                ),
                        ),
                      ),
                      // 新增任务：右下角圆钮，点开快速添加面板。
                      Positioned(
                        right: 16,
                        bottom: 16,
                        child: AddTaskFab(
                          onTap: () => showQuickAddSheet(
                            context,
                            dueAt: selected,
                            hint: '为$title添加任务',
                          ),
                        ),
                      ),
                    ],
                  ),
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

/// 「批量移动」入口：多选日期，把那些天的待办整批挪到指定日期。
class _BulkMoveButton extends StatelessWidget {
  const _BulkMoveButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: '批量移动',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Icon(
            Icons.drive_file_move_outlined,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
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
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
