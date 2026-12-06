import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../data/device_calendar_service.dart';

/// 月视图的显示筛选。
///
/// 只影响「看到什么」，不改任何数据：切回「全部」就原样回来。
/// 和密度、折叠都不同——那两样是版式，这个是内容范围。
enum CalendarFilter {
  /// 待办 + 系统日程，什么都看
  all('全部'),

  /// 只看待办
  tasks('待办'),

  /// 只看系统日历里的日程
  events('日程'),

  /// 只留高优先级待办：忙起来的时候先抓最要紧的
  high('高优先级');

  const CalendarFilter(this.label);

  final String label;
}

/// 当前筛选。
///
/// **故意不落盘**：筛选是「这次想怎么看」的临时视角，不是长期偏好。
/// 存起来的话，用户下次进来看到空荡荡的一个月，只会以为数据丢了。
final calendarFilterProvider =
    StateProvider<CalendarFilter>((ref) => CalendarFilter.all);

/// 这一档要不要显示待办。
bool filterShowsTasks(CalendarFilter filter) => filter != CalendarFilter.events;

/// 这一档要不要显示系统日程。
///
/// 「高优先级」只关心待办里最要紧的那几条，日程一并收起来，
/// 否则格子还是被会议占满，等于没筛。
bool filterShowsEvents(CalendarFilter filter) =>
    filter == CalendarFilter.all || filter == CalendarFilter.events;

/// 单条待办在这一档下是否可见。
bool filterShowsTask(Task task, CalendarFilter filter) =>
    filter != CalendarFilter.high || task.priority >= 2;

/// 按筛选把待办分成「按天」的映射，供网格和议程共用。
Map<DateTime, List<Task>> groupTasksByDay(
  Iterable<Task> tasks,
  CalendarFilter filter,
) {
  final result = <DateTime, List<Task>>{};
  if (!filterShowsTasks(filter)) return result;
  for (final task in tasks) {
    final due = task.dueAt;
    if (due == null) continue;
    if (!filterShowsTask(task, filter)) continue;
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
  CalendarFilter filter,
) {
  final result = <DateTime, List<DeviceEvent>>{};
  if (!filterShowsEvents(filter)) return result;
  for (final event in events) {
    for (final day in event.coveringDays) {
      result.putIfAbsent(day, () => <DeviceEvent>[]).add(event);
    }
  }
  return result;
}
