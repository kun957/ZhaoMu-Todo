import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/scroll_behavior.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import '../tasks/task_providers.dart';
import 'calendar_filter.dart';
import 'calendar_providers.dart';
import 'day_agenda_panel.dart';

/// 单独的一天：从月历点进来，看这一天到底要做什么。
///
/// 为什么单独成页（而不是像上一版那样在月历下面挤一条议程）：
/// 一整月的格子本来就占满一屏，再切一半给议程，两边都只能显示个大概；
/// 现在月历归月历、这一天归这一天，各自都有一整屏。
///
/// 左右滑换天：翻到相邻的一天不用退回月历再点一次，
/// 这也是主流日历（系统日历、Google 日历的日视图）的做法。
class CalendarDayPage extends ConsumerStatefulWidget {
  const CalendarDayPage({super.key, required this.initialDay});

  final DateTime initialDay;

  @override
  ConsumerState<CalendarDayPage> createState() => _CalendarDayPageState();
}

class _CalendarDayPageState extends ConsumerState<CalendarDayPage> {
  /// 前后各留 730 天（约两年），实感就是「能一直往前往后翻」。
  static const int _originPage = 730;
  static const int _pageCount = _originPage * 2 + 1;

  late final DateTime _originDay;
  late final PageController _controller;
  late int _page;

  @override
  void initState() {
    super.initState();
    _originDay = startOfDay(widget.initialDay);
    _page = _originPage;
    _controller = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  DateTime _dayAt(int page) => addDays(_originDay, page - _originPage);

  /// 翻到某一天：选中日期也跟着走，回到月历时那一格还是选中的。
  void _onPageChanged(int page) {
    // 页头显示的是这一页的日期，所以要重建；只改 provider 不够，
    // 那种情况下页头会一直停在进来时的那一天。
    if (mounted) setState(() => _page = page);
    final day = _dayAt(page);
    ref.read(selectedDateProvider.notifier).state = day;
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(day);
  }

  void _jumpTo(DateTime day) {
    final target = startOfDay(day);
    final offset = target.difference(_originDay).inDays;
    final page = (_originPage + offset).clamp(0, _pageCount - 1);
    if (page == _page) return;
    setState(() => _page = page);
    _controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    ref.read(selectedDateProvider.notifier).state = target;
    ref.read(visibleMonthProvider.notifier).state = startOfMonth(target);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    // 页头显示的是当前这一页的日期，而不是全局选中日期：
    // 滑动过程中两者会短暂不同步，页头跟着手指走才不别扭。
    final day = _dayAt(_page);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DayHeader(
                  day: day,
                  today: today,
                  onBack: () => Navigator.of(context).maybePop(),
                  onToday: () => _jumpTo(today),
                ),
                Expanded(
                  child: ScrollConfiguration(
                    behavior: const DragAnywhereScrollBehavior(),
                    child: PageView.builder(
                      controller: _controller,
                      onPageChanged: _onPageChanged,
                      itemCount: _pageCount,
                      itemBuilder: (context, index) =>
                          _DayAgenda(day: _dayAt(index)),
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

/// 页头：返回、日期、「今天」。
class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.day,
    required this.today,
    required this.onBack,
    required this.onToday,
  });

  final DateTime day;
  final DateTime today;
  final VoidCallback onBack;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isToday = isSameDay(day, today);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 12, 2),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回月历',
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
            child: Text(
              headerDateLabel(day),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                color: isToday ? scheme.primary : scheme.onSurface,
              ),
            ),
          ),
          // 今天就是这一页时不显示：按钮点了不会有任何变化，摆着只会让人怀疑它坏了。
          if (!isToday)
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

/// 一页 = 一天的议程。
///
/// 待办来自 `dayTasksProvider`（只读这一天），系统日程从当月缓存里筛，
/// 这样翻到相邻几天时不用为每一天各发一次平台调用。
class _DayAgenda extends ConsumerWidget {
  const _DayAgenda({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(calendarFilterProvider);
    final asyncTasks = ref.watch(dayTasksProvider(day));
    final asyncEvents = ref.watch(monthDeviceEventsProvider(startOfMonth(day)));

    final tasks = groupTasksByDay(
      asyncTasks.valueOrNull ?? const <Task>[],
      filter,
    )[day] ??
        const <Task>[];
    final events = groupEventsByDay(
      asyncEvents.valueOrNull?.events ?? const <DeviceEvent>[],
      filter,
    )[day] ??
        const <DeviceEvent>[];

    return RefreshIndicator(
      onRefresh: () async {
        refreshDeviceCalendar(ref);
        // 等这一轮日历读取落地，避免指示器一闪而过
        await ref.read(monthDeviceEventsProvider(startOfMonth(day)).future);
      },
      child: DayAgendaPanel(
        day: day,
        tasks: tasks,
        events: events,
        // 已经是独立的一天页，不再显示「进入这一天」
        showTitle: false,
        onOpenDay: null,
      ),
    );
  }
}

/// 常用的「这一天」快捷构造：从月历点某天进来用。
Route<void> calendarDayRoute(DateTime day) => MaterialPageRoute<void>(
      builder: (_) => CalendarDayPage(initialDay: day),
    );
