import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/holidays.dart';
import '../../core/lunar_calendar.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import '../tasks/task_providers.dart';
import 'calendar_filter.dart';
import 'calendar_providers.dart';

/// 一整月的网格：星期表头 + 6 行日期格，格子按颜色铺待办与日程。
///
/// 这是日历页的主体，也是「月视图」唯一的一份实现——以前它被拆成
/// 「整月网格」和「独立月视图」两套，改一处忘一处，两边慢慢长得不一样。
///
/// 布局要点：6 行用 `Expanded` 均分，而不是先算 cellHeight 再乘回去。
/// 算高度那条路只要漏掉一处内边距就会溢出（踩过：多算了 10dp 的底部留白），
/// 交给布局分配，多高都不会撑破。
class MonthBoard extends ConsumerWidget {
  const MonthBoard({
    super.key,
    required this.month,
    required this.today,
    required this.selected,
    required this.filter,
    required this.onSelectDay,
    required this.onLongPressDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final CalendarFilter filter;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<DateTime> onLongPressDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(month));

    // 预取前后两个月：翻页时数据已经在缓存里，不会先白一下再长出来。
    ref.listen(monthDeviceEventsProvider(addMonths(month, -1)), (_, __) {});
    ref.listen(monthDeviceEventsProvider(addMonths(month, 1)), (_, __) {});

    final byDay = groupTasksByDay(
      asyncTasks.valueOrNull ?? const <Task>[],
      filter,
    );
    final eventsByDay = groupEventsByDay(
      asyncEvents.valueOrNull?.events ?? const <DeviceEvent>[],
      filter,
    );
    final days = monthGrid(month);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _WeekdayHeader(height: 28),
          for (var row = 0; row < 6; row++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: row == 5 ? 0 : 4),
                child: LayoutBuilder(
                  builder: (context, rowConstraints) => Row(
                    children: [
                      for (var col = 0; col < 7; col++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 1.5),
                            child: _DayCell(
                              day: days[row * 7 + col],
                              month: month,
                              height: rowConstraints.maxHeight,
                              isToday: isSameDay(days[row * 7 + col], today),
                              isSelected:
                                  isSameDay(days[row * 7 + col], selected),
                              tasks: byDay[days[row * 7 + col]] ??
                                  const <Task>[],
                              events: eventsByDay[days[row * 7 + col]] ??
                                  const <DeviceEvent>[],
                              onTap: () => onSelectDay(days[row * 7 + col]),
                              onLongPress: () =>
                                  onLongPressDay(days[row * 7 + col]),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 星期表头，周一起始，周末淡一档。
class _WeekdayHeader extends StatelessWidget {
  const _WeekdayHeader({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        child: Row(
          children: [
            for (var i = 0; i < kWeekdayShort.length; i++)
              Expanded(
                child: Center(
                  child: Text(
                    kWeekdayShort[i],
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: i >= 5
                          ? scheme.onSurfaceVariant.withValues(alpha: 0.6)
                          : scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 一天：日期 + 最多 4 条彩色条 + 「+N」。
///
/// 每条待办用自己的标记色（没选色时按优先级兜底），系统日程统一用第三色，
/// 一眼就能分出「哪些是这月要干的活、哪些是外面排进来的会」。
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
    required this.onLongPress,
  });

  final DateTime day;
  final DateTime month;
  final double height;
  final List<Task> tasks;
  final List<DeviceEvent> events;
  final bool isToday;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// 一条色条 16dp + 2dp 间距。
  static const double _barStep = 18;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inMonth = day.month == month.month && day.year == month.year;
    final isWeekend = day.weekday >= 6;

    final lunar = lunarFor(day);
    final lunarLabel = inMonth ? lunar?.shortLabel : null;
    final lunarEmphasis = lunar?.isFestivalDay ?? false;

    final numberSize = height < 78 ? 22.0 : 24.0;
    final lunarHeight = lunarLabel == null ? 0.0 : 10.0;

    // 日期区（数字 + 农历）之后，剩下的高度全部排色条；底部留给「+N」。
    final barArea = (height - numberSize - lunarHeight - 6).clamp(0.0, height);
    // 格子上限 4 条：再多就是一列读不出来的小字，不如折成「+N」进去看那天。
    var capacity = (barArea / _barStep).floor().clamp(0, 4);

    // 在月内的日子才铺内容：相邻月那几天只留日期，否则月初月末会糊成一片。
    final total = inMonth ? tasks.length + events.length : 0;
    // 有折叠时必须给「+N」留一行：摊满 4 条后剩下的高度不够 9dp，
    // 「+N」会被判成放不下而不画——用户看到 4 条完全不知道还有第 5 条。
    if (total > capacity &&
        barArea - capacity * _barStep < 9 &&
        capacity > 1) {
      capacity -= 1;
    }

    final entries = <Widget>[];
    if (inMonth) {
      var used = 0;
      for (final task in tasks) {
        if (used >= capacity) break;
        entries.add(
          _Bar(
            title: task.title,
            color: taskAccentColor(
              accent: task.color,
              priority: task.priority,
              scheme: scheme,
            ),
            done: task.done,
          ),
        );
        used++;
      }
      for (final event in events) {
        if (used >= capacity) break;
        // 日程只写标题：格子只有约 50dp 宽，前面再挂一个「09:30」
        // 会把标题整个挤成省略号，反而什么都看不出来。时间点进那天就有。
        entries.add(_Bar(title: event.title, color: scheme.tertiary));
        used++;
      }
    }
    final hidden = total - entries.length;
    final showMore = hidden > 0 && barArea - entries.length * _barStep >= 9;

    final holiday = inMonth ? holidayFor(day) : null;

    final numberColor = isToday
        ? scheme.onPrimary
        : !inMonth
            ? scheme.onSurfaceVariant.withValues(alpha: 0.32)
            : isWeekend
                ? scheme.onSurface.withValues(alpha: 0.72)
                : scheme.onSurface;

    return ClipRect(
      child: Container(
        decoration: BoxDecoration(
          color: isSelected
              ? scheme.primaryContainer.withValues(alpha: 0.16)
              : null,
          borderRadius: BorderRadius.circular(10),
        ),
        foregroundDecoration: isSelected
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: 0.5),
                  width: 1.2,
                ),
              )
            : null,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onTap,
            // 长按空白处直接在这天新建待办：规划的时候人在月历上，
            // 别再让他先跳去别处再打开输入框。
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(3, 4, 3, 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: numberSize,
                        height: numberSize,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isToday ? scheme.primary : Colors.transparent,
                        ),
                        child: Text(
                          '${day.day}',
                          style: TextStyle(
                            fontSize: numberSize < 23 ? 12 : 13,
                            height: 1,
                            fontWeight:
                                isToday ? FontWeight.w700 : FontWeight.w500,
                            color: numberColor,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (holiday != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 3,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: holiday.isDayOff
                                ? const Color(0xFFCF4A3F)
                                    .withValues(alpha: 0.14)
                                : scheme.surfaceContainerHighest
                                    .withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(3.5),
                          ),
                          child: Text(
                            holiday.isDayOff ? '休' : '班',
                            style: TextStyle(
                              fontSize: 8.5,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                              color: holiday.isDayOff
                                  ? const Color(0xFFCF4A3F)
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (lunarLabel != null)
                    SizedBox(
                      height: lunarHeight,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Text(
                            lunarLabel,
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            style: TextStyle(
                              fontSize: 8.5,
                              height: 1,
                              fontWeight: lunarEmphasis
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: lunarEmphasis
                                  ? scheme.primary.withValues(alpha: 0.9)
                                  : scheme.onSurfaceVariant
                                      .withValues(alpha: 0.7),
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 2),
                  ...entries,
                  if (showMore)
                    Padding(
                      padding: const EdgeInsets.only(left: 3, top: 1),
                      child: Text(
                        '+$hidden',
                        style: TextStyle(
                          fontSize: 8,
                          height: 1,
                          fontWeight: FontWeight.w600,
                          color:
                              scheme.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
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
}

/// 一条彩色条：淡色底 + 左侧色条 + 标题，和任务列表的左侧色带是同一套语言。
class _Bar extends StatelessWidget {
  const _Bar({required this.title, required this.color, this.done = false});

  final String title;
  final Color color;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 16,
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: done ? 0.10 : 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border(
          left: BorderSide(
            color: color.withValues(alpha: done ? 0.45 : 0.9),
            width: 2.5,
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      alignment: Alignment.centerLeft,
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 9.5,
          height: 1.1,
          fontWeight: FontWeight.w500,
          color:
              done ? scheme.onSurfaceVariant.withValues(alpha: 0.6) : color,
          decoration: done ? TextDecoration.lineThrough : null,
        ),
      ),
    );
  }
}
