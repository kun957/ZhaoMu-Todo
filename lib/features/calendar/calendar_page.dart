import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/holidays.dart';
import '../../core/lunar_calendar.dart';
import '../../core/scroll_behavior.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import '../tasks/bulk_move_page.dart';
import '../tasks/task_providers.dart';
import 'calendar_event_sheet.dart';
import 'calendar_providers.dart';

/// 日程概览：一个月一张网格，左右滑动翻月。
///
/// 点某一天会把它设为首页的选中日期，并跳回首页。
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({super.key});

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  /// 以首次构建时可见的那个月为原点，从中间页起步、前后各留 600 个月（50 年），
  /// 往哪个方向都能一直滑，实感就是「无限翻月」。
  static const int _originPage = 600;
  static const int _pageCount = _originPage * 2 + 1;

  late final DateTime _originMonth;
  late final PageController _controller;
  late int _page;

  /// 程序性翻月（点「今天」等）时忽略 onPageChanged 的回写，
  /// 否则可见月份会被改成动画途经的那几个月。
  bool _jumping = false;

  @override
  void initState() {
    super.initState();
    _originMonth = startOfMonth(ref.read(visibleMonthProvider));
    // 以当前可见月份为起点，页面被重建时不会突然跳回本月
    _page = _pageOf(ref.read(visibleMonthProvider));
    _controller = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 第 [page] 页对应的月份。
  DateTime _monthAt(int page) => addMonths(_originMonth, page - _originPage);

  /// 某个月落在第几页。按「年 × 12 + 月」的差值算，跨年不会错位。
  int _pageOf(DateTime month) {
    final target = startOfMonth(month);
    final offset = (target.year - _originMonth.year) * 12 +
        (target.month - _originMonth.month);
    return (_originPage + offset).clamp(0, _pageCount - 1);
  }

  /// 把网格滚到 [page] 那一个月。
  Future<void> _goToPage(int page) async {
    if (!_controller.hasClients || page == _page) return;
    final distance = (page - _page).abs();
    _jumping = true;
    _page = page;
    if (distance > 2) {
      // 一次跳很远（比如从去年的某个月点「今天」）时不逐月扫过去，直接落点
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
    // 动画要是被用户中途拖走，就以真正停下的那个月为准，
    // 免得标题写着这个月、网格还停在上个月。
    final actual = _controller.page?.round() ?? page;
    if (actual != page) _onPageChanged(actual);
  }

  /// 用户把某个月滑到眼前：只换可见月份，选中日期不动。
  void _onPageChanged(int page) {
    if (_jumping) return;
    _page = page;
    _syncVisibleMonth(_monthAt(page));
  }

  void _syncVisibleMonth(DateTime month) {
    final current = ref.read(visibleMonthProvider);
    if (current.year == month.year && current.month == month.month) return;
    ref.read(visibleMonthProvider.notifier).state = month;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final month = ref.watch(visibleMonthProvider);
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(month));
    final deviceResult = asyncEvents.valueOrNull;
    final deviceEvents = deviceResult?.events ?? const <DeviceEvent>[];
    final tasks = asyncTasks.valueOrNull ?? const <Task>[];

    // 可见月份被别处改掉（点「今天」）时，网格跟着滑过去。
    ref.listen<DateTime>(visibleMonthProvider, (previous, next) {
      if (_pageOf(next) == _page) return;
      // 布局阶段不能直接驱动 ScrollController，等这一帧结束再滚
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _goToPage(_pageOf(ref.read(visibleMonthProvider)));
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
                _CalendarHeader(
                  month: month,
                  total: tasks.length,
                  doneCount: tasks.where((t) => t.done).length,
                  eventCount: deviceEvents.length,
                  loadingEvents: asyncEvents.isLoading,
                  onToday: _jumpToToday,
                  onRefresh: () => refreshDeviceCalendar(ref),
                  onBulkMove: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const BulkMovePage(),
                    ),
                  ),
                ),
                // 系统日历读不到时，明确告诉用户原因，而不是让格子空着让人猜
                if (deviceResult?.hasError ?? false)
                  _CalendarHint(
                    message: deviceResult!.error!,
                    onRetry: () => refreshDeviceCalendar(ref),
                  ),
                Expanded(
                  // 左右滑动翻月：一个月一页，日期网格和「本月概览」一起滑
                  child: ScrollConfiguration(
                    // 桌面端默认只认触摸拖拽；放开鼠标/触控板才能在电脑上滑动翻月
                    behavior: const DragAnywhereScrollBehavior(),
                    child: PageView.builder(
                      controller: _controller,
                      onPageChanged: _onPageChanged,
                      itemCount: _pageCount,
                      itemBuilder: (context, index) => _MonthPage(
                        month: _monthAt(index),
                        today: today,
                        selected: selected,
                        onSelectDay: _selectDay,
                      ),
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

  /// 「今天」：可见月份和选中日期都拉回今天，但留在日历页。
  ///
  /// 这里刻意不切回首页：用户是在日历里翻到别处想「复位」，
  /// 一按就把人甩去首页，反而要再点一次「日历」才能回来。
  /// 想看今天有哪些事，点某一天（[_selectDay]）即可回首页。
  void _jumpToToday() {
    final today = ref.read(todayProvider);
    ref.read(selectedDateProvider.notifier).state = today;
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(today);
  }

  /// 点格子里的某天：选中它并跳回首页那天。
  void _selectDay(DateTime day) {
    ref.read(selectedDateProvider.notifier).state = startOfDay(day);
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(day);
    ref.read(homeTabProvider.notifier).state = 0;
  }
}

/// 单个月份的一页：日期网格 + 本月概览，可上下滚动、下拉刷新。
///
/// 每页各自取自己那个月的数据，翻页时不用整页重建；
/// 竖向滚动位置也各自独立，翻回来不会被相邻的月份带跑。
class _MonthPage extends ConsumerWidget {
  const _MonthPage({
    required this.month,
    required this.today,
    required this.selected,
    required this.onSelectDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final ValueChanged<DateTime> onSelectDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(month));
    final deviceEvents =
        asyncEvents.valueOrNull?.events ?? const <DeviceEvent>[];

    final byDay = <DateTime, List<Task>>{};
    for (final task in asyncTasks.valueOrNull ?? const <Task>[]) {
      final due = task.dueAt;
      if (due == null) continue;
      byDay.putIfAbsent(startOfDay(due), () => <Task>[]).add(task);
    }

    // 跨天日程在它覆盖的每一天都放一份：22:00 → 次日 02:00 的会，
    // 不能只在开始那天闪一下，第二天也得看得到。
    final eventsByDay = <DateTime, List<DeviceEvent>>{};
    for (final event in deviceEvents) {
      for (final day in event.coveringDays) {
        eventsByDay.putIfAbsent(day, () => <DeviceEvent>[]).add(event);
      }
    }

    final days = monthGrid(month);

    // 本月概览的原始数据
    final stats = _MonthStats.from(
      month: month,
      today: today,
      byDay: byDay,
      eventsByDay: eventsByDay,
    );

    return RefreshIndicator(
      onRefresh: () async {
        refreshDeviceCalendar(ref);
        // 等这一轮日历读取落地，避免指示器一闪而过
        await ref.read(monthDeviceEventsProvider(month).future);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 月份卡片自带星期表头（约 34）和行分隔线。
          // 优先保证「月历 + 本月概览」整体一屏放得下，
          // 所以先给概览预留一块高度，再把剩下的分给每一行。
          final rowCount = _rowsWithContent(days, month);
          const headerHeight = 34.0;
          // 概览卡片在手机上通常折成两排，预留 96dp
          const summaryReserve = 96.0;
          final available =
              constraints.maxHeight - headerHeight - summaryReserve - 24;
          final fitHeight = available / rowCount;
          // 一格要塞下「日期数字 + 农历 + 3 条标题条 + 「+N」」大约要 106dp。
          // 一屏放不下时宁可让整页滚一下，也别把格子压到只露得出一条待办。
          // 上限 126：平板 / 横屏时不让格子拉成一大片空白。
          final cellHeight = fitHeight.clamp(106.0, 126.0).toDouble();
          // 一屏放不下时的滚动下限：跟着内容走，不强行撑满，
          // 月历矮的时候概览也不会被拉出大片空白。
          final scrollMinHeight =
              (constraints.maxHeight - 16).clamp(0.0, 1200.0);
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: scrollMinHeight),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _MonthCard(
                    month: month,
                    today: today,
                    selected: selected,
                    days: days,
                    cellHeight: cellHeight,
                    byDay: byDay,
                    eventsByDay: eventsByDay,
                    onSelectDay: onSelectDay,
                  ),
                  // 卡片下方放本月概览，把大块留白变成有用信息
                  _MonthSummaryCard(stats: stats),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 顶部区域：把「标题 + 统计」和「月份 + 操作」压成一块，
/// 统计用彩色小圆点 + 数字，代替一长串灰字。
class _CalendarHeader extends StatelessWidget {
  const _CalendarHeader({
    required this.month,
    required this.total,
    required this.doneCount,
    required this.eventCount,
    required this.loadingEvents,
    required this.onToday,
    required this.onRefresh,
    required this.onBulkMove,
  });

  final DateTime month;
  final int total;
  final int doneCount;
  final int eventCount;
  final bool loadingEvents;
  final VoidCallback onToday;
  final VoidCallback onRefresh;
  final VoidCallback onBulkMove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pending = total - doneCount;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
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
                    const SizedBox(width: 8),
                    if (loadingEvents)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              // 「回到今天」做成实心小胶囊，主操作更醒目
              _TodayPill(onPressed: onToday),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatChip(
                color: scheme.primary,
                label: '待完成',
                value: '$pending',
              ),
              _StatChip(
                color: scheme.outline,
                label: '已完成',
                value: '$doneCount',
              ),
              if (eventCount > 0)
                _StatChip(
                  color: scheme.tertiary,
                  label: '日程',
                  value: '$eventCount',
                ),
              const SizedBox(width: 2),
              _HeaderIconButton(
                tooltip: '批量移动待办',
                icon: Icons.drive_file_move_outlined,
                onPressed: onBulkMove,
              ),
              _HeaderIconButton(
                tooltip: '重新读取系统日历',
                icon: Icons.refresh,
                onPressed: onRefresh,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 统计小胶囊：一个色点 + 名称 + 数字。
class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            value,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

/// 「回到今天」胶囊按钮。
class _TodayPill extends StatelessWidget {
  const _TodayPill({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primaryContainer.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
    );
  }
}

/// 统一尺寸的圆形图标按钮，避免 Row 里各控件高度不一致导致基线跳动。
class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        foregroundColor: scheme.onSurfaceVariant,
        minimumSize: const Size(34, 34),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

/// 系统日历读取失败时的提示条。
///
/// 排障信息：很多人以为「加了日程 App 就该自动出现」，实际上没权限、
/// 手机上没有任何日历账户、或者系统读取报错，都会导致一条日程都读不到。
/// 把原因直接摆在页面上，比让用户对着空日历发愣有用。
class _CalendarHint extends StatelessWidget {
  const _CalendarHint({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(kRadius),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.calendar_month_outlined,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '系统日历：$message',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 网格里有本月日期的行数（4~6）。
///
/// 固定渲染 42 格会在月末多出一整行空行，白白占掉高度；
/// 这里算到真正含本月日期的最后一行，让整月刚好铺满一屏。
int _rowsWithContent(List<DateTime> days, DateTime month) {
  for (var row = 5; row >= 0; row--) {
    final hasInMonth = List.generate(7, (col) => days[row * 7 + col])
        .any((d) => d.month == month.month && d.year == month.year);
    if (hasInMonth) return row + 1;
  }
  return 6;
}

/// 本月概览的统计数据。
class _MonthStats {
  const _MonthStats({
    required this.activeDays,
    required this.busiestDay,
    required this.busiestCount,
    required this.eventCount,
    required this.eventDays,
    required this.remainingAfterToday,
    required this.upcomingDay,
    required this.holidays,
  });

  /// 本月有安排的天数
  final int activeDays;

  /// 最忙的一天（本月内），没有安排时为 null
  final DateTime? busiestDay;
  final int busiestCount;

  /// 本月系统日历日程条数与覆盖天数
  final int eventCount;
  final int eventDays;

  /// 今天之后还剩多少条未完成任务
  final int remainingAfterToday;

  /// 今天之后最近有安排的一天
  final DateTime? upcomingDay;

  /// 本月法定节假日：放假天数、调休上班天数、节日名单
  final MonthHolidays holidays;

  factory _MonthStats.from({
    required DateTime month,
    required DateTime today,
    required Map<DateTime, List<Task>> byDay,
    required Map<DateTime, List<DeviceEvent>> eventsByDay,
  }) {
    bool inMonth(DateTime d) => d.year == month.year && d.month == month.month;

    var activeDays = 0;
    DateTime? busiestDay;
    var busiestCount = 0;
    var remainingAfterToday = 0;
    DateTime? upcomingDay;
    for (final entry in byDay.entries) {
      final day = entry.key;
      if (!inMonth(day)) continue;
      final list = entry.value;
      if (list.isEmpty) continue;
      activeDays++;
      if (list.length > busiestCount) {
        busiestCount = list.length;
        busiestDay = day;
      }
      final pending = list.where((t) => !t.done).length;
      if (day.isAfter(today) && pending > 0) {
        remainingAfterToday += pending;
        if (upcomingDay == null || day.isBefore(upcomingDay)) {
          upcomingDay = day;
        }
      }
    }

    // 日历日程：只统计本月。跨天日程在两天各有一份，
    // 按 id 去重，否则一条两天的事件会被算成两条
    final eventIds = <String>{};
    final eventDaySet = <DateTime>{};
    for (final entry in eventsByDay.entries) {
      if (!inMonth(entry.key)) continue;
      if (entry.value.isEmpty) continue;
      eventIds.addAll(entry.value.map((event) => event.id));
      eventDaySet.add(entry.key);
    }

    return _MonthStats(
      activeDays: activeDays,
      busiestDay: busiestDay,
      busiestCount: busiestCount,
      eventCount: eventIds.length,
      eventDays: eventDaySet.length,
      remainingAfterToday: remainingAfterToday,
      upcomingDay: upcomingDay,
      holidays: MonthHolidays.of(month.year, month.month),
    );
  }
}

/// 本月概览卡片：把日历下方的留白换成几条有用信息。
class _MonthSummaryCard extends StatelessWidget {
  const _MonthSummaryCard({required this.stats});

  final _MonthStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final items = <({IconData icon, String label, String value})>[
      (
        icon: Icons.event_available_outlined,
        label: '有安排的天数',
        value: '${stats.activeDays} 天',
      ),
      (
        icon: Icons.celebration_outlined,
        label: '放假天数',
        value:
            stats.holidays.offDays == 0 ? '无' : '${stats.holidays.offDays} 天',
      ),
      if (stats.holidays.workDays > 0)
        (
          icon: Icons.work_outline,
          label: '调休上班',
          value: '${stats.holidays.workDays} 天',
        ),
      if (stats.holidays.names.isNotEmpty)
        (
          icon: Icons.celebration_outlined,
          label: '节日',
          // 节日名已经在格子里标过了，这里只列名字，不重复「放假天数」
          value: stats.holidays.names.join('、'),
        ),
      if (stats.busiestDay != null)
        (
          icon: Icons.local_fire_department_outlined,
          label: '最忙的一天',
          value: '${stats.busiestDay!.month}/${stats.busiestDay!.day}'
              ' · ${stats.busiestCount} 条',
        ),
      if (stats.eventCount > 0)
        (
          icon: Icons.calendar_month_outlined,
          label: '系统日程',
          value: '${stats.eventCount} 条 · ${stats.eventDays} 天',
        ),
      (
        icon: Icons.schedule_outlined,
        label: '今天之后待完成',
        value: stats.remainingAfterToday == 0
            ? '已清空'
            : '${stats.remainingAfterToday} 条',
      ),
      if (stats.upcomingDay != null)
        (
          icon: Icons.arrow_forward_outlined,
          label: '下一个有安排',
          value: '${stats.upcomingDay!.month}/${stats.upcomingDay!.day}',
        ),
    ];

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(kRadius + 4),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.insights_outlined, size: 15, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                '本月概览',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                _SummaryTile(
                  icon: item.icon,
                  label: item.label,
                  value: item.value,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 概览里的一小块：图标 + 名称 + 数值。
class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

/// 整月卡片：白底一张圆角大卡片，里面是星期表头和 6×7 网格。
///
/// 之前是「透明底 + 满屏细网格线」，空月份看起来像一张没画完的表。
/// 现在收进一张卡片里，用留白和圆点表达「哪天有事」，
/// 网格线只保留极淡的行分隔，视觉重量立刻降下来。
class _MonthCard extends StatelessWidget {
  const _MonthCard({
    required this.month,
    required this.today,
    required this.selected,
    required this.days,
    required this.cellHeight,
    required this.byDay,
    required this.eventsByDay,
    required this.onSelectDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final List<DateTime> days;
  final double cellHeight;
  final Map<DateTime, List<Task>> byDay;
  final Map<DateTime, List<DeviceEvent>> eventsByDay;
  final ValueChanged<DateTime> onSelectDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    // 只有当最后一行含有本月日期时才渲染，避免月末多出一整行空行
    final lastRowWithContent = _rowsWithContent(days, month) - 1;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(kRadius + 4),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _WeekdayHeader(),
          for (var row = 0; row <= lastRowWithContent; row++) ...[
            if (row > 0)
              Divider(
                height: 1,
                thickness: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.22),
              ),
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
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 星期表头：周末用更淡的颜色，和平时区分开。
class _WeekdayHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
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

  /// 点「+N」：弹出当天完整安排；在里面点某条日程，再接着弹它的详情。
  Future<void> _openAgenda(BuildContext context) async {
    final picked = await showDayAgenda(
      context,
      day: day,
      tasks: tasks,
      events: events,
    );
    if (picked != null && context.mounted) {
      await showDeviceEventDetail(context, picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inMonth = day.month == month.month && day.year == month.year;
    final isWeekend = day.weekday >= 6;

    // 数字圆点直径：格子矮时等比缩小，避免小屏上「圆点 + 农历 + 内容」撑破格子。
    final markSize = height < 64 ? 22.0 : 26.0;

    // 农历放在日期数字正下方（和主流日历一致）：格子只有约 50dp 宽，
    // 两个字塞不进数字两侧的空隙，放下面才有位置。
    final lunar = lunarFor(day);
    final lunarLabel = inMonth ? lunar?.shortLabel : null;
    final lunarEmphasis = lunar?.isFestivalDay ?? false;
    final lunarHeight = lunarLabel == null ? 0.0 : 12.0;

    // 日期区 = 数字圆点 + 农历一行；内容区放标题条和「+N」。
    // 末尾留 4dp：既抵消选中态 1.2dp 描边对内容区的挤占，也给取整误差兜底。
    final dateAreaHeight = markSize + lunarHeight;
    final bodyHeight =
        (height - 6 - dateAreaHeight - 3 - 4).clamp(0.0, double.infinity);

    // 每条标题条占 15dp（13 行高 + 2 间距）；系统日程条同样 15dp；
    // 「+N」是一行 9dp 的小字，不带底色，不会再被格子底边裁掉。
    // 最多给 3 条：格子拉高后，一天有几件待办能一眼看全，不用点进去数。
    var visibleCount = math.min(3, tasks.length);
    var showEvent = false;

    // 先试着给系统日程留一条（它带时间点，信息密度比标题高）
    if (events.isNotEmpty &&
        visibleCount * 15 + 15 + (tasks.length > visibleCount ? 9 : 0) <=
            bodyHeight) {
      showEvent = true;
    }

    // 高度不够时逐条减少标题，直到「标题 + 日程 + +N」都放得下
    var hiddenCount = 0;
    while (visibleCount > 0) {
      // 日程也参与「+N」：只显示了一条时，其余的必须让人知道还有多少，
      // 否则同一天 3 条日程只会露出 1 条，剩下 2 条不声不响地消失
      hiddenCount =
          tasks.length - visibleCount + (events.length - (showEvent ? 1 : 0));
      final need = visibleCount * 15 +
          (showEvent ? 15 : 0) +
          (hiddenCount > 0 ? 9 : 0);
      if (need <= bodyHeight) break;
      visibleCount -= 1;
    }

    final visibleTasks = tasks.take(visibleCount).toList();
    hiddenCount =
        tasks.length - visibleCount + (events.length - (showEvent ? 1 : 0));
    final hasMore = hiddenCount > 0;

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
        // 选中态：只用内描边 + 极淡底色标出，避免整格染色把内容压暗
        decoration: BoxDecoration(
          color: isSelected
              ? scheme.primaryContainer.withValues(alpha: 0.18)
              : null,
          borderRadius: BorderRadius.circular(8),
          border: isSelected
              ? Border.all(
                  color: scheme.primary.withValues(alpha: 0.45),
                  width: 1.2,
                )
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(2, 4, 2, 2),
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
                                    fontSize: markSize < 26 ? 11.5 : 12.5,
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
                  const SizedBox(height: 3),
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
                            if (showEvent)
                              _EventLine(
                                event: events.first,
                                day: day,
                                onTap: () => showDeviceEventDetail(
                                  context,
                                  events.first,
                                ),
                              ),
                            if (hasMore)
                              // 「+N」以前点了没反应，被折叠的内容等于不存在；
                              // 现在点开是当天完整安排（待办 + 日程都在里面）
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _openAgenda(context),
                                child: SizedBox(
                                  height: 9,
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
