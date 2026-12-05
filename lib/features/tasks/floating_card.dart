// 拖窗口用 window_manager 的 legacy 兼容层（native API 稳定后再迁），
// 和 core/desktop_shell.dart 的处理保持一致。
// ignore_for_file: deprecated_member_use

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart' show windowManager;

import '../../core/day.dart';
import '../../core/desktop_shell.dart';
import '../../core/task_sort.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import 'task_providers.dart';
import 'widgets/task_sort_button.dart' show TaskSortMenuItem;

/// 桌面端「悬浮小窗」里的那张卡片。
///
/// 窗口本身由 [DesktopShell.setFloating] 改成无边框、置顶、不占任务栏；
/// 这里只负责画内容：今天 + 逾期的未完成待办，点圆圈直接完成，
/// 点标题回主窗口并跳到那一天。
///
/// 布局刻意做得紧凑：一屏能看 5~6 条，多的可以滚。拖动顶部标题行可以挪窗口。
///
/// 排序和 App 列表共用同一个 `taskSortProvider`：在哪个界面改成「紧急」，
/// 另一个界面下次进来也是「紧急」，不会出现两处顺序打架。
class FloatingCard extends ConsumerWidget {
  const FloatingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final mode = ref.watch(taskSortProvider);
    final dayTasks =
        ref.watch(dayTasksProvider(today)).valueOrNull ?? const <Task>[];
    final overdue =
        ref.watch(overdueTasksProvider).valueOrNull ?? const <Task>[];
    // 逾期在上、今天在下：这是小窗的结构，不随排序方式变——欠着的先还。
    // 排序方式在两组**内部**生效，用的是 App 列表同一套规则（sortedTasks）。
    final tasks = <Task>[
      ...sortedTasks(overdue.where(_isOpen), mode),
      ...sortedTasks(dayTasks.where(_isOpen), mode),
    ];

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: Column(
        children: [
          _Header(today: today, mode: mode),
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

/// 小窗只留「还需要做」的，已勾选、已删除的不占位置。
bool _isOpen(Task task) => !task.done && !task.deleted;

/// 顶部标题行：既是「今天 · 12月5日 周五」，也是窗口的拖动把手。
///
/// 右边那颗排序胶囊点开能换排序方式。胶囊上只写当前方式的名字（和手机上那个
/// 小组件一样）：小窗只有 340 宽，塞不下更多字，也不该让标题行变成一排按钮。
class _Header extends StatelessWidget {
  const _Header({required this.today, required this.mode});

  final DateTime today;
  final TaskSortMode mode;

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
            _SortChip(mode: mode),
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

/// 排序胶囊：显示当前排序方式，点开在「时间 / 紧急程度 / 自定义」里选。
///
/// 手机上那个小组件是「点一下换下一种」——RemoteViews 里开不出菜单，只能转圈。
/// 桌面这边有指针也有空间，直接给下拉菜单：三种方式和各自的说明一次看全，
/// 想换哪一种点哪一种，不用连点两下绕过去。
class _SortChip extends ConsumerWidget {
  const _SortChip({required this.mode});

  final TaskSortMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // 非「自定义」时染主题色：列表顺序被改过这件事，不点开菜单也看得出来。
    final accent = mode.manual ? scheme.onSurfaceVariant : scheme.primary;

    return Tooltip(
      message: '排序：${mode.label}',
      // 自己搭 Material + InkWell 而不用 PopupMenuButton 的 child：
      // 后者把水波纹画在卡片的 Material 上，是按方形铺开的，和这颗圆胶囊对不上。
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => _openMenu(context, ref),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(7, 3, 2, 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(taskSortModeIcon(mode), size: 13, color: accent),
                const SizedBox(width: 4),
                Text(
                  mode.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: accent,
                    height: 1.1,
                  ),
                ),
                Icon(Icons.arrow_drop_down, size: 16, color: accent),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 在胶囊下方弹出排序菜单。选中哪一种就立刻生效：
  /// 控制器会把新选择落盘，主窗口的列表（同一个 provider）当场跟着换顺序。
  Future<void> _openMenu(BuildContext context, WidgetRef ref) async {
    final anchor = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    if (anchor == null || overlay == null || !anchor.hasSize) return;

    // 小窗只有 340 宽，菜单贴着胶囊下沿弹，位置按胶囊的实际矩形算。
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        anchor.localToGlobal(Offset.zero, ancestor: overlay),
        anchor.localToGlobal(
          anchor.size.bottomRight(Offset.zero),
          ancestor: overlay,
        ),
      ),
      Offset.zero & overlay.size,
    );
    final controller = ref.read(taskSortProvider.notifier);
    final selected = await showMenu<TaskSortMode>(
      context: context,
      position: position,
      initialValue: mode,
      color: Theme.of(context).colorScheme.surface,
      items: [
        for (final option in TaskSortMode.values)
          PopupMenuItem<TaskSortMode>(
            value: option,
            height: 62,
            child: TaskSortMenuItem(mode: option, selected: option == mode),
          ),
      ],
    );
    if (selected != null) await controller.select(selected);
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
