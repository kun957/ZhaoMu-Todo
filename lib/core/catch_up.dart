/// 「新的一天，先把昨天没做完的挪到今天」的规则与偏好。
///
/// 三条规则都只跟日期有关，所以全做成纯函数，单测不碰界面：
/// * 提醒对象是**今天之前**还没完成的任务——昨天的，以及更早的逾期；
/// * 一天只提醒一次，点过「今日不再提醒」也算提醒过；
/// * 设置里关掉就彻底不出现。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'day.dart';
import 'theme_controller.dart';

/// 「每日遗留提醒」的持久化偏好。
class CatchUpSettings {
  const CatchUpSettings({required this.enabled, this.promptedOn});

  /// 设置页的开关，默认开着。
  final bool enabled;

  /// 最近一次提醒过的自然日（00:00）。null 表示从来没提醒过。
  final DateTime? promptedOn;

  /// [day] 这一天是不是已经提醒过了。
  bool promptedOnDay(DateTime day) =>
      promptedOn != null && isSameDay(promptedOn!, day);
}

/// 这张卡片现在是不是真的落在用户眼前。
///
/// 「显示即算提醒过」只在这种时候才成立：首页在 IndexedStack 里**始终**
/// 会被 build（停在日历、专注、统计、设置页时也一样），被别的页面盖住时
/// 也仍然在树里。如果只按「build 到就算提醒过」记账，这些用户根本没看见的帧
/// 会把当天唯一的一次提醒额度用掉——凌晨停在别的 tab 过夜，第二天早上
/// 冷启动就什么都不弹了。
bool catchUpIsObservable({
  required bool tabVisible,
  required bool routeCurrent,
}) =>
    tabVisible && routeCurrent;

/// 现在该不该弹「把遗留待办移到今天」。
///
/// 只有「开着开关 + 确实有没做完的 + 今天还没提醒过」三个条件同时成立才弹。
bool shouldOfferCatchUp({
  required bool enabled,
  required DateTime? promptedOn,
  required DateTime today,
  required int overdueCount,
}) {
  if (!enabled || overdueCount <= 0) return false;
  return promptedOn == null || !isSameDay(promptedOn, today);
}

/// 卡片第一句：全是昨天遗留就说「昨天」，更早的直接说总数。
String catchUpHeadline({
  required int count,
  required DateTime earliest,
  required DateTime today,
}) {
  final days = daysBetween(earliest, today);
  if (days == 1) return '昨天，您有 $count 条待办尚未完成';
  return '您有 $count 条待办尚未完成';
}

/// 卡片第二句：解释最老的那条拖了多久，或者干脆问一句要不要挪。
String catchUpNote({required DateTime earliest, required DateTime today}) {
  final days = daysBetween(earliest, today);
  if (days <= 1) return '要把它们一起移到今天吗？';
  return '最早的一条在 ${earliest.month}月${earliest.day}日，已逾期 $days 天';
}

/// 读 / 写两个偏好：开关状态、最近提醒的日子。
class CatchUpController extends StateNotifier<CatchUpSettings> {
  CatchUpController(this._prefs) : super(_read(_prefs));

  final SharedPreferences _prefs;

  static const String enabledKey = 'catch_up_enabled';
  static const String promptedDayKey = 'catch_up_prompted_day';

  static CatchUpSettings _read(SharedPreferences prefs) => CatchUpSettings(
        enabled: prefs.getBool(enabledKey) ?? true,
        promptedOn: _parseDay(prefs.getString(promptedDayKey)),
      );

  /// 存成 `yyyy-MM-dd`，人肉排查偏好文件时也能一眼看懂。
  static String _formatDay(DateTime day) {
    final month = day.month.toString().padLeft(2, '0');
    final dayOfMonth = day.day.toString().padLeft(2, '0');
    return '${day.year}-$month-$dayOfMonth';
  }

  static DateTime? _parseDay(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    return DateTime(year, month, day);
  }

  Future<void> setEnabled(bool value) async {
    state = CatchUpSettings(enabled: value, promptedOn: state.promptedOn);
    await _prefs.setBool(enabledKey, value);
  }

  /// 记下「今天已经提醒过」，同一天里不再重复出现。
  Future<void> markPrompted(DateTime day) async {
    final prompted = startOfDay(day);
    state = CatchUpSettings(enabled: state.enabled, promptedOn: prompted);
    await _prefs.setString(promptedDayKey, _formatDay(prompted));
  }
}

final catchUpSettingsProvider =
    StateNotifierProvider<CatchUpController, CatchUpSettings>(
  (ref) => CatchUpController(ref.watch(sharedPreferencesProvider)),
);
