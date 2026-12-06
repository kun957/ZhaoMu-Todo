import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/holidays.dart';
import '../../core/lunar_calendar.dart';
import '../../core/scroll_behavior.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import '../tasks/task_providers.dart';
import '../tasks/widgets/quick_add_sheet.dart';
import 'calendar_filter.dart';
import 'calendar_providers.dart';
import 'month_picker_sheet.dart';

/// 全屏月视图：一整月的全局概览，左右滑翻月。
///
/// 和日历页分工：日历页是「工作台」（一周条 + 当天议程，看今天做什么），
/// 这一页是「地图」（整月铺开、按颜色看这个月被什么占满）。
///
/// 之所以从日历页里拆出来：以前整月网格和当天议程挤在同一屏，靠上下拖拽
/// 折叠来分高度——拖拽和下面议程的滚动抢手势，怎么调都不顺，格子又矮到
/// 只放得下一两个点。拆开之后两边都松了：日历页不再需要折叠开关，
/// 这一页则能把格子拉高到放得下 3 条彩色条。
class MonthOverviewPage extends ConsumerStatefulWidget {
  const MonthOverviewPage({super.key, required this.initialMonth});

  /// 第一次打开时显示哪个月。
  final DateTime initialMonth;

  @override
  ConsumerState<MonthOverviewPage> createState() => _MonthOverviewPageState();
}

class _MonthOverviewPageState extends ConsumerState<MonthOverviewPage> {
  /// 前后各留 240 个月（20 年），实感就是「一直能往前翻」。
  static const int _originPage = 240;
  static const int _pageCount = _originPage * 2 + 1;

  late final DateTime _originMonth;
  late final PageController _controller;
  late int _page;

  /// 程序性翻月（点「今天」）时不回写可见月份，否则会途经好几个月。
  bool _jumping = false;

  @override
  void initState() {
    super.initState();
    _originMonth = startOfMonth(widget.initialMonth);
    _controller = PageController(initialPage: _originPage);
    _page = _originPage;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  DateTime _monthAt(int page) => addMonths(_originMonth, page - _originPage);

  Future<void> _goToMonth(DateTime month) async {
    final target = startOfMonth(month);
    final offset = (target.year - _originMonth.year) * 12 +
        (target.month - _originMonth.month);
    final page = (_originPage + offset).clamp(0, _pageCount - 1);
    if (!_controller.hasClients || page == _page) return;
    final distance = (page - _page).abs();
    _jumping = true;
    _page = page;
    if (distance > 2) {
      _controller.jumpToPage(page);
    } else {
      await _controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
    if (!mounted) return;
    _jumping = false;
  }

  void _onPageChanged(int page) {
    if (_jumping) return;
    _page = page;
    final month = _monthAt(page);
    final current = ref.read(visibleMonthProvider);
    if (current.year == month.year && current.month == month.month) return;
    ref.read(visibleMonthProvider.notifier).state = month;
  }

  Future<void> _pickMonth() async {
    final picked = await showMonthPicker(
      context,
      current: ref.read(visibleMonthProvider),
    );
    if (picked == null || !mounted) return;
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(picked);
    await _goToMonth(picked);
  }

  void _jumpToToday() {
    final today = ref.read(todayProvider);
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(today);
    _goToMonth(today);
  }

  Future<void> _addTaskOn(DateTime day) async {
    await showQuickAddSheet(
      context,
      dueAt: startOfDay(day),
      hint: '${day.month}月${day.day}日要做什么',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final month = ref.watch(visibleMonthProvider);
    final filter = ref.watch(calendarFilterProvider);

    // 可见月份被别处改掉（日历页点今天、点月份标题）时，页面跟着滑过去。
    ref.listen<DateTime>(visibleMonthProvider, (previous, next) {
      if (_monthAt(_page).year == next.year &&
          _monthAt(_page).month == next.month) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _goToMonth(ref.read(visibleMonthProvider));
      });
    });

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(
                  month: month,
                  onBack: () => Navigator.of(context).maybePop(),
                  onPickMonth: _pickMonth,
                  onToday: _jumpToToday,
                ),
                _FilterRow(
                  filter: filter,
                  onFilter: (next) =>
                      ref.read(calendarFilterProvider.notifier).state = next,
                ),
                Expanded(
                  child: ScrollConfiguration(
                    // 桌面端默认只认触摸拖拽，放开鼠标/触控板才能滑动翻月
                    behavior: const DragAnywhereScrollBehavior(),
                    child: PageView.builder(
                      controller: _controller,
                      onPageChanged: _onPageChanged,
                      itemCount: _pageCount,
                      itemBuilder: (context, index) {
                        final pageMonth = _monthAt(index);
                        return _MonthOverview(
                          month: pageMonth,
                          today: today,
                          selected: selected,
                          filter: filter,
                          onSelectDay: (day) =>
                              Navigator.of(context).pop(day),
                          onLongPressDay: _addTaskOn,
                        );
                      },
                    ),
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

/// 顶栏：返回、月份（点开年月面板）、回到今天。
class _Header extends StatelessWidget {
  const _Header({
    required this.month,
    required this.onBack,
    required this.onPickMonth,
    required this.onToday,
  });

  final DateTime month;
  final VoidCallback onBack;
  final VoidCallback onPickMonth;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 12, 2),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回日历',
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back, size: 20),
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(
              foregroundColor: scheme.onSurfaceVariant,
              minimumSize: const Size(36, 36),
              padding: EdgeInsets.zero,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(kRadius),
                child: InkWell(
                  onTap: onPickMonth,
                  borderRadius: BorderRadius.circular(kRadius),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(2, 2, 4, 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            monthTitle(month),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.expand_more,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Material(
            color: scheme.primaryContainer.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onToday,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text(
                  '今天',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 筛选条：和日历页共用同一个状态，切过去看什么这边也跟着变。
class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.filter, required this.onFilter});

  final CalendarFilter filter;
  final ValueChanged<CalendarFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
      child: Row(
        children: [
          for (final option in CalendarFilter.values) ...[
            if (option != CalendarFilter.values.first) const SizedBox(width: 6),
            Material(
              color: filter == option
                  ? scheme.primaryContainer.withValues(alpha: 0.75)
                  : scheme.surface,
              borderRadius: BorderRadius.circular(999),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onFilter(option),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: filter == option
                          ? scheme.primary.withValues(alpha: 0.45)
                          : scheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    option.label,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      fontWeight: filter == option
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: filter == option
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const Spacer(),
          // 交互说明放一行小字：这一页和日历页长得像，但点一下是「回去」，
          // 不写清楚容易被当成又一层月历。
          Flexible(
            child: Text(
              '点一天回去',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一页 = 一个月：星期表头 + 6 行日期格，固定 6 行不随月份变。
///
/// 固定 6 行而不是按行数裁：左右翻月时格子高度不会忽高忽低，
/// 底部也不会留一条时有时无的空白。
class _MonthOverview extends ConsumerWidget {
  const _MonthOverview({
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

    return LayoutBuilder(
      builder: (context, constraints) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _WeekdayHeader(height: 28, compact: false),
              // 6 行用 Expanded 均分，而不是先算 cellHeight 再乘回去：
              // 算高度那条路只要漏掉一处内边距就会溢出（首版就多算了 10dp），
              // 交给布局分配，多高都不会撑破。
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
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 1.5),
                                child: _OverviewDayCell(
                                  day: days[row * 7 + col],
                                  month: month,
                                  height: rowConstraints.maxHeight,
                                  isToday:
                                      isSameDay(days[row * 7 + col], today),
                                  isSelected:
                                      isSameDay(days[row * 7 + col], selected),
                                  tasks: byDay[days[row * 7 + col]] ??
                                      const <Task>[],
                                  events: eventsByDay[days[row * 7 + col]] ??
                                      const <DeviceEvent>[],
                                  onTap: () =>
                                      onSelectDay(days[row * 7 + col]),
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
      },
    );
  }
}

/// 星期表头，和月历保持同一套（周一起始，周末淡一档）。
class _WeekdayHeader extends StatelessWidget {
  const _WeekdayHeader({required this.height, required this.compact});

  final double height;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      height: height,
      child: Padding(
        padding: EdgeInsets.fromLTRB(4, compact ? 4 : 8, 4, compact ? 2 : 6),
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

/// 一天：日期 + 最多 3 条彩色条 + 「+N」。
///
/// 每条待办用自己的标记色（没选色时按优先级兜底），系统日程统一用第三色，
/// 这样一眼就能分出「哪些是这月要干的活、哪些是外面排进来的会」。
class _OverviewDayCell extends StatelessWidget {
  const _OverviewDayCell({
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
    // 月视图格子高（真机上约 100–130dp），最多摊 4 条：再多就变成一列
    // 读不出来的小字，不如折成「+N」回日历页看议程。
    var barCapacity = (barArea / _barStep).floor().clamp(0, 4);

    // 在月内的日子才铺内容：相邻月那几天只留日期，否则月初月末会糊成一片。
    final total = inMonth ? tasks.length + events.length : 0;
    // 有折叠时必须给「+N」留一行：不然摊满 4 条之后剩下的高度不够 9dp，
    // 「+N」被判为放不下直接不画 —— 用户看到 4 条完全不知道还有第 5 条。
    if (total > barCapacity &&
        barArea - barCapacity * _barStep < 9 &&
        barCapacity > 1) {
      barCapacity -= 1;
    }
    final entries = <Widget>[];
    if (inMonth) {
      var used = 0;
      for (final task in tasks) {
        if (used >= barCapacity) break;
        entries.add(
          _OverviewBar(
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
        if (used >= barCapacity) break;
        // 日程只写标题：格子只有约 50dp 宽，前面再挂一个「09:30」
        // 会把标题整个挤成省略号，反而什么都看不出来。时间点开议程就有。
        entries.add(
          _OverviewBar(title: event.title, color: scheme.tertiary),
        );
        used++;
      }
    }
    final hidden = total - entries.length;
    // 「+N」只在放得下时显示：格子矮到连一条都排不开，硬塞反而压住日期。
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
                                ? const Color(0xFFCF4A3F).withValues(alpha: 0.14)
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
class _OverviewBar extends StatelessWidget {
  const _OverviewBar({
    required this.title,
    required this.color,
    this.done = false,
  });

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
          left: BorderSide(color: color.withValues(alpha: done ? 0.45 : 0.9), width: 2.5),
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
          color: done
              ? scheme.onSurfaceVariant.withValues(alpha: 0.6)
              : color,
          decoration: done ? TextDecoration.lineThrough : null,
        ),
      ),
    );
  }
}
