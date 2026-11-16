import 'dart:io' show Platform;

import 'package:device_calendar/device_calendar.dart';

/// 从系统日历里读出来的一条日程。
///
/// 只读：不写回、不修改系统日历，避免动用户的真实数据。
class DeviceEvent {
  const DeviceEvent({
    required this.id,
    required this.title,
    required this.start,
    required this.allDay,
  });

  final String id;
  final String title;
  final DateTime start;
  final bool allDay;
}

/// 系统日历访问的封装。
///
/// 只在 Android / iOS 上启用；桌面端没有统一的系统日历 API，
/// [isSupported] 返回 false，上层据此直接跳过。
class DeviceCalendarService {
  DeviceCalendarService([DeviceCalendarPlugin? plugin])
      : _plugin = plugin ?? DeviceCalendarPlugin();

  final DeviceCalendarPlugin _plugin;
  bool _granted = false;

  bool get isSupported => Platform.isAndroid || Platform.isIOS;

  /// 申请读日历权限，已授权则直接返回 true。
  Future<bool> ensurePermission() async {
    if (!isSupported) return false;
    if (_granted) return true;
    try {
      final existing = await _plugin.hasPermissions();
      if (existing.data == true) {
        _granted = true;
        return true;
      }
      final requested = await _plugin.requestPermissions();
      _granted = requested.data == true;
      return _granted;
    } catch (_) {
      return false;
    }
  }

  /// 读取 [start, end) 区间内的系统日程。
  ///
  /// 任何异常都当作「没有日程」处理，不能因为日历读不出来就把月视图搞崩。
  Future<List<DeviceEvent>> eventsBetween(
    DateTime start,
    DateTime end,
  ) async {
    if (!await ensurePermission()) return const [];

    final result = <DeviceEvent>[];
    try {
      final calendars = await _plugin.retrieveCalendars();
      for (final calendar in calendars.data ?? const <Calendar>[]) {
        final calendarId = calendar.id;
        if (calendarId == null) continue;

        final events = await _plugin.retrieveEvents(
          calendarId,
          RetrieveEventsParams(startDate: start, endDate: end),
        );
        for (final event in events.data ?? const <Event>[]) {
          final begin = event.start;
          if (begin == null) continue;
          final title = event.title?.trim() ?? '';
          result.add(
            DeviceEvent(
              id: event.eventId ??
                  '$calendarId-${begin.millisecondsSinceEpoch}',
              title: title.isEmpty ? '未命名日程' : title,
              start: DateTime(
                begin.year,
                begin.month,
                begin.day,
                begin.hour,
                begin.minute,
              ),
              allDay: event.allDay ?? false,
            ),
          );
        }
      }
    } catch (_) {
      return const [];
    }
    return result;
  }
}
