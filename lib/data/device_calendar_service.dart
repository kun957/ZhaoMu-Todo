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
    this.end,
    this.calendarName,
    this.location,
    this.notes,
  });

  final String id;
  final String title;
  final DateTime start;
  final bool allDay;

  /// 结束时间（不含）。
  ///
  /// 全天事件由这里归一化成「最后一天的 00:00」（见 [_normalizeEnd]）：
  /// Android 和 iOS 插件对这一格的理解不一样，不能直接透传给 UI。
  /// 系统没给结束时间时为 null。
  final DateTime? end;

  /// 所属日历名，例如「工作日历」「手机」。
  final String? calendarName;

  /// 日程地点，没填时为 null。
  final String? location;

  /// 日程备注（系统日历里的「描述」），没填时为 null。
  final String? notes;

  /// 这条日程覆盖的所有自然日，首日在最前。
  ///
  /// 跨夜日程（22:00 → 次日 02:00）会返回两天，月视图里两天都能看到它，
  /// 而不是只在开始那天闪一下。
  List<DateTime> get coveringDays {
    final first = DateTime(start.year, start.month, start.day);
    final finish = end;
    if (finish == null) return <DateTime>[first];

    var last = DateTime(finish.year, finish.month, finish.day);
    if (!allDay && !finish.isAfter(last)) {
      // 非全天：结束时间不含在内，落在 00:00 就说明那一天不算
      // （22:00 → 00:00 只占前一天）
      last = DateTime(last.year, last.month, last.day - 1);
    }
    if (!last.isAfter(first)) return <DateTime>[first];

    final days = <DateTime>[];
    var day = first;
    while (!day.isAfter(last)) {
      days.add(day);
      // 用日期分量进位，不 add(Duration(days: 1))：夏令时那天只有 23 小时
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return days;
  }

  /// 是否跨了午夜（占两个以上自然日）。
  bool get spansDays => coveringDays.length > 1;

  /// 全天日程的最后一天（含）；非全天或没有结束时间时返回开始那天。
  DateTime get lastDay => coveringDays.last;

  /// 这条日程是否覆盖 [day] 这一天。
  bool coversDay(DateTime day) => coveringDays.any(
        (d) => d.year == day.year && d.month == day.month && d.day == day.day,
      );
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

        // 详情里要告诉用户「这条来自哪个日历」，账户名兜底
        final calendarLabel = calendar.name?.trim().isNotEmpty == true
            ? calendar.name!.trim()
            : calendar.accountName?.trim();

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
          final finish = event.end;
          final allDay = event.allDay ?? false;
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
              allDay: allDay,
              // 结束时间做两件事：挡掉脏数据（早于开始、跨年），
              // 以及把两个平台对「全天事件末日」的不同理解统一成一个
              end: _normalizeEnd(begin, finish, allDay: allDay),
              calendarName: (calendarLabel?.isEmpty ?? true)
                  ? null
                  : calendarLabel,
              location: _trimmed(event.location),
              notes: _trimmed(event.description),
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
    // 按开始时间排：格子里一天只放得下一条日程，应该显示最早的那条，
    // 而不是取决于日历账户的遍历顺序；全天事件（00:00）自然排到最前
    result.sort((a, b) => a.start.compareTo(b.start));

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

/// 归一化日程的结束时间。
///
/// 做两件事：
/// 1. 全天事件统一成「最后一天的 00:00」。Android 插件已经这样给，
///    iOS 插件给的是「最后一天的次日 00:00」，不退回去跨天渲染会多算一天；
/// 2. 挡掉脏数据。真实数据里出现过结束早于开始、甚至跨年的行，
///    原样交给月视图会让一条日程铺满整年。
DateTime? _normalizeEnd(
  DateTime begin,
  DateTime? finish, {
  required bool allDay,
}) {
  if (finish == null) return null;
  if (finish.year < 2000) return null;

  final beginDay = DateTime(begin.year, begin.month, begin.day);
  if (allDay) {
    final day = DateTime(finish.year, finish.month, finish.day);
    // iOS：结束时间是「末日次日 00:00」，减回末日
    final lastDay = (!Platform.isAndroid && !finish.isAfter(day))
        ? DateTime(day.year, day.month, day.day - 1)
        : day;
    return lastDay.isBefore(beginDay) ? beginDay : lastDay;
  }

  if (!finish.isAfter(begin)) return null;
  if (finish.difference(begin).inDays > 366) return null;
  return DateTime(
    finish.year,
    finish.month,
    finish.day,
    finish.hour,
    finish.minute,
  );
}

/// 去掉首尾空白，空字符串归一成 null（详情页据此决定显示不显示这一行）。
String? _trimmed(String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty) return null;
  return text;
}
