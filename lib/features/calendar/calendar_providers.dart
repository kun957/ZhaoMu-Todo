import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../data/device_calendar_service.dart';

final deviceCalendarProvider = Provider<DeviceCalendarService>(
  (ref) => DeviceCalendarService(),
);

/// 系统日历的「刷新信号」。
///
/// 系统日历不是 Flutter 的数据源，App 收不到「日历被改了」的推送，
/// 只能在这些时机主动重读：
///   - App 从后台回到前台（用户去别的日历 App 里加了日程再切回来）
///   - 切换到「日历」标签页
///   - 日历页下拉刷新 / 点刷新按钮
///   - 设置页点「重新读取系统日历」
/// 每自增一次，[monthDeviceEventsProvider] 就会重算。
final deviceCalendarRefreshTick = StateProvider<int>((ref) => 0);

/// 某个月的系统日历日程（含诊断信息）。桌面端没有系统日历，直接返回空。
///
/// 注意 watch 了 [deviceCalendarRefreshTick]：否则 FutureProvider 只算一次，
/// 用户在外面加的日程永远不会出现在日历页。
///
/// **autoDispose**：日历页会预热前后两个月（翻页时不白一下），加上当前这页
/// 一共三个实例。离开的月份没人监听就释放，否则一路翻下去会攒下几十个月的
/// 缓存；更要紧的是每次「重新读取系统日历」都会让所有活着的实例重算一遍，
/// 缓存越多、一次下拉就越慢。
final monthDeviceEventsProvider = FutureProvider.autoDispose
    .family<DeviceEventsResult, DateTime>((ref, month) async {
  ref.watch(deviceCalendarRefreshTick);
  final service = ref.watch(deviceCalendarProvider);
  if (!service.isSupported) {
    return const DeviceEventsResult(events: [], calendarCount: 0);
  }
  return service.readEventsBetween(startOfMonth(month), addMonths(month, 1));
});

/// 主动触发一次系统日历重读。
///
/// 用法：`refreshDeviceCalendar(ref)`，[ref] 由 `ConsumerWidget` / `ConsumerState` 提供。
void refreshDeviceCalendar(WidgetRef ref) {
  ref.read(deviceCalendarRefreshTick.notifier).state++;
}
