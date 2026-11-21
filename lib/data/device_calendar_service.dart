import 'dart:io' show Platform;

import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/foundation.dart' show debugPrint;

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

/// 一次日历读取的结果。
///
/// 把「读到几条」和「为什么是 0 条」一起带出来，方便排障：
/// 旧版把所有异常都吞成空列表，用户只会看到「加了日程但 App 没反应」，
/// 完全不知道是没权限、还是读取失败。
class DeviceEventsResult {
  const DeviceEventsResult({
    required this.events,
    required this.calendarCount,
    this.error,
  });

  final List<DeviceEvent> events;

  /// 系统里一共有多少个日历账户（0 表示手机上没有可读的日历）。
  final int calendarCount;

  /// 读取过程中的异常信息，null 表示正常。
  final String? error;

  bool get hasError => error != null;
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

  /// 当前是否已获得读日历权限（不弹窗，只查）。
  bool get granted => _granted;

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
    } catch (error) {
      debugPrint('[日历] 申请权限失败: $error');
      return false;
    }
  }

  /// 只查询权限状态，不弹系统授权框。
  Future<bool> checkPermission() async {
    if (!isSupported) return false;
    if (_granted) return true;
    try {
      final existing = await _plugin.hasPermissions();
      _granted = existing.data == true;
      return _granted;
    } catch (error) {
      debugPrint('[日历] 查询权限失败: $error');
      return false;
    }
  }

  /// 读取 [start, end) 区间内的系统日程。
  ///
  /// 读取失败时返回空列表 + error 说明，不抛异常（不能因为日历读不出来就把月视图搞崩），
  /// 但会把原因记下来，供设置页 / 日志排查。
  Future<DeviceEventsResult> readEventsBetween(
    DateTime start,
    DateTime end,
  ) async {
    if (!isSupported) {
      return const DeviceEventsResult(
        events: [],
        calendarCount: 0,
        error: '当前平台不支持读取系统日历',
      );
    }
    if (!await ensurePermission()) {
      return const DeviceEventsResult(
        events: [],
        calendarCount: 0,
        error: '未获得日历读取权限',
      );
    }

    final result = <DeviceEvent>[];
    var calendarCount = 0;
    try {
      final calendars = await _plugin.retrieveCalendars();
      final list = calendars.data ?? const <Calendar>[];
      calendarCount = list.length;
      if (calendarCount == 0) {
        // 手机上一个日历账户都没有（比如没登录任何账号、日历被禁用）
        return const DeviceEventsResult(
          events: [],
          calendarCount: 0,
          error: '系统里没有可读的日历账户',
        );
      }
      for (final calendar in list) {
        final calendarId = calendar.id;
        if (calendarId == null) continue;

        final events = await _plugin.retrieveEvents(
          calendarId,
          RetrieveEventsParams(startDate: start, endDate: end),
        );
        for (final event in events.data ?? const <Event>[]) {
          final begin = event.start;
          if (begin == null) continue;
          // 同上的空值保护：极端情况下插件会返回 1970 年的空事件，跳过它
          if (begin.year < 2000) continue;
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
    } catch (error, stack) {
      debugPrint('[日历] 读取失败: $error\n$stack');
      return DeviceEventsResult(
        events: const [],
        calendarCount: calendarCount,
        error: '读取系统日历出错：$error',
      );
    }
    return DeviceEventsResult(events: result, calendarCount: calendarCount);
  }

  /// 只要日程列表的简化版，保持旧调用点可用。
  Future<List<DeviceEvent>> eventsBetween(
    DateTime start,
    DateTime end,
  ) async {
    final result = await readEventsBetween(start, end);
    return result.events;
  }
}
