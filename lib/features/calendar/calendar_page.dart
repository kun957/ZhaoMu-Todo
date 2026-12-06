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
import 'calendar_providers.dart';
import 'day_agenda_panel.dart';
import 'month_grid.dart';
import 'month_overview_page.dart';
import 'month_picker_sheet.dart';
import 'month_summary.dart';

/// 日历页：一行周条 + 当天议程。
///
/// 这一页的定位是**工作台**：看这一周有什么、把今天要做的几件事处理掉。
/// 整月的全局概览交给独立的全屏月视图（[MonthOverviewPage]），
/// 头部「月」按钮进去，点某天回来就落在那一天。
///
/// 为什么拆：以前整月网格和当天议程挤在同一屏，靠上下拖拽折叠分高度 ——
/// 竖向拖拽和议程列表的滚动抢手势（手指一往上推，到底是收月历还是滚清单
/// 全看起手位置），怎么调都不顺；而且格子被压到 50dp 上下，装不下带颜色的
/// 内容。拆开之后：这一页不再需要折叠开关，手势只剩「左右滑换周」和
/// 「上下滚议程」两种，各自不再打架。
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({super.key});

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  /// 以首次构建时选中日所在的那一周为原点，前后各留 1200 周（约 23 年）。
  static const int _originPage = 1200;
  static const int _pageCount = _originPage * 2 + 1;

  late final DateTime _originWeek;
  late final PageController _controller;
  late int _page;

  /// 程序性翻页时忽略 onPageChanged 的回写，否则选中日会被改成动画途经的那几周。
  bool _jumping = false;

  @override
  void initState() {
    super.initState();
    _originWeek = startOfWeek(ref.read(selectedDateProvider));
    _page = _pageOf(ref.read(selectedDateProvider));
    _controller = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 第 [page] 页那一周的周一。
  DateTime _weekAt(int page) => addDays(_originWeek, (page - _originPage) * 7);

  /// 某一天落在第几页。按「相差多少周」算，跨月跨年都不会错位。
  ///
  /// 用四舍五入而不是 `inDays ~/ 7`：有夏令时的地区一周可能是 6.96 天，
  /// 整除会把它算成 0 周，翻页就会原地跳。
  int _pageOf(DateTime day) {
    final week = startOfWeek(day);
    final weeks = (week.difference(_originWeek).inDays / 7).round();
    return (_originPage + weeks).clamp(0, _pageCount - 1);
  }

  Future<void> _goToPage(int page) async {
    if (!_controller.hasClients || page == _page) return;
    final distance = (page - _page).abs();
    _jumping = true;
    _page = page;
    if (distance > 2) {
      _controller.jumpToPage(page);
    } else {
      await _controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    if (!mounted) return;
    _jumping = false;
    final actual = _controller.page?.round() ?? page;
    if (actual != page) _onPageChanged(actual);
  }

  /// 用户把某一周滑到眼前：选中日跟着换到这一周的同一天。
  ///
  /// 换「同一天」而不是「这一周的周一」：周三翻到下一周还是周三，
  /// 议程才不会每次翻页都跳到周一。
  void _onPageChanged(int page) {
    if (_jumping) return;
    _page = page;
    final week = _weekAt(page);
    final current = ref.read(selectedDateProvider);
    if (isSameDay(startOfWeek(current), week)) return;
    _setSelected(addDays(week, current.weekday - 1));
  }

  /// 选中某一天，并把可见月份同步过去。
  ///
  /// 翻页不在这里做：统一由 build 里对 [selectedDateProvider] 的监听驱动，
  /// 免得「点日期」「点今天」「月视图选完回来」三条路径各写一份跳页逻辑。
  void _setSelected(DateTime day) {
    final target = startOfDay(day);
    ref.read(selectedDateProvider.notifier).state = target;
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(target);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final month = startOfMonth(selected);
    final filter = ref.watch(calendarFilterProvider);
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(month));
    final deviceResult = asyncEvents.valueOrNull;
    final deviceEvents = deviceResult?.events ?? const <DeviceEvent>[];
    final tasks = asyncTasks.valueOrNull ?? const <Task>[];

    // 预热前后两个月：翻页时数据已经在缓存里，不会先白一下再长出来。
    ref.listen(monthDeviceEventsProvider(addMonths(month, -1)), (_, __) {});
    ref.listen(monthDeviceEventsProvider(addMonths(month, 1)), (_, __) {});

    // 选中日期被别处改掉（首页日期条、月视图点某天、点「今天」）时，
    // 周条跟着滑到那一周。布局阶段不能直接驱动 controller，等这一帧结束。
    ref.listen<DateTime>(selectedDateProvider, (previous, next) {
      if (_pageOf(next) == _page) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _goToPage(_pageOf(ref.read(selectedDateProvider)));
      });
    });

    final byDay = groupTasksByDay(tasks, filter);
    final eventsByDay = groupEventsByDay(deviceEvents, filter);
    final dayTasks = byDay[selected] ?? const <Task>[];
    final dayEvents = eventsByDay[selected] ?? const <DeviceEvent>[];

    final stats = MonthStats.from(
      month: month,
      today: today,
      byDay: byDay,
      eventsByDay: eventsByDay,
    );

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
                  filter: filter,
                  onFilter: (next) =>
                      ref.read(calendarFilterProvider.notifier).state = next,
                  taskCount: tasks.length,
                  eventCount: deviceEvents.map((e) => e.id).toSet().length,
                  highCount: tasks.where((t) => t.priority >= 2).length,
                  onPickMonth: _pickMonth,
                  onOpenMonth: _openMonth,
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  // 左右滑动换周：一周一页，滑到哪周，选中日就跟到那周的同一天
                  child: Container(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(kRadius + 4),
                    ),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(kRadius + 4),
                      border: Border.all(
                        color:
                            theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                      height: kWeekStripHeight + 10,
                      child: ScrollConfiguration(
                        // 桌面端默认只认触摸拖拽；放开鼠标/触控板才能滑动翻周
                        behavior: const DragAnywhereScrollBehavior(),
                        child: PageView.builder(
                          controller: _controller,
                          onPageChanged: _onPageChanged,
                          itemCount: _pageCount,
                          itemBuilder: (context, index) => _WeekPage(
                            weekStart: _weekAt(index),
                            today: today,
                            selected: selected,
                            filter: filter,
                            onSelectDay: _setSelected,
                            onAddOn: _addTaskOn,
                          ),
                        ),
                      ),
                    ),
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
                      day: selected,
                      tasks: dayTasks,
                      events: dayEvents,
                      onOpenDay: () => _openDay(selected),
                      footer: MonthSummaryStrip(
                        stats: stats,
                        onSelectDay: _setSelected,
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
            ),
          ),
        ),
      ),
    );
  }

  /// 点月份标题：弹出年月面板，选哪个月就落到那个月的同一天。
  Future<void> _pickMonth() async {
    final current = ref.read(selectedDateProvider);
    final picked = await showMonthPicker(
      context,
      current: startOfMonth(current),
    );
    if (picked == null || !mounted) return;
    _setSelected(_sameDayIn(picked, current));
  }

  /// 打开全屏月视图；在那边点某一天，回来就选中那天。
  Future<void> _openMonth() async {
    final picked = await Navigator.of(context).push<DateTime>(
      MaterialPageRoute<DateTime>(
        builder: (_) => MonthOverviewPage(
          initialMonth: ref.read(visibleMonthProvider),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _setSelected(picked);
  }

  /// 「今天」：选中日和周条一起拉回今天，但留在日历页。
  ///
  /// 这里刻意不切回首页：用户是在日历里翻到别处想「复位」，
  /// 一按就把人甩去首页，反而要再点一次「日历」才能回来。
  void _jumpToToday() => _setSelected(ref.read(todayProvider));

  /// 长按周条里的某天：直接在那天新建待办。
  Future<void> _addTaskOn(DateTime day) async {
    await showQuickAddSheet(
      context,
      dueAt: startOfDay(day),
      hint: '${day.month}月${day.day}日要做什么',
    );
  }

  /// 显式离开日历：首页切到那一天。
  void _openDay(DateTime day) {
    _setSelected(day);
    ref.read(homeTabProvider.notifier).state = 0;
  }
}

/// 目标月里和 [from] 同号的那一天；那个月没这一天（31 号 → 2 月）就落到月末。
DateTime _sameDayIn(DateTime month, DateTime from) {
  final last = DateTime(month.year, month.month + 1, 0).day;
  return DateTime(month.year, month.month, from.day.clamp(1, last));
}

/// 一页 = 一周：只有一行周条。
///
/// 数据按这一周跨到的月份取（最多两个月）：跨月的周里，
/// 11 月 30 日和 12 月 1 日的待办都得在格子里，不能只读一个月的。
class _WeekPage extends ConsumerWidget {
  const _WeekPage({
    required this.weekStart,
    required this.today,
    required this.selected,
    required this.filter,
    required this.onSelectDay,
    required this.onAddOn,
  });

  final DateTime weekStart;
  final DateTime today;
  final DateTime selected;
  final CalendarFilter filter;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<DateTime> onAddOn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = List<DateTime>.generate(7, (i) => addDays(weekStart, i));
    final months = <DateTime>{for (final d in days) startOfMonth(d)};

    final tasks = <Task>[];
    final events = <DeviceEvent>[];
    for (final m in months) {
      final t = ref.watch(monthTasksProvider(m)).valueOrNull;
      if (t != null) tasks.addAll(t);
      final e = ref.watch(monthDeviceEventsProvider(m)).valueOrNull;
      if (e != null) events.addAll(e.events);
    }

    final byDay = groupTasksByDay(tasks, filter);
    final eventsByDay = groupEventsByDay(events, filter);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: WeekStrip(
        week: days,
        month: startOfMonth(weekStart),
        today: today,
        selected: selected,
        byDay: byDay,
        eventsByDay: eventsByDay,
        onSelectDay: onSelectDay,
        onLongPressDay: onAddOn,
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
    required this.filter,
    required this.onFilter,
    required this.taskCount,
    required this.eventCount,
    required this.highCount,
    required this.onPickMonth,
    required this.onOpenMonth,
    required this.onToday,
    required this.onRefresh,
    required this.onBulkMove,
  });

  final DateTime month;
  final bool loadingEvents;
  final CalendarFilter filter;
  final ValueChanged<CalendarFilter> onFilter;
  final int taskCount;
  final int eventCount;
  final int highCount;
  final VoidCallback onPickMonth;
  final VoidCallback onOpenMonth;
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
          // 标题 + 四个图标按钮同一行：以前按钮挤在统计胶囊那一行，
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
                tooltip: '打开月视图',
                icon: Icons.calendar_view_month,
                onPressed: onOpenMonth,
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
          // Row 会直接刷溢出条；Wrap 换行就完了，多出来的高度由议程自己让。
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
