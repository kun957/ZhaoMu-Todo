import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/holidays.dart';
import '../../core/lunar_calendar.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import 'calendar_event_sheet.dart';

/// 星期表头高度（整月）。
const double kWeekdayHeaderHeight = 34;

/// 收起成周条时的表头高度：比整月矮 8dp，省下来的高度全部让给议程。
const double kWeekStripHeaderHeight = 26;

/// 周条里一格的高度。
const double kWeekStripCellHeight = 46;

/// 网格里有本月日期的行数（4~6）。
///
/// 固定渲染 42 格会在月末多出一整行空行，白白占掉高度；
/// 这里算到真正含本月日期的最后一行，让整月刚好铺满一屏。
int rowsWithContent(List<DateTime> days, DateTime month) {
  for (var row = 5; row >= 0; row--) {
    final hasInMonth = List.generate(7, (col) => days[row * 7 + col])
        .any((d) => d.month == month.month && d.year == month.year);
    if (hasInMonth) return row + 1;
  }
  return 6;
}

/// 整月网格的高度：表头 + 每行 + 行分隔线。
double monthGridHeight({required int rows, required double cellHeight}) =>
    kWeekdayHeaderHeight + rows * cellHeight + (rows - 1);

/// 收起成周条后的高度。
const double kWeekStripHeight = kWeekStripHeaderHeight + kWeekStripCellHeight;

/// 整月网格：星期表头 + N 行日期格。
///
/// 只画内容，卡片底（白底、圆角、描边）由外面的容器负责——
/// 收起成周条时外面还是同一张卡片，底不能跟着换一套。
class MonthGrid extends StatelessWidget {
  const MonthGrid({
    super.key,
    required this.month,
    required this.today,
    required this.selected,
    required this.days,
    required this.rows,
    required this.cellHeight,
    required this.byDay,
    required this.eventsByDay,
    required this.onSelectDay,
    required this.onLongPressDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final List<DateTime> days;
  final int rows;
  final double cellHeight;
  final Map<DateTime, List<Task>> byDay;
  final Map<DateTime, List<DeviceEvent>> eventsByDay;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<DateTime> onLongPressDay;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _WeekdayHeader(height: kWeekdayHeaderHeight),
        for (var row = 0; row < rows; row++) ...[
          if (row > 0) const _RowDivider(),
          SizedBox(
            height: cellHeight,
            child: Row(
              children: [
                for (var col = 0; col < 7; col++)
                  Expanded(
                    child: _DayCell(
                      day: days[row * 7 + col],
                      month: month,
                      height: cellHeight,
                      isToday: isSameDay(days[row * 7 + col], today),
                      isSelected: isSameDay(days[row * 7 + col], selected),
                      tasks: byDay[days[row * 7 + col]] ?? const <Task>[],
                      events: eventsByDay[days[row * 7 + col]] ??
                          const <DeviceEvent>[],
                      onTap: () => onSelectDay(days[row * 7 + col]),
                      onLongPress: () => onLongPressDay(days[row * 7 + col]),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// 收起状态：只留选中日所在的那一周，一行搞定。
///
/// 收起后高度从大半屏降到 72dp，省下来的空间全部给下面的议程——
/// 这正是「月视图不该为一屏看分布而牺牲当天清单」的落点。
class WeekStrip extends StatelessWidget {
  const WeekStrip({
    super.key,
    required this.week,
    required this.month,
    required this.today,
    required this.selected,
    required this.byDay,
    required this.eventsByDay,
    required this.onSelectDay,
    required this.onLongPressDay,
  });

  /// 要显示的 7 天，周一到周日。
  final List<DateTime> week;
  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final Map<DateTime, List<Task>> byDay;
  final Map<DateTime, List<DeviceEvent>> eventsByDay;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<DateTime> onLongPressDay;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _WeekdayHeader(height: kWeekStripHeaderHeight, compact: true),
        SizedBox(
          height: kWeekStripCellHeight,
          child: Row(
            children: [
              for (final day in week)
                Expanded(
                  child: _DayCell(
                    day: day,
                    month: month,
                    height: kWeekStripCellHeight,
                    isToday: isSameDay(day, today),
                    isSelected: isSameDay(day, selected),
                    tasks: byDay[day] ?? const <Task>[],
                    events: eventsByDay[day] ?? const <DeviceEvent>[],
                    onTap: () => onSelectDay(day),
                    onLongPress: () => onLongPressDay(day),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 星期表头：周末用更淡的颜色，和平时区分开。
class _WeekdayHeader extends StatelessWidget {
  const _WeekdayHeader({required this.height, this.compact = false});

  final double height;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      height: height,
      child: Padding(
        padding: EdgeInsets.fromLTRB(4, compact ? 4 : 10, 4, compact ? 2 : 8),
        child: Row(
          children: [
            for (var i = 0; i < kWeekdayShort.length; i++)
              Expanded(
                child: Center(
                  child: Text(
                    kWeekdayShort[i],
                    style: theme.textTheme.labelSmall?.copyWith(
                      // 周六周日颜色再淡一档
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

/// 行分隔线：只留极淡的一根，视觉重量比整屏细网格低得多。
class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Divider(
      height: 1,
      thickness: 1,
      color: scheme.outlineVariant.withValues(alpha: 0.22),
    );
  }
}

/// 一天的格子。
///
/// 内容按可用高度自动「降级」：格子高就多放两条待办，矮到放不下就只留圆点。
/// 不再像以前那样固定塞 3 条 + 1 条日程——手机格子只有约 50dp 宽，
/// 塞满了只会变成一排读不出来的省略号。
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

  /// 每条内容占 15dp（13 行高 + 2 间距），「+N」占 9dp。
  static const double _rowHeight = 15;
  static const double _moreHeight = 9;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inMonth = day.month == month.month && day.year == month.year;
    final isWeekend = day.weekday >= 6;

    // 数字圆点直径：格子矮时等比缩小，避免小屏上「圆点 + 农历 + 内容」撑破格子。
    final markSize = height < 58
        ? 21.0
        : height < 72
            ? 23.0
            : 25.0;

    // 农历放在日期数字正下方（和主流日历一致）：格子只有约 50dp 宽，
    // 两个字塞不进数字两侧的空隙，放下面才有位置。
    // 格子实在太矮（< 54dp）就先让位给内容——农历是加分项，不是必需项。
    final lunar = lunarFor(day);
    final lunarLabel = inMonth && height >= 54 ? lunar?.shortLabel : null;
    final lunarEmphasis = lunar?.isFestivalDay ?? false;
    final lunarHeight = lunarLabel == null ? 0.0 : 10.0;

    // 日期区 = 数字圆点 + 农历一行；剩下的才是内容区。
    // 上下内边距 + 间距一共 6dp（3 + 1 + 2），算进预算里，
    // 不然行数算出来是「放得下」，实际渲染却多 1dp 撑破格子。
    final dateAreaHeight = markSize + lunarHeight;
    final bodyHeight =
        (height - dateAreaHeight - 6).clamp(0.0, double.infinity);

    // 内容优先级：最多 2 条待办 → 1 条系统日程（带时间，信息密度更高）。
    // 放不下就先收起「+N」以外的部分，宁可少显示一条，也要让人知道还有。
    var showTasks = math.min(2, tasks.length);
    var showEvent = events.isNotEmpty ? 1 : 0;

    int shown() => showTasks + showEvent;
    final total = tasks.length + events.length;

    void dropOne() {
      if (showEvent > 0) {
        showEvent = 0;
      } else if (showTasks > 0) {
        showTasks -= 1;
      }
    }

    // 1) 先按行数砍到放得下
    while (shown() > 0 && shown() * _rowHeight > bodyHeight) {
      dropOne();
    }
    // 2) 再给「+N」腾一行：被折叠的东西必须有个交代。
    //    只在已经放下两条以上时才让位——只剩一条时宁可少一个交代，
    //    也别让这一格变成「只有 +5、一条标题都没有」。
    while (shown() > 1 &&
        total > shown() &&
        bodyHeight - shown() * _rowHeight < _moreHeight - 0.5) {
      dropOne();
    }

    final visibleTasks = tasks.take(showTasks).toList();
    final hiddenCount = total - shown();
    // 放不下「+N」时干脆不显示，别让它压在内容上被裁掉半截
    final hasMore = shown() > 0 &&
        hiddenCount > 0 &&
        bodyHeight - shown() * _rowHeight >= _moreHeight - 0.5;
    // 一条都放不下、但这一天确实有事：只留圆点，别让人以为这天是空的
    final dotsOnly = shown() == 0 && total > 0;

    // 法定节假日：放假日角标「休」（红），调休上班日角标「班」（灰蓝）
    final holiday = inMonth ? holidayFor(day) : null;

    final numberColor = isToday
        ? scheme.onPrimary
        : !inMonth
            ? scheme.onSurfaceVariant.withValues(alpha: 0.32)
            : isWeekend
                ? scheme.onSurface.withValues(alpha: 0.7)
                : scheme.onSurface;

    return ClipRect(
      child: Container(
        // 选中态：只用内描边 + 极淡底色标出，避免整格染色把内容压暗。
        //
        // 描边走 foregroundDecoration 而不是 decoration：Container 会把
        // decoration 里的 border 当成内边距，1.2dp 的描边会把内容区挤掉
        // 2.4dp，格子的行数预算就对不上了（之前正是这里溢出）。
        decoration: BoxDecoration(
          color: isSelected
              ? scheme.primaryContainer.withValues(alpha: 0.18)
              : null,
          borderRadius: BorderRadius.circular(8),
        ),
        foregroundDecoration: isSelected
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: 0.45),
                  width: 1.2,
                ),
              )
            : null,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            // 长按空白处直接在这天新建待办：规划的时候人在日历上，
            // 别再让他先跳去首页再打开输入框。
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(2, 3, 2, 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 日期区：数字 + 下方农历，左上角叠节假日角标 / 系统日程点
                  SizedBox(
                    height: dateAreaHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Align(
                          alignment: Alignment.topCenter,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: markSize,
                                height: markSize,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isToday
                                      ? scheme.primary
                                      : Colors.transparent,
                                ),
                                child: Text(
                                  '${day.day}',
                                  style: TextStyle(
                                    fontSize: markSize < 23 ? 11.5 : 12.5,
                                    height: 1,
                                    fontWeight: isToday
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: numberColor,
                                  ),
                                ),
                              ),
                              if (lunarLabel != null)
                                SizedBox(
                                  height: lunarHeight,
                                  child: Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        lunarLabel,
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          fontSize: 8.5,
                                          height: 1,
                                          fontWeight: lunarEmphasis
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: lunarEmphasis
                                              ? scheme.primary
                                                  .withValues(alpha: 0.9)
                                              : scheme.onSurfaceVariant
                                                  .withValues(alpha: 0.7),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (holiday != null)
                          Positioned(
                            left: 0,
                            top: 0,
                            child: _HolidayCorner(
                              isDayOff: holiday.isDayOff,
                              tooltip: holiday.isDayOff
                                  ? '${holiday.name} 放假'
                                  : '${holiday.name} 调休上班',
                            ),
                          )
                        else if (events.isNotEmpty)
                          Positioned(
                            left: 0,
                            top: 0,
                            child: _EventDot(count: events.length),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 1),
                  // 内容区：固定高度的坑位 + 裁剪，内容再多也不会撑破格子
                  SizedBox(
                    height: bodyHeight,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final task in visibleTasks)
                              Padding(
                                padding: const EdgeInsets.only(
                                    bottom: 2, left: 1, right: 1),
                                child: _TaskLine(task: task),
                              ),
                            if (showEvent > 0)
                              _EventLine(
                                event: events.first,
                                day: day,
                                onTap: () => showDeviceEventDetail(
                                  context,
                                  events.first,
                                ),
                              ),
                            if (dotsOnly) _DotStrip(tasks: tasks, events: events),
                            if (hasMore)
                              // 「+N」点一下就选中这天，下面的议程立刻列出全部，
                              // 不再另外弹一层 sheet。
                              SizedBox(
                                height: _moreHeight,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '+$hiddenCount',
                                    style: TextStyle(
                                      fontSize: 8,
                                      height: 1,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurfaceVariant
                                          .withValues(alpha: 0.8),
                                    ),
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
            ),
          ),
        ),
      ),
    );
  }
}

/// 放不下任何内容时的一排小圆点：主色 = 有待办，第三色 = 有日程。
class _DotStrip extends StatelessWidget {
  const _DotStrip({required this.tasks, required this.events});

  final List<Task> tasks;
  final List<DeviceEvent> events;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pending = tasks.where((t) => !t.done).length;
    final dots = <Color>[
      if (pending > 0) scheme.primary,
      if (events.isNotEmpty) scheme.tertiary,
    ];
    if (dots.isEmpty && tasks.isNotEmpty) {
      // 任务全做完了：也要留一个灰点，说明「这天有过安排」
      dots.add(scheme.outlineVariant);
    }
    return SizedBox(
      height: 7,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final color in dots)
            Container(
              width: 4,
              height: 4,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
        ],
      ),
    );
  }
}

/// 放假日 / 调休上班日的小角标：「休」红底浅红、「班」灰蓝底。
class _HolidayCorner extends StatelessWidget {
  const _HolidayCorner({required this.isDayOff, required this.tooltip});

  final bool isDayOff;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = isDayOff ? const Color(0xFFCF4A3F) : scheme.onSurfaceVariant;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Container(
        width: 13,
        height: 13,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isDayOff
              ? color.withValues(alpha: 0.14)
              : scheme.surfaceContainerHighest.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(3.5),
        ),
        child: Text(
          isDayOff ? '休' : '班',
          style: TextStyle(
            fontSize: 8.5,
            height: 1,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ),
    );
  }
}

/// 有系统日程、但不是法定节假日时，日期行左上角的小圆点。
class _EventDot extends StatelessWidget {
  const _EventDot({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '$count 条系统日程',
      waitDuration: const Duration(milliseconds: 400),
      child: Container(
        width: 6,
        height: 6,
        margin: const EdgeInsets.only(top: 2, left: 1),
        decoration: BoxDecoration(
          color: scheme.tertiary,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// 格子里的系统日程：白底 + 左侧色条，和待办条区分开。
///
/// 点一下弹详情。跨天日程在延续的那一天不再重复开始时间，标「续」，
/// 免得 22:00 的会第二天还写着 22:00。
class _EventLine extends StatelessWidget {
  const _EventLine({
    required this.event,
    required this.day,
    required this.onTap,
  });

  final DeviceEvent event;

  /// 这一格对应的日期，用来判断是不是跨天日程的第二天。
  final DateTime day;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isContinuation = !isSameDay(event.start, day);
    final clock =
        '${event.start.hour.toString().padLeft(2, '0')}:'
        '${event.start.minute.toString().padLeft(2, '0')}';
    // 格子只有约 50dp：时间放进来就把标题挤没了，所以只留标题，
    // 时间/全天的完整信息放 tooltip（桌面悬停、手机长按）和详情弹层。
    // 「续」是语义标记必须留；「全天」不加前缀——它太占地方，
    // 会让标题只剩省略号，改用更粗的字重区分，详细信息看 tooltip。
    final label = isContinuation ? '续 ${event.title}' : event.title;
    final tooltip = event.allDay
        ? '全天 · ${event.title}'
        : isContinuation
            ? '续 · $clock 开始 · ${event.title}'
            : '$clock · ${event.title}';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(3),
        child: Container(
          height: 13,
          margin: const EdgeInsets.only(bottom: 2, left: 1, right: 1),
          // 右边只留 2dp：选中格子的 1.2dp 描边会再吃掉一点宽度，
          // 4 个汉字的标题正好卡在边界上
          padding: const EdgeInsets.only(left: 3, right: 2),
          decoration: BoxDecoration(
            color: scheme.tertiary.withValues(alpha: 0.10),
            border: Border(
              left: BorderSide(
                color: scheme.tertiary.withValues(alpha: 0.75),
                width: 2,
              ),
            ),
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(3)),
          ),
          alignment: Alignment.centerLeft,
          child: Tooltip(
            message: tooltip,
            waitDuration: const Duration(milliseconds: 400),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9,
                height: 1.0,
                fontWeight: event.allDay ? FontWeight.w600 : FontWeight.w500,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 格子里的待办标题行：淡色底 + 主色文字，比灰色底更有点击感。
///
/// 高度固定 13dp（外面再加 2dp 间距），和 `_DayCell` 里的行高预算保持一致，
/// 否则按行数算出来的可见条数会和实际渲染对不上，导致溢出。
class _TaskLine extends StatelessWidget {
  const _TaskLine({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 13,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: task.done
            ? scheme.surfaceContainerHighest.withValues(alpha: 0.4)
            : scheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        task.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 9,
          height: 1.0,
          fontWeight: FontWeight.w500,
          color: task.done
              ? scheme.onSurfaceVariant.withValues(alpha: 0.7)
              : scheme.primary,
          decoration: task.done ? TextDecoration.lineThrough : null,
        ),
      ),
    );
  }
}
