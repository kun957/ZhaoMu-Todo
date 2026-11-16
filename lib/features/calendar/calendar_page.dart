import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import '../tasks/task_providers.dart';
import 'calendar_providers.dart';

/// 日程概览：一个月一张网格，每天最多显示两条任务摘要。
///
/// 点某一天会把它设为首页的选中日期，并跳回首页。
class CalendarPage extends ConsumerWidget {
  const CalendarPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final month = ref.watch(visibleMonthProvider);
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final deviceEvents =
        ref.watch(monthDeviceEventsProvider(month)).valueOrNull ??
            const <DeviceEvent>[];

    final byDay = <DateTime, List<Task>>{};
    for (final task in asyncTasks.valueOrNull ?? const <Task>[]) {
      final due = task.dueAt;
      if (due == null) continue;
      byDay.putIfAbsent(startOfDay(due), () => <Task>[]).add(task);
    }

    final eventsByDay = <DateTime, List<DeviceEvent>>{};
    for (final event in deviceEvents) {
      eventsByDay
          .putIfAbsent(startOfDay(event.start), () => <DeviceEvent>[])
          .add(event);
    }

    final total = byDay.values.fold<int>(0, (sum, list) => sum + list.length);
    final days = monthGrid(month);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '日程概览',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              deviceEvents.isEmpty
                                  ? '$total 个任务'
                                  : '$total 个任务 · ${deviceEvents.length} 个日程',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        monthTitle(month),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      IconButton(
                        tooltip: '上个月',
                        icon: const Icon(Icons.chevron_left),
                        onPressed: () => _shiftMonth(ref, -1),
                      ),
                      IconButton(
                        tooltip: '下个月',
                        icon: const Icon(Icons.chevron_right),
                        onPressed: () => _shiftMonth(ref, 1),
                      ),
                      TextButton(
                        onPressed: () => _jumpToToday(ref),
                        child: const Text('今天'),
                      ),
                    ],
                  ),
                ),
                const _WeekdayHeader(),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // 按可用高度平分 6 行，让网格铺满屏幕；窗口矮时保底 64。
                      final cellHeight = math.min(
                        math.max(constraints.maxHeight / 6, 64.0),
                        200.0,
                      );
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                        child: Column(
                          children: [
                            for (var row = 0; row < 6; row++)
                              Row(
                                children: [
                                  for (var col = 0; col < 7; col++)
                                    Expanded(
                                      child: _DayCell(
                                        day: days[row * 7 + col],
                                        month: month,
                                        height: cellHeight,
                                        tasks: byDay[days[row * 7 + col]] ??
                                            const <Task>[],
                                        events:
                                            eventsByDay[days[row * 7 + col]] ??
                                                const <DeviceEvent>[],
                                        isToday: isSameDay(
                                            days[row * 7 + col], today),
                                        isSelected: isSameDay(
                                            days[row * 7 + col], selected),
                                        onTap: () => _selectDay(
                                          ref,
                                          days[row * 7 + col],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                          ],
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

  static void _shiftMonth(WidgetRef ref, int delta) {
    final month = ref.read(visibleMonthProvider);
    ref.read(visibleMonthProvider.notifier).state = addMonths(month, delta);
  }

  static void _jumpToToday(WidgetRef ref) {
    final today = ref.read(todayProvider);
    ref.read(selectedDateProvider.notifier).state = today;
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(today);
    ref.read(homeTabProvider.notifier).state = 0;
  }

  static void _selectDay(WidgetRef ref, DateTime day) {
    ref.read(selectedDateProvider.notifier).state = startOfDay(day);
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(day);
    ref.read(homeTabProvider.notifier).state = 0;
  }
}

class _WeekdayHeader extends StatelessWidget {
  const _WeekdayHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          for (final label in kWeekdayShort)
            Expanded(
              child: Center(
                child: Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.month,
    required this.height,
    required this.tasks,
    required this.events,
    required this.isToday,
    required this.isSelected,
    required this.onTap,
  });

  final DateTime day;
  final DateTime month;
  final double height;
  final List<Task> tasks;
  final List<DeviceEvent> events;
  final bool isToday;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inMonth = day.month == month.month && day.year == month.year;
    final pending = tasks.where((t) => !t.done).length;
    final allDone = tasks.isNotEmpty && pending == 0;

    // 格子高度有限：优先待办（最多 2 条），剩下的位置给系统日程。
    const maxRows = 3;
    final visibleTasks = tasks.take(2).toList();
    final eventBudget = (maxRows - visibleTasks.length).clamp(0, maxRows);
    final visibleEvents = events.take(eventBudget).toList();
    final hiddenCount = tasks.length +
        events.length -
        visibleTasks.length -
        visibleEvents.length;

    return SizedBox(
      height: height,
      child: Material(
        color: isSelected
            ? scheme.primaryContainer.withValues(alpha: 0.55)
            : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.5)),
                left: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.5)),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(3, 4, 3, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isToday ? scheme.primary : Colors.transparent,
                      ),
                      child: Text(
                        '${day.day}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: isToday
                              ? scheme.onPrimary
                              : inMonth
                                  ? scheme.onSurface
                                  : scheme.onSurfaceVariant
                                      .withValues(alpha: 0.45),
                          fontWeight:
                              isToday ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (allDone)
                      Icon(Icons.check, size: 10, color: scheme.outline),
                  ],
                ),
                const SizedBox(height: 2),
                for (final task in visibleTasks)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 2, vertical: 1),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest
                            .withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9,
                          height: 1.1,
                          color: task.done
                              ? scheme.onSurfaceVariant
                              : scheme.onSurface,
                          decoration:
                              task.done ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    ),
                  ),
                // 系统日历里的日程：左侧一条竖线，和待办区分开
                for (final event in visibleEvents)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 1),
                    child: Row(
                      children: [
                        Container(
                          width: 2,
                          height: 10,
                          color: scheme.tertiary,
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          child: Text(
                            event.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 9,
                              height: 1.1,
                              color: scheme.tertiary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (hiddenCount > 0)
                  Text(
                    '+$hiddenCount',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 9,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
