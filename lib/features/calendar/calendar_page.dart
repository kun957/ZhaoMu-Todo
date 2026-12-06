import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/scroll_behavior.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import '../tasks/all_tasks_page.dart';
import '../tasks/bulk_move_page.dart';
import '../tasks/task_providers.dart';
import '../tasks/widgets/quick_add_sheet.dart';
import 'calendar_filter.dart';
import 'calendar_layout.dart';
import 'calendar_providers.dart';
import 'day_agenda_panel.dart';
import 'month_grid.dart';
import 'month_picker_sheet.dart';
import 'month_summary.dart';

/// 日历：上个月历、下当天议程，左右滑动翻月。
///
/// 和以前最大的不同：**点某一天不再跳回首页**。点一下只是把下面的议程换成
/// 那一天，勾完成、改期、加新待办都在这一页做完；想去首页看那天的完整页面，
/// 点议程右上角的「进入这一天」。月视图因此从「导航图」变成了能待住的地方。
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
    final collapsed = ref.watch(calendarCollapsedProvider);
    final filter = ref.watch(calendarFilterProvider);
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(month));
    final deviceResult = asyncEvents.valueOrNull;
    final deviceEvents = deviceResult?.events ?? const <DeviceEvent>[];
    final tasks = asyncTasks.valueOrNull ?? const <Task>[];

    // 预热前后两个月：翻页时数据已经在缓存里，不会先白一下再长出来。
    // 用 listen 而不是 watch —— 数据回来只需进缓存，不需要重建整页；
    // 离开这个月之后监听自动取消，最近三个月的缓存也跟着释放。
    ref.listen(monthDeviceEventsProvider(addMonths(month, -1)), (_, __) {});
    ref.listen(monthDeviceEventsProvider(addMonths(month, 1)), (_, __) {});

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
                  loadingEvents: asyncEvents.isLoading,
                  collapsed: collapsed,
                  filter: filter,
                  onFilter: (next) =>
                      ref.read(calendarFilterProvider.notifier).state = next,
                  taskCount: tasks.length,
                  eventCount: deviceEvents.map((e) => e.id).toSet().length,
                  highCount:
                      tasks.where((t) => t.priority >= 2).length,
                  onPickMonth: _pickMonth,
                  onToggleFold: () =>
                      ref.read(calendarCollapsedProvider.notifier).toggle(),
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
                  // 左右滑动翻月：一个月一页，月历和当天议程一起滑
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
                        collapsed: collapsed,
                        filter: filter,
                        onSelectDay: _selectDay,
                        onOpenDay: _openDay,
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

  /// 点月份标题：弹出年月面板，选哪个月就跳到哪个月。
  ///
  /// 翻页本身由 [visibleMonthProvider] 的监听驱动（见 build 里的 ref.listen），
  /// 这里只负责把选中的月份写回去——一次跳很远时 _goToPage 会直接落点，
  /// 不会逐月动画过去。
  Future<void> _pickMonth() async {
    final picked = await showMonthPicker(
      context,
      current: ref.read(visibleMonthProvider),
    );
    if (picked == null || !mounted) return;
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(picked);
  }

  /// 「今天」：可见月份和选中日期都拉回今天，但留在日历页。
  ///
  /// 这里刻意不切回首页：用户是在日历里翻到别处想「复位」，
  /// 一按就把人甩去首页，反而要再点一次「日历」才能回来。
  void _jumpToToday() {
    final today = ref.read(todayProvider);
    ref.read(selectedDateProvider.notifier).state = today;
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(today);
  }

  /// 点格子里的某天：只选中，议程在原地换到那天。
  ///
  /// 以前这里会顺手把首页 tab 切过去，等于「想看一眼这天的安排」要付一次
  /// 离开页面的代价。现在要离开得自己点「进入这一天」。
  void _selectDay(DateTime day) {
    ref.read(selectedDateProvider.notifier).state = startOfDay(day);
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(day);
  }

  /// 显式离开日历：首页切到那一天。
  void _openDay(DateTime day) {
    _selectDay(day);
    ref.read(homeTabProvider.notifier).state = 0;
  }
}

/// 单个月份的一页：可折叠的月历 + 当天议程 + 本月小结。
class _MonthPage extends ConsumerWidget {
  const _MonthPage({
    required this.month,
    required this.today,
    required this.selected,
    required this.collapsed,
    required this.filter,
    required this.onSelectDay,
    required this.onOpenDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final bool collapsed;
  final CalendarFilter filter;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<DateTime> onOpenDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(month));
    final deviceEvents =
        asyncEvents.valueOrNull?.events ?? const <DeviceEvent>[];

    // 按筛选铺到每一天：网格、议程、本月小结共用这一份，不会出现
    // 「格子里没了、下面的议程还在」这种前后不一致。
    final byDay = groupTasksByDay(
      asyncTasks.valueOrNull ?? const <Task>[],
      filter,
    );
    final eventsByDay = groupEventsByDay(deviceEvents, filter);

    final days = monthGrid(month);
    final rows = rowsWithContent(days, month);

    // 用户滑到别的月份时，选中日期可能不在这一屏。这时议程改用本月第一个
    // 有安排的日子——否则标题写着 12 月，议程却还在讲 11 月 17 日。
    // 只影响这一页怎么显示，不动全局选中日期。
    final day = _effectiveSelection(month, selected, byDay, eventsByDay);

    final stats = MonthStats.from(
      month: month,
      today: today,
      byDay: byDay,
      eventsByDay: eventsByDay,
    );

    final dayTasks = byDay[day] ?? const <Task>[];
    final dayEvents = eventsByDay[day] ?? const <DeviceEvent>[];

    return LayoutBuilder(
      builder: (context, constraints) {
        // 窗口太矮（横屏手机、桌面小窗）时不管用户偏好，一律收起成周条：
        // 硬撑整月会把下面的议程挤到只剩一条缝，反而什么都做不了。
        final forceStrip = constraints.maxHeight < 420;
        final folded = collapsed || forceStrip;

        // 整月态给议程留出至少 42% 的高度，其余给网格；格子高度夹在
        // 40–78 之间——低于 40 连日期都摆不开，高于 78 在平板上会拉成空白。
        final reserve = (constraints.maxHeight * 0.42).clamp(150.0, 340.0);
        final cellHeight = ((constraints.maxHeight -
                    reserve -
                    kWeekdayHeaderHeight -
                    (rows - 1)) /
                rows)
            .clamp(40.0, 78.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _FoldableMonthCard(
                month: month,
                today: today,
                selected: day,
                days: days,
                rows: rows,
                cellHeight: cellHeight,
                collapsed: folded,
                forceStrip: forceStrip,
                byDay: byDay,
                eventsByDay: eventsByDay,
                onSelectDay: onSelectDay,
                onOpenDay: onOpenDay,
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  refreshDeviceCalendar(ref);
                  // 等这一轮日历读取落地，避免指示器一闪而过
                  await ref.read(monthDeviceEventsProvider(month).future);
                },
                child: DayAgendaPanel(
                  day: day,
                  tasks: dayTasks,
                  events: dayEvents,
                  onOpenDay: () => onOpenDay(day),
                  footer: MonthSummaryStrip(
                    stats: stats,
                    onSelectDay: onSelectDay,
                    onOpenAllTasks: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AllTasksPage(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 这一屏该用哪一天来展示议程。
  ///
  /// 选中日期在本月就直接用；不在（用户滑到了别的月份）就取本月第一个
  /// 有待办或日程的日子；本月整个空着就落到 1 号。
  DateTime _effectiveSelection(
    DateTime month,
    DateTime selected,
    Map<DateTime, List<Task>> byDay,
    Map<DateTime, List<DeviceEvent>> eventsByDay,
  ) {
    if (selected.year == month.year && selected.month == month.month) {
      return startOfDay(selected);
    }
    final days = <DateTime>{
      ...byDay.keys,
      ...eventsByDay.keys,
    }.where((d) => d.year == month.year && d.month == month.month).toList()
      ..sort();
    if (days.isNotEmpty) return days.first;
    return startOfMonth(month);
  }
}

/// 会折叠的月历卡片。
///
/// 展开 = 整月网格；收起 = 选中日所在那一周。高度用动画过渡，纵向拖拽跟手，
/// 松手吸附到最近的一档；页头另有「收起 / 展开」按钮，不用只会拖的人也能用。
class _FoldableMonthCard extends ConsumerStatefulWidget {
  const _FoldableMonthCard({
    required this.month,
    required this.today,
    required this.selected,
    required this.days,
    required this.rows,
    required this.cellHeight,
    required this.collapsed,
    required this.forceStrip,
    required this.byDay,
    required this.eventsByDay,
    required this.onSelectDay,
    required this.onOpenDay,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final List<DateTime> days;
  final int rows;
  final double cellHeight;
  final bool collapsed;

  /// 窗口太矮时强制收起，此时拖拽不生效（拖开了也放不下）。
  final bool forceStrip;

  final Map<DateTime, List<Task>> byDay;
  final Map<DateTime, List<DeviceEvent>> eventsByDay;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<DateTime> onOpenDay;

  @override
  ConsumerState<_FoldableMonthCard> createState() =>
      _FoldableMonthCardState();
}

class _FoldableMonthCardState extends ConsumerState<_FoldableMonthCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fold;

  double get _fullHeight =>
      monthGridHeight(rows: widget.rows, cellHeight: widget.cellHeight);

  @override
  void initState() {
    super.initState();
    _fold = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.collapsed ? 1 : 0,
    );
  }

  @override
  void didUpdateWidget(_FoldableMonthCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapsed != widget.collapsed) {
      widget.collapsed ? _fold.forward() : _fold.reverse();
    }
  }

  @override
  void dispose() {
    _fold.dispose();
    super.dispose();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (widget.forceStrip) return;
    final span = _fullHeight - kWeekStripHeight;
    if (span <= 0) return;
    _fold.value = (_fold.value - details.delta.dy / span).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    if (widget.forceStrip) return;
    final velocity = details.primaryVelocity ?? 0;
    final collapse = velocity > 320
        ? true
        : velocity < -320
            ? false
            : _fold.value > 0.5;
    _snap(collapse);
  }

  /// 吸附到某一档，并把选择写进偏好。
  ///
  /// 两件事都要做：偏好是给「下次进来」和「其它月份那一页」用的，
  /// 动画是给眼睛用的——只改偏好时，如果值没变就不会触发重建。
  void _snap(bool collapse) {
    collapse ? _fold.forward() : _fold.reverse();
    if (ref.read(calendarCollapsedProvider) != collapse) {
      ref.read(calendarCollapsedProvider.notifier).set(collapse);
    }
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
    final scheme = Theme.of(context).colorScheme;
    final week = weekOf(widget.selected);

    return GestureDetector(
      // 纵向拖月历 = 折叠；横向仍然是 PageView 翻月，两者不冲突
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      child: AnimatedBuilder(
        animation: _fold,
        builder: (context, _) {
          final t = Curves.easeOutCubic.transform(_fold.value);
          final height = _fullHeight + (kWeekStripHeight - _fullHeight) * t;
          // 两层交叉淡入淡出：整月在收起的前半程淡出，周条在后半程淡入。
          // 中间态只会持续 220ms，够平滑又不至于让人盯着两套网格打架。
          final fullOpacity = (1 - t * 2).clamp(0.0, 1.0);
          final stripOpacity = (t * 2 - 1).clamp(0.0, 1.0);
          return Container(
            // 卡片描边同样走前景：decoration 里的 border 会被当成内边距，
            // 把 1dp 从月历高度里吃掉，六行网格就会各差一点点、溢出一点点。
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(kRadius + 4),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(kRadius + 4),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.35),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              height: height,
              child: ClipRect(
                child: Stack(
                  children: [
                    if (fullOpacity > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        child: IgnorePointer(
                          ignoring: t > 0.5,
                          child: Opacity(
                            opacity: fullOpacity,
                            child: MonthGrid(
                              month: widget.month,
                              today: widget.today,
                              selected: widget.selected,
                              days: widget.days,
                              rows: widget.rows,
                              cellHeight: widget.cellHeight,
                              byDay: widget.byDay,
                              eventsByDay: widget.eventsByDay,
                              onSelectDay: widget.onSelectDay,
                              onLongPressDay: _addTaskOn,
                            ),
                          ),
                        ),
                      ),
                    if (stripOpacity > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        child: Opacity(
                          opacity: stripOpacity,
                          child: WeekStrip(
                            week: week,
                            month: widget.month,
                            today: widget.today,
                            selected: widget.selected,
                            byDay: widget.byDay,
                            eventsByDay: widget.eventsByDay,
                            onSelectDay: widget.onSelectDay,
                            onLongPressDay: _addTaskOn,
                          ),
                        ),
                      ),
                  ],
                ),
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
    required this.loadingEvents,
    required this.collapsed,
    required this.filter,
    required this.onFilter,
    required this.taskCount,
    required this.eventCount,
    required this.highCount,
    required this.onPickMonth,
    required this.onToggleFold,
    required this.onToday,
    required this.onRefresh,
    required this.onBulkMove,
  });

  final DateTime month;
  final bool loadingEvents;
  final bool collapsed;
  final CalendarFilter filter;
  final ValueChanged<CalendarFilter> onFilter;
  final int taskCount;
  final int eventCount;
  final int highCount;
  final VoidCallback onPickMonth;
  final VoidCallback onToggleFold;
  final VoidCallback onToday;
  final VoidCallback onRefresh;
  final VoidCallback onBulkMove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题 + 三个图标按钮同一行：以前按钮挤在统计胶囊那一行，
          // 390dp 上会被挤成两排，白白吃掉 40dp 高度——正好是议程最缺的。
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 标题占满「图标之前的全部宽度」：这里不能写成
              // Flexible + Spacer —— 两个 flex 会平分剩余空间，
              // 393dp 上标题只剩下半截，直接变成「2026年…」。
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _MonthTitleButton(
                    label: monthTitle(month),
                    loading: loadingEvents,
                    onTap: onPickMonth,
                  ),
                ),
              ),
              _HeaderIconButton(
                tooltip: collapsed ? '展开整月' : '收起成一周',
                icon: collapsed ? Icons.calendar_view_month : Icons.calendar_view_week,
                onPressed: onToggleFold,
              ),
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
              const SizedBox(width: 2),
              // 「回到今天」做成实心小胶囊，主操作更醒目
              _TodayPill(onPressed: onToday),
            ],
          ),
          const SizedBox(height: 6),
          // 统计胶囊换成了筛选条：名字后面跟的数字就是这一档有多少条，
          // 既保留了「这个月有多少事」的一眼可见，又顺手能筛。
          // 用 Wrap 而不是 Row：系统字体调到 1.5 倍时四个胶囊会超出窄屏，
          // Row 会直接刷溢出条；Wrap 换行就完了，多出来的高度由网格自己让。
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final option in CalendarFilter.values)
                _FilterChip(
                  label: option.label,
                  count: _countFor(option),
                  selected: filter == option,
                  onTap: () => onFilter(option),
                ),
            ],
          ),
        ],
      ),
    );
  }

  int _countFor(CalendarFilter option) {
    switch (option) {
      case CalendarFilter.all:
        return taskCount + eventCount;
      case CalendarFilter.tasks:
        return taskCount;
      case CalendarFilter.events:
        return eventCount;
      case CalendarFilter.high:
        return highCount;
    }
  }
}

/// 月份标题：可点，末尾带一个小箭头提示「这里能选年月」。
///
/// 箭头用 expand_more 而不是 chevron_right：它是「展开一个选择面板」，
/// 不是「进入下一页」，和议程里的「进入这一天 ›」区分开。
class _MonthTitleButton extends StatelessWidget {
  const _MonthTitleButton({
    required this.label,
    required this.loading,
    required this.onTap,
  });

  final String label;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(kRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(kRadius),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 2, 4, 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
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
              if (loading) ...[
                const SizedBox(width: 6),
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 筛选胶囊：名称 + 条数。「全部 / 待办 / 日程 / 高优先级」四选一。
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(999);
    return Material(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.75)
          : scheme.surface,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.45)
                  : scheme.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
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
