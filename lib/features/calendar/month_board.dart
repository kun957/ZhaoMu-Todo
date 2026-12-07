import 'dart:math' as math;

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
/// 布局要点：**行数按月份实际需要来**（5 行或 6 行，见 [monthWeekCount]），
/// 再把屏幕高度均分下去——十二月只要 5 行，就不要再挂一行「4 5 6 7」全是
/// 灰色的日期，那一行会把每格的高度从 108dp 压到 90dp。
///
/// 每行另有下限 [_minRowHeight]，只有屏幕矮到连下限都分不到时才让网格内部
/// 滚动。这两个约束都是为了同一件事：格子够高，一天才摊得开几条安排。
/// 以前是纯粹的 `Expanded` 均分 6 行，在「短屏 + 系统字体放大」的机器上
/// 每行只剩 76dp，日期和农历吃掉 30dp 以后一整个月每天只能看到一条颜色。
class MonthBoard extends ConsumerWidget {
  const MonthBoard({
    super.key,
    required this.month,
    required this.today,
    required this.selected,
    required this.view,
    required this.onSelectDay,
    required this.onLongPressDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final CalendarViewFilter view;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<DateTime> onLongPressDay;

  /// 一行格子的最低高度，低于它就宁可让网格滚，也不把格子压没。
  ///
  /// 76dp 的格子里还排得下「日期 + 农历 + 2 条 + `+N`」；再矮就只剩一条颜色，
  /// 那等于白占一屏。正常情况下月历是按 [monthWeekCount] 均分的——
  /// 5 行的月份在手机上每行都有 100dp 以上，一天能摊开三四条。
  static const double _minRowHeight = 76;

  /// 行与行之间的留白（最后一行不留）。
  static const double _rowGap = 4;

  /// 网格左右留白。从 12 收到 4：手机上一列本来只有 48dp，
  /// 每多挤出 1dp，格子里的标题就能多半个字。
  static const double _sidePadding = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(month));

    // 预取前后两个月：翻页时数据已经在缓存里，不会先白一下再长出来。
    ref.listen(monthDeviceEventsProvider(addMonths(month, -1)), (_, __) {});
    ref.listen(monthDeviceEventsProvider(addMonths(month, 1)), (_, __) {});

    final byDay = groupTasksByDay(
      asyncTasks.valueOrNull ?? const <Task>[],
      view,
    );
    final eventsByDay = groupEventsByDay(
      asyncEvents.valueOrNull?.events ?? const <DeviceEvent>[],
      view,
    );
    // 只铺这个月真正需要的行数：5 行的月份就不要再挂一行全是灰色的日期，
    // 那一行会把 5 行的高度挤成 6 行分，白白少看一条安排。
    final weeks = monthWeekCount(month);
    final days = monthGrid(month).take(weeks * 7).toList();

    // 格子里的字（日期、农历、标题）一律不跟着系统字体一路放大。
    //
    // 这些字号本来就只有 8~9sp，是用「密度」换信息的：系统字体调到 1.5 倍后
    // 一条 8sp 的标题会变成 12sp，48dp 宽的格子只挤得下两个字——用户看到的
    // 就是「焊…」「统…」。这里只放开到 1.15 倍，宁可小一点也要读得出标题；
    // 系统字体本来就小的用户不受影响（1.0 倍时这里什么都不做）。
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          _sidePadding,
          0,
          _sidePadding,
          2,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _WeekdayHeader(height: 26),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 行高由「装得下整月」决定：先按实际行数均分，只有屏幕矮到
                  // 每行放不下一条安排时才退回固定高度 + 滚动。
                  final rowHeight = math.max(
                    constraints.maxHeight / weeks,
                    _minRowHeight,
                  );
                  final cellHeight = rowHeight - _rowGap;
                  return SingleChildScrollView(
                    child: SizedBox(
                      height: rowHeight * weeks - _rowGap,
                      child: Column(
                        children: [
                          for (var row = 0; row < weeks; row++)
                            SizedBox(
                              height: row == weeks - 1
                                  ? rowHeight - _rowGap
                                  : rowHeight,
                              child: Padding(
                                padding: EdgeInsets.only(
                                  bottom: row == weeks - 1 ? 0 : _rowGap,
                                ),
                                child: Row(
                                  children: [
                                    for (var col = 0; col < 7; col++)
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 0.5,
                                          ),
                                          child: _DayCell(
                                            day: days[row * 7 + col],
                                            month: month,
                                            height: cellHeight,
                                            isToday: isSameDay(
                                              days[row * 7 + col],
                                              today,
                                            ),
                                            isSelected: isSameDay(
                                              days[row * 7 + col],
                                              selected,
                                            ),
                                            tasks: byDay[days[row * 7 + col]] ??
                                                const <Task>[],
                                            events: eventsByDay[
                                                    days[row * 7 + col]] ??
                                                const <DeviceEvent>[],
                                            onTap: () => onSelectDay(
                                              days[row * 7 + col],
                                            ),
                                            onLongPress: () => onLongPressDay(
                                              days[row * 7 + col],
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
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
      // 26dp 的表头里留 16dp 给文字：字被放大到 1.15 倍后「二」「三」
      // 这种多横的字最容易被上下切掉半截。
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 4),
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

  /// 一条色条 13dp + 1dp 间距。
  ///
  /// 从 16+2 收到 13+1：一条省 4dp，一天三条就省下一整行农历的高度。
  /// 色条本身仍够厚（8sp 的字在里面不挤）。
  static const double _barStep = 14;

  /// 「+N」那一行的高度，有折叠时必须整行留出来。
  static const double _moreHeight = 10;

  /// 格子上下内边距之和（上 2 + 下 2）。
  static const double _vPadding = 4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inMonth = day.month == month.month && day.year == month.year;
    final isWeekend = day.weekday >= 6;

    final lunar = lunarFor(day);
    final lunarLabel = inMonth ? lunar?.shortLabel : null;
    final lunarEmphasis = lunar?.isFestivalDay ?? false;

    final numberSize = height < 88 ? 19.0 : 20.0;
    final lunarHeight = lunarLabel == null ? 0.0 : 10.5;

    // 在月内的日子才铺内容：相邻月那几天只留日期，否则月初月末会糊成一片。
    final total = inMonth ? tasks.length + events.length : 0;

    // 日期行 + 农历行之后剩下的高度全部排色条；有折叠时先给「+N」留一行。
    //
    // 这一步必须**先预留再算条数**：以前是先按满格算，发现放不下 +N 再减一条，
    // 结果 76dp 的格子算出「2 条 → 减到 1 条」，明明还有 2dp 富裕却只敢画一条。
    final barArea = height - _vPadding - numberSize - lunarHeight - 1;
    var capacity = (barArea / _barStep).floor().clamp(0, 4);
    if (total > capacity && capacity > 0) {
      capacity = ((barArea - _moreHeight) / _barStep).floor().clamp(0, 4);
    }

    final entries = <Widget>[];
    if (inMonth) {
      var used = 0;
      for (final task in tasks) {
        if (used >= capacity) break;
        entries.add(
          _Bar(
            title: task.title,
            // 颜色只按优先级取（低灰绿 / 中橙 / 高红），和清单左边的竖线
            // 是同一套三色；不提供自选颜色，格子窄、色块多只会糊。
            color: priorityColor(task.priority),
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
    final showMore =
        hidden > 0 && barArea - entries.length * _barStep >= _moreHeight - 0.5;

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
              padding: const EdgeInsets.fromLTRB(2, 2, 2, 2),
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
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.visible,
                          style: TextStyle(
                            fontSize: 12,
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
                          padding: const EdgeInsets.only(left: 3),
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
                  const SizedBox(height: 1),
                  ...entries,
                  if (showMore)
                    SizedBox(
                      height: _moreHeight,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 2, top: 1),
                        child: Text(
                          '+$hidden',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 8,
                            height: 1.1,
                            fontWeight: FontWeight.w600,
                            color:
                                scheme.onSurfaceVariant.withValues(alpha: 0.8),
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

/// 一条彩色条：淡色底 + 左侧色条 + 标题，和任务列表的左侧色带是同一套语言。
///
/// 高度 14、左右内边距 3、左侧色条 2dp：这些都是从「格子只有 48dp 宽」
/// 反推出来的——每省下 1dp 水平空间，标题就能多露半个字。
class _Bar extends StatelessWidget {
  const _Bar({required this.title, required this.color, this.done = false});

  final String title;
  final Color color;
  final bool done;

  /// 条高 13 + 间距 1，和 _DayCell._barStep 配套。
  static const double height = 13;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: height,
      margin: const EdgeInsets.only(bottom: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: done ? 0.10 : 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border(
          left: BorderSide(
            color: color.withValues(alpha: done ? 0.45 : 0.9),
            width: 2,
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      alignment: Alignment.centerLeft,
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 8.2,
          height: 1.15,
          letterSpacing: 0,
          fontWeight: FontWeight.w500,
          color:
              done ? scheme.onSurfaceVariant.withValues(alpha: 0.6) : color,
          decoration: done ? TextDecoration.lineThrough : null,
        ),
      ),
    );
  }
}
