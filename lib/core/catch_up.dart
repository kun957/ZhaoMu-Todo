/// 「新的一天，先把昨天没做完的挪到今天」的规则与偏好。
///
/// 三条规则都只跟日期有关，所以全做成纯函数，单测不碰界面：
/// * 提醒对象是**今天之前**还没完成的任务——昨天的，以及更早的逾期；
/// * 一天只处理一次，点过「今日不再提醒」也算处理过；
/// * 设置里关掉就彻底不出现。
///
/// 处理方式有两种（[CatchUpMode]）：「每天问我」浮出卡片由用户决定，
/// 「自动移到今天」不弹卡片、打开 App 时直接把遗留挪走。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'day.dart';
import 'theme_controller.dart';

/// 遗留待办的处理方式。
enum CatchUpMode {
  /// 每天第一次打开时浮出提醒卡片，由用户决定挪不挪（默认）。
  prompt('prompt'),

  /// 不再询问，打开 App 时直接把遗留待办移到今天。
  auto('auto');

  const CatchUpMode(this.key);

  /// 落盘用的名字，原生小组件那边也按这个字符串读。
  final String key;

  /// 认不出来的名字（老版本、手改坏了）一律退回「每天问我」。
  static CatchUpMode parse(String? raw) => CatchUpMode.values.firstWhere(
        (mode) => mode.key == raw,
        orElse: () => CatchUpMode.prompt,
      );
}

/// 「每日遗留提醒」的持久化偏好。
class CatchUpSettings {
  const CatchUpSettings({
    required this.enabled,
    this.promptedOn,
    this.autoMovedOn,
    this.mode = CatchUpMode.prompt,
  });

  /// 设置页的开关，默认开着。
  final bool enabled;

  /// 最近一次**弹过提醒卡片**的自然日（00:00）。null 表示从来没弹过。
  final DateTime? promptedOn;

  /// 最近一次**执行过自动移动**的自然日（00:00）。null 表示从来没自动挪过。
  ///
  /// 和 [promptedOn] 分开记：两种模式各有一天的额度，互不占用。
  /// 共用一本账会出那种事故——当天先弹过卡片（额度记在卡片头上），
  /// 用户中途切到自动模式，一看账本「今天处理过了」就不挪了。
  final DateTime? autoMovedOn;

  /// 处理方式：弹卡片问，还是直接挪。
  final CatchUpMode mode;

  /// [day] 这一天是不是已经弹过提醒卡片了。
  bool promptedOnDay(DateTime day) =>
      promptedOn != null && isSameDay(promptedOn!, day);

  /// [day] 这一天是不是已经执行过自动移动了。
  bool autoMovedOnDay(DateTime day) =>
      autoMovedOn != null && isSameDay(autoMovedOn!, day);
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
  static const String autoDayKey = 'catch_up_auto_day';
  static const String modeKey = 'catch_up_mode';

  static CatchUpSettings _read(SharedPreferences prefs) => CatchUpSettings(
        enabled: prefs.getBool(enabledKey) ?? true,
        promptedOn: _parseDay(prefs.getString(promptedDayKey)),
        autoMovedOn: _parseDay(prefs.getString(autoDayKey)),
        mode: CatchUpMode.parse(prefs.getString(modeKey)),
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
    state = CatchUpSettings(
      enabled: value,
      promptedOn: state.promptedOn,
      autoMovedOn: state.autoMovedOn,
      mode: state.mode,
    );
    await _prefs.setBool(enabledKey, value);
  }

  /// 切换处理方式。模式只在「开着」的前提下有意义，这里不顺手改开关。
  Future<void> setMode(CatchUpMode mode) async {
    state = CatchUpSettings(
      enabled: state.enabled,
      promptedOn: state.promptedOn,
      autoMovedOn: state.autoMovedOn,
      mode: mode,
    );
    await _prefs.setString(modeKey, mode.key);
  }

  /// 记下「今天已经弹过提醒卡片」，同一天里不再重复出现。
  Future<void> markPrompted(DateTime day) async {
    final prompted = startOfDay(day);
    state = CatchUpSettings(
      enabled: state.enabled,
      promptedOn: prompted,
      autoMovedOn: state.autoMovedOn,
      mode: state.mode,
    );
    await _prefs.setString(promptedDayKey, _formatDay(prompted));
  }

  /// 记下「今天已经执行过自动移动」，同一天里不再重复挪。
  ///
  /// 和 [markPrompted] 各记各的账：自动模式一天动一次手，提醒卡片一天
  /// 弹一次，谁也不占谁的额度。
  Future<void> markAutoMoved(DateTime day) async {
    final moved = startOfDay(day);
    state = CatchUpSettings(
      enabled: state.enabled,
      promptedOn: state.promptedOn,
      autoMovedOn: moved,
      mode: state.mode,
    );
    await _prefs.setString(autoDayKey, _formatDay(moved));
  }
}

final catchUpSettingsProvider =
    StateNotifierProvider<CatchUpController, CatchUpSettings>(
  (ref) => CatchUpController(ref.watch(sharedPreferencesProvider)),
);
