import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../data/device_calendar_service.dart';

final deviceCalendarProvider = Provider<DeviceCalendarService>(
  (ref) => DeviceCalendarService(),
);

/// 某个月的系统日历日程。桌面端没有系统日历，直接返回空。
final monthDeviceEventsProvider =
    FutureProvider.family<List<DeviceEvent>, DateTime>((ref, month) async {
  final service = ref.watch(deviceCalendarProvider);
  if (!service.isSupported) return const <DeviceEvent>[];
  return service.eventsBetween(startOfMonth(month), addMonths(month, 1));
});
