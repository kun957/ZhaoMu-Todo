import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/bulk_move.dart';
import '../../core/day.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import 'task_providers.dart';

/// 批量移动待办：多选日期 → 选完成状态 → 定目标日期，一次挪走。
///
/// 典型的用法是「把上周攒下的活儿一次挪到本周五」，或者
/// 「把这个月没做完的几天合并到明天」。日期可以跨月多选，
/// 目标日期本身不会被重复处理（在那天原样不动）。
class BulkMovePage extends ConsumerStatefulWidget {
  const BulkMovePage({super.key});

  @override
  ConsumerState<BulkMovePage> createState() => _BulkMovePageState();
}

class _BulkMovePageState extends ConsumerState<BulkMovePage> {
  /// 日历网格当前显示的月份。
  late DateTime _month;

  /// 选中的日期（可跨月累积）。
  DaySelection _selection = DaySelection();

  /// 完成状态筛选：默认只挪未完成的。
  bool _includeOpen = true;
  bool _includeDone = false;

  /// 目标日期，默认今天。
  late DateTime _target;

  bool _moving = false;

  @override
  void initState() {
    super.initState();
    _month = startOfMonth(ref.read(selectedDateProvider));
    _target = ref.read(todayProvider);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final monthTasks =
        ref.watch(monthTasksProvider(_month)).valueOrNull ?? const <Task>[];
    final selectedTasks =
        ref.watch(daysTasksProvider(_selection)).valueOrNull ?? const <Task>[];

    // 目标日期上的任务不参与移动，单独拎出来提示：
    // 用户把目标日期也选进来源时，那天的待办应该原地不动。
    final onTarget = <Task>[];
    final candidates = <Task>[];
    for (final task in selectedTasks) {
      final due = task.dueAt;
      if (due != null && isSameDay(due, _target)) {
        onTarget.add(task);
      } else {
        candidates.add(task);
      }
    }

    final openCount = candidates.where((task) => !task.done).length;
    final doneCount = candidates.length - openCount;
    final movable = <Task>[
      for (final task in candidates)
        if (task.done ? _includeDone : _includeOpen) task,
    ];

    // 网格上的小数字：那一天符合条件的待办条数。
    final countsByDay = <DateTime, int>{};
    for (final task in monthTasks) {
      final due = task.dueAt;
      if (due == null) continue;
      if (task.done ? !_includeDone : !_includeOpen) continue;
      final day = startOfDay(due);
      countsByDay[day] = (countsByDay[day] ?? 0) + 1;
    }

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
                              '批量移动',
                              style: theme.textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '多选日期，把待办整批挪到指定日期',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      _StepCard(
                        title: '1. 选择日期（可多选）',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _monthNav(theme),
                            const _WeekdayHeader(),
                            const SizedBox(height: 2),
                            _monthGrid(today, countsByDay),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ActionChip(
                                  avatar: const Icon(Icons.today, size: 16),
                                  label: const Text('本周'),
                                  onPressed: () => setState(() {
                                    _selection = _selection.adding(
                                        weekOf(ref.read(todayProvider)));
                                  }),
                                ),
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.calendar_view_month_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('整月'),
                                  onPressed: _selectWholeMonth,
                                ),
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.filter_alt_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('有待办'),
                                  onPressed: () =>
                                      _selectDaysWithTasks(countsByDay),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(
                                  Icons.event_available_outlined,
                                  size: 15,
                                  color: theme.colorScheme.primary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    selectedDaysLabel(_selection),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                                if (_selection.isNotEmpty)
                                  TextButton(
                                    onPressed: () => setState(
                                      () => _selection = _selection.cleared,
                                    ),
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    child: const Text('清空'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _StepCard(
                        title: '2. 选择要移动的待办',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilterChip(
                                  label: Text('未完成 $openCount'),
                                  selected: _includeOpen,
                                  onSelected: (value) =>
                                      setState(() => _includeOpen = value),
                                ),
                                FilterChip(
                                  label: Text('已完成 $doneCount'),
                                  selected: _includeDone,
                                  onSelected: (value) =>
                                      setState(() => _includeDone = value),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _statusHint(_selection, movable, candidates),
                              style: theme.textTheme.bodySmall,
                            ),
                            if (onTarget.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                '目标日期上还有 ${onTarget.length} 条待办，'
                                '它们已经在那天，不会重复移动',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.85),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _StepCard(
                        title: '3. 移到哪天',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ChoiceChip(
                                  label: const Text('今天'),
                                  selected: isSameDay(_target, today),
                                  onSelected: (_) =>
                                      setState(() => _target = today),
                                ),
                                ChoiceChip(
                                  label: const Text('明天'),
                                  selected:
                                      isSameDay(_target, addDays(today, 1)),
                                  onSelected: (_) => setState(
                                    () => _target = addDays(today, 1),
                                  ),
                                ),
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.calendar_month,
                                    size: 16,
                                  ),
                                  label: Text(
                                    isSameDay(_target, today) ||
                                            isSameDay(
                                              _target,
                                              addDays(today, 1),
                                            )
                                        ? '选择日期'
                                        : moveTargetLabel(_target, today),
                                  ),
                                  onPressed: _pickTarget,
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(
                                  Icons.flag_outlined,
                                  size: 14,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '目标：${headerDateLabel(_target)}',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ],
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
      // 放在 bottomNavigationBar 而不是 body 末尾：SnackBar 会浮在它上面，
      // 移动完成的提示不会盖住「移动」按钮。
      bottomNavigationBar: _bottomBar(theme, today, movable),
    );
  }

  /// 月份切换：左右各一个月，标题居中。
  Widget _monthNav(ThemeData theme) {
    return Row(
      children: [
        IconButton(
          onPressed: () => setState(() => _month = addMonths(_month, -1)),
          icon: const Icon(Icons.chevron_left),
          tooltip: '上个月',
          visualDensity: VisualDensity.compact,
        ),
        Expanded(
          child: Center(
            child: Text(
              monthTitle(_month),
              style: theme.textTheme.titleMedium,
            ),
          ),
        ),
        IconButton(
          onPressed: () => setState(() => _month = addMonths(_month, 1)),
          icon: const Icon(Icons.chevron_right),
          tooltip: '下个月',
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  /// 6×7 的日期网格；首尾会补上相邻月的日期，点它们也能选中。
  Widget _monthGrid(DateTime today, Map<DateTime, int> countsByDay) {
    final days = monthGrid(_month);
    final cells = <Widget>[
      for (final day in days)
        Expanded(
          child: _PickDayCell(
            key: ValueKey('bulk_day_${day.year}-${day.month}-${day.day}'),
            day: day,
            inMonth: day.year == _month.year && day.month == _month.month,
            isToday: isSameDay(day, today),
            isSelected: _selection.contains(day),
            count: countsByDay[startOfDay(day)] ?? 0,
            onTap: () => setState(
              () => _selection = _selection.toggle(day),
            ),
          ),
        ),
    ];
    return Column(
      children: [
        for (var row = 0; row < 6; row++)
          SizedBox(
            height: 38,
            child: Row(
              children: cells.sublist(row * 7, row * 7 + 7),
            ),
          ),
      ],
    );
  }

  /// 「整月」：把当前显示月份的所有日期并入选中集合。
  void _selectWholeMonth() {
    final lastDay = DateTime(_month.year, _month.month + 1, 0).day;
    setState(() {
      _selection = _selection.adding([
        for (var day = 1; day <= lastDay; day++)
          DateTime(_month.year, _month.month, day),
      ]);
    });
  }

  /// 「有待办」：只选当前月份里、当前筛选条件下还有待办的那几天。
  ///
  /// 目标日期不算——那天的待办本来就不会被移动，选进去只会让人误会。
  void _selectDaysWithTasks(Map<DateTime, int> countsByDay) {
    final days =
        countsByDay.keys.where((day) => !isSameDay(day, _target)).toList();
    if (days.isEmpty) {
      _toast('当前月份里没有符合条件的待办');
      return;
    }
    setState(() => _selection = _selection.adding(days));
  }

  Future<void> _pickTarget() async {
    final today = ref.read(todayProvider);
    final picked = await showDatePicker(
      context: context,
      initialDate: _target,
      firstDate: addDays(today, -3650),
      lastDate: addDays(today, 3650),
      helpText: '选择目标日期',
    );
    if (picked == null || !mounted) return;
    setState(() => _target = startOfDay(picked));
  }

  Future<void> _move() async {
    if (_moving) return;
    setState(() => _moving = true);
    try {
      final moved = await ref.read(taskRepositoryProvider).moveDaysToDay(
            fromDays: _selection.days,
            to: _target,
            includeOpen: _includeOpen,
            includeDone: _includeDone,
          );
      if (!mounted) return;
      final today = ref.read(todayProvider);
      _toast(
        moved == 0
            ? '没有可移动的待办'
            : '已把 $moved 条待办移到${moveTargetLabel(_target, today)}',
      );
    } catch (error) {
      if (!mounted) return;
      _toast('移动失败：$error');
    } finally {
      if (mounted) setState(() => _moving = false);
    }
  }

  /// 「2. 选择要移动的待办」下面那行说明：没选日期、没选类型、选中为空时
  /// 分别给出下一步该做什么，而不是只说一句「0 条」。
  String _statusHint(
    DaySelection selection,
    List<Task> movable,
    List<Task> candidates,
  ) {
    if (selection.isEmpty) return '先在日历上点选日期，可以选多天';
    if (!_includeOpen && !_includeDone) {
      return '至少要选一类：未完成或已完成';
    }
    if (movable.isEmpty) {
      return candidates.isEmpty ? '选中的日期里没有待办' : '这一类里没有待办，换一类试试';
    }
    final titles = movable.take(3).map((task) => task.title).join('、');
    if (movable.length <= 3) return '将移动：$titles';
    return '将移动：$titles 等 ${movable.length} 条';
  }

  Widget _bottomBar(ThemeData theme, DateTime today, List<Task> movable) {
    final scheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          top: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.center,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '已选 ${_selection.length} 天',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          movable.isEmpty
                              ? '还没有可移动的待办'
                              : '${movable.length} 条待办，'
                                  '移到${moveTargetLabel(_target, today)}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: _moving || movable.isEmpty ? null : _move,
                    icon: _moving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.drive_file_move_outlined, size: 18),
                    label: Text(
                      movable.isEmpty ? '移动' : '移动 ${movable.length} 条',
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

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

/// 每一步的卡片容器：白底、圆角、淡描边，和全站卡片一致。
class _StepCard extends StatelessWidget {
  const _StepCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(kRadius + 4),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// 星期表头。
class _WeekdayHeader extends StatelessWidget {
  const _WeekdayHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
      child: Row(
        children: [
          for (var i = 0; i < kWeekdayShort.length; i++)
            Expanded(
              child: Center(
                child: Text(
                  kWeekdayShort[i],
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: i >= 5
                        ? theme.colorScheme.onSurfaceVariant
                            .withValues(alpha: 0.6)
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 网格里的一天：数字 + 那天符合条件的待办条数，点一下切换选中。
class _PickDayCell extends StatelessWidget {
  const _PickDayCell({
    super.key,
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.isSelected,
    required this.count,
    required this.onTap,
  });

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final bool isSelected;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final numberColor = isSelected
        ? scheme.onPrimaryContainer
        : !inMonth
            ? scheme.onSurfaceVariant.withValues(alpha: 0.32)
            : isToday
                ? scheme.primary
                : scheme.onSurface;

    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        // 选中 = 实心圆角色块；今天 = 只描边，避免和「选中」看起来一样。
        color: isSelected ? scheme.primaryContainer : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: isToday && !isSelected
              ? BorderSide(color: scheme.primary.withValues(alpha: 0.5))
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${day.day}',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.1,
                  fontWeight:
                      isSelected || isToday ? FontWeight.w700 : FontWeight.w500,
                  color: numberColor,
                ),
              ),
              const SizedBox(height: 2),
              SizedBox(
                height: 11,
                child: count <= 0
                    ? null
                    : Text(
                        '$count',
                        style: TextStyle(
                          fontSize: 9,
                          height: 1.1,
                          fontWeight: FontWeight.w600,
                          color: isSelected
                              ? scheme.onPrimaryContainer.withValues(alpha: 0.8)
                              : scheme.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
