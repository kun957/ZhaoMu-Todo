// 拖窗口用 window_manager 的 legacy 兼容层（native API 稳定后再迁），
// 和 core/desktop_shell.dart 的处理保持一致。
// ignore_for_file: deprecated_member_use

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart' show windowManager;

import '../../core/day.dart';
import '../../core/desktop_shell.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import 'task_providers.dart';

/// 桌面端「悬浮小窗」里的那张卡片。
///
/// 窗口本身由 [DesktopShell.setFloating] 改成无边框、置顶、不占任务栏；
/// 这里只负责画内容：今天 + 逾期的未完成待办，点圆圈直接完成，
/// 点标题回主窗口并跳到那一天。
///
/// 布局刻意做得紧凑：一屏能看 5~6 条，多的可以滚。拖动顶部标题行可以挪窗口。
class FloatingCard extends ConsumerWidget {
  const FloatingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final dayTasks =
        ref.watch(dayTasksProvider(today)).valueOrNull ?? const <Task>[];
    final overdue =
        ref.watch(overdueTasksProvider).valueOrNull ?? const <Task>[];
    // 逾期在前、今天在后（两条流各自已排好序）；已完成的撤掉，
    // 小窗只保留「还需要做」的，和 Android 那个小组件保持一致。
    final tasks = <Task>[...overdue, ...dayTasks]
        .where((task) => !task.done && !task.deleted)
        .toList();

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: Column(
        children: [
          _Header(today: today),
          Expanded(
            child: tasks.isEmpty
                ? const _EmptyHint()
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 2, bottom: 6),
                    itemCount: tasks.length,
                    itemBuilder: (context, index) {
                      final task = tasks[index];
                      final due = task.dueAt;
                      final overdue =
                          due != null && startOfDay(due).isBefore(today);
                      return _TaskRow(task: task, overdue: overdue);
                    },
                  ),
          ),
          _Footer(count: tasks.length),
        ],
      ),
    );
  }
}

/// 顶部标题行：既是「今天 · 12月5日 周五」，也是窗口的拖动把手。
class _Header extends StatelessWidget {
  const _Header({required this.today});

  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // 无边框窗口没有系统标题栏，拖动得靠这个（window_manager 直接转给系统）。
      onPanStart: (_) => windowManager.startDragging(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 6, 2),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '今天',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                headerDateLabel(today),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            IconButton(
              tooltip: '还原成正常窗口',
              onPressed: () => DesktopShell.instance.setFloating(false),
              icon: const Icon(Icons.open_in_full, size: 17),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}

/// 一条待办：空心圆（点 = 完成）+ 标题（点 = 回主窗口那一天）。
class _TaskRow extends ConsumerWidget {
  const _TaskRow({required this.task, required this.overdue});

  final Task task;
  final bool overdue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => _openDay(ref),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        child: Row(
          children: [
            IconButton(
              tooltip: '完成',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              icon: Icon(
                Icons.radio_button_unchecked,
                size: 19,
                color: priorityColor(task.priority),
              ),
              onPressed: () => ref.read(taskRepositoryProvider).toggle(task),
            ),
            Expanded(
              child: Text(
                task.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.3,
                  color: overdue ? theme.colorScheme.error : null,
                ),
              ),
            ),
            if (overdue)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(
                  '逾期',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 回主窗口，并把首页切到这条任务所在的那一天。
  void _openDay(WidgetRef ref) {
    ref.read(homeTabProvider.notifier).state = 0;
    ref.read(todayProvider.notifier).state = startOfDay(DateTime.now());
    ref.read(selectedDateProvider.notifier).state =
        startOfDay(task.dueAt ?? DateTime.now());
    DesktopShell.instance.setFloating(false);
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.check_circle_outline,
              size: 30,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 8),
            Text(
              '今天没有待办',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: Text(
          count == 0 ? '拖动顶部可以挪动位置' : '共 $count 条 · 点圆圈完成，点标题回到那天',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
