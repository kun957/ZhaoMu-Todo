import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/device_calendar_service.dart';

/// 月视图的显示筛选，故意拆成**两件互不干涉的事**：
///
/// - [CalendarScope]：这一屏看哪类内容（待办 / 系统日程）；
/// - [CalendarPriority]：待办里看哪一档优先级。
///
/// 以前这两件事挤在同一个枚举里，选了优先级就等于把「全部 / 待办 / 日程」
/// 一起取消选中，下拉里也只有三档优先级、没有「不限」——用户点过一次就只能
/// 在三个优先级之间打转，再也看不到全部待办。拆开之后内容档始终恰好选中
/// 一个，优先级默认「不限」，随时能一步回到全部。
///
/// 只影响「看到什么」，不改任何数据；两维都**故意不落盘**：筛选是「这次想
/// 怎么看」的临时视角，存起来下次进来看到空荡荡一个月，只会以为数据丢了。

/// 内容范围：始终恰好选中一个。
enum CalendarScope {
  /// 待办 + 系统日程，什么都看
  all('全部'),

  /// 只看待办
  tasks('待办'),

  /// 只看系统日历里的日程
  events('日程');

  const CalendarScope(this.label);

  final String label;
}

/// 待办的优先级档：只作用于待办，不影响系统日程。
enum CalendarPriority {
  /// 不限，全部待办
  all('不限优先级'),

  low('低优先级'),
  medium('中优先级'),
  high('高优先级');

  const CalendarPriority(this.label);

  final String label;
}

/// 一次筛选的完整状态，供月历网格和一天页共用。
class CalendarViewFilter {
  const CalendarViewFilter({
    this.scope = CalendarScope.all,
    this.priority = CalendarPriority.all,
  });

  final CalendarScope scope;
  final CalendarPriority priority;

  /// 是否正在按优先级收窄待办。
  bool get hasPriority => priority != CalendarPriority.all;

  /// 回到最宽的一屏：全部内容 + 不限优先级。
  static const CalendarViewFilter everything = CalendarViewFilter();
}

final calendarScopeProvider =
    StateProvider<CalendarScope>((ref) => CalendarScope.all);

final calendarPriorityProvider =
    StateProvider<CalendarPriority>((ref) => CalendarPriority.all);

/// 两维合成一份，调用点只 watch 这一个就不会漏掉其中一维。
final calendarViewFilterProvider = Provider<CalendarViewFilter>((ref) {
  return CalendarViewFilter(
    scope: ref.watch(calendarScopeProvider),
    priority: ref.watch(calendarPriorityProvider),
  );
});

/// 一键复位：内容回到「全部」，优先级回到「不限」。
void resetCalendarFilter(WidgetRef ref) {
  ref.read(calendarScopeProvider.notifier).state = CalendarScope.all;
  ref.read(calendarPriorityProvider.notifier).state = CalendarPriority.all;
}

/// 这一档要不要显示待办。
bool filterShowsTasks(CalendarViewFilter view) =>
    view.scope != CalendarScope.events;

/// 这一档要不要显示系统日程。
///
/// 优先级是待办的属性，日程没有优先级：按优先级收窄待办时日程照常显示，
/// 否则「全部」胶囊亮着却看不到会议，名字和内容对不上。
bool filterShowsEvents(CalendarViewFilter view) =>
    view.scope != CalendarScope.tasks;

/// 单条待办在这一屏下是否可见。
bool filterShowsTask(Task task, CalendarViewFilter view) {
  if (!filterShowsTasks(view)) return false;
  return switch (view.priority) {
    CalendarPriority.all => true,
    CalendarPriority.low => task.priority == 0,
    CalendarPriority.medium => task.priority == 1,
    CalendarPriority.high => task.priority >= 2,
  };
}

/// 按筛选把待办分成「按天」的映射，供网格和议程共用。
Map<DateTime, List<Task>> groupTasksByDay(
  Iterable<Task> tasks,
  CalendarViewFilter view,
) {
  final result = <DateTime, List<Task>>{};
  if (!filterShowsTasks(view)) return result;
  for (final task in tasks) {
    final due = task.dueAt;
    if (due == null) continue;
    if (!filterShowsTask(task, view)) continue;
    result
        .putIfAbsent(DateTime(due.year, due.month, due.day), () => <Task>[])
        .add(task);
  }
  return result;
}

/// 按筛选把系统日程铺到它覆盖的每一天。
///
/// 跨天日程（22:00 → 次日 02:00）两天都要有，不能只在开始那天闪一下。
Map<DateTime, List<DeviceEvent>> groupEventsByDay(
  Iterable<DeviceEvent> events,
  CalendarViewFilter view,
) {
  final result = <DateTime, List<DeviceEvent>>{};
  if (!filterShowsEvents(view)) return result;
  for (final event in events) {
    for (final day in event.coveringDays) {
      result.putIfAbsent(day, () => <DeviceEvent>[]).add(event);
    }
  }
  return result;
}
