import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/scroll_behavior.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import '../tasks/bulk_move_page.dart';
import '../tasks/task_providers.dart';
import '../tasks/widgets/quick_add_sheet.dart';
import 'calendar_day_page.dart';
import 'calendar_filter.dart';
import 'calendar_providers.dart';
import 'month_board.dart';
import 'month_picker_sheet.dart';
import 'month_summary.dart';

/// 日历页：一整月的网格，点某天进那一天。
///
/// 上一版把它压成「一行周条 + 下方议程」，是为了解决上下拖拽折叠和议程滚动
/// 抢手势的问题——但代价太大：周条只有一行，看不了整月的忙闲；议程和月历
/// 挤在同一屏，两边都只能显示个大概。
///
/// 现在按主流日历（系统日历、Google 日历、滴答清单的月视图）的做法：
/// **月历占满一屏、点某天单独进一天页**。手势只剩「左右滑翻月」一种，
/// 格子也因为占满屏而足够高，能放下带颜色的 4 条安排。
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({super.key});

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  /// 以首次构建时的可见月份为原点，前后各留 600 个月（50 年），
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
  ///
  /// 选中日期在这里只是「点进过的那天」，网格上仍会画出选中框；
  /// 翻到别的月它就不在这屏了，不会造成「标题和选中对不上」。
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

  /// 点某一天：选中它，并进入「这一天」的独立页面。
  Future<void> _openDay(DateTime day) async {
    final target = startOfDay(day);
    ref.read(selectedDateProvider.notifier).state = target;
    _syncVisibleMonth(startOfMonth(target));
    await Navigator.of(context).push(calendarDayRoute(target));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final month = ref.watch(visibleMonthProvider);
    final filter = ref.watch(calendarFilterProvider);
    final asyncTasks = ref.watch(monthTasksProvider(month));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(month));
    final deviceResult = asyncEvents.valueOrNull;
    final deviceEvents = deviceResult?.events ?? const <DeviceEvent>[];
    final tasks = asyncTasks.valueOrNull ?? const <Task>[];

    // 可见月份被别处改掉（点「今天」、点月份标题、从某天页滑回来）时，
    // 网格跟着滑过去。
    ref.listen<DateTime>(visibleMonthProvider, (previous, next) {
      if (_pageOf(next) == _page) return;
      // 布局阶段不能直接驱动 ScrollController，等这一帧结束再滚
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _goToPage(_pageOf(ref.read(visibleMonthProvider)));
      });
    });

    final byDay = groupTasksByDay(tasks, filter);
    final eventsByDay = groupEventsByDay(deviceEvents, filter);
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
                  // 左右滑动翻月：一个月一页
                  child: ScrollConfiguration(
                    // 桌面端默认只认触摸拖拽；放开鼠标/触控板才能在电脑上滑动翻月
                    behavior: const DragAnywhereScrollBehavior(),
                    child: PageView.builder(
                      controller: _controller,
                      onPageChanged: _onPageChanged,
                      itemCount: _pageCount,
                      itemBuilder: (context, index) {
                        final pageMonth = _monthAt(index);
                        return MonthBoard(
                          month: pageMonth,
                          today: today,
                          selected: selected,
                          filter: filter,
                          onSelectDay: _openDay,
                          onLongPressDay: _addTaskOn,
                        );
                      },
                    ),
                  ),
                ),
                // 本月小结贴在底部：一行，点开是完整数据。
                // 展开后高度是内容自己决定的（8 个小块），这里给它一个上限并允许
                // 内部滚动：直接铺开会在矮屏上把上面的网格挤到 0 并整屏溢出。
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (MediaQuery.sizeOf(context).height * 0.42)
                        .clamp(120.0, 260.0),
                  ),
                  child: SingleChildScrollView(
                    child: MonthSummaryStrip(
                      stats: stats,
                      onSelectDay: _openDay,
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

  /// 长按格子：直接在那天新建待办。
  Future<void> _addTaskOn(DateTime day) async {
    await showQuickAddSheet(
      context,
      dueAt: startOfDay(day),
      hint: '${day.month}月${day.day}日要做什么',
    );
  }
}

/// 顶部区域：月份 + 操作 + 筛选。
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
          // 390dp 上会被挤成两排，白白吃掉 40dp 高度——正好是网格最缺的。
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
/// 不是「进入下一页」。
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
