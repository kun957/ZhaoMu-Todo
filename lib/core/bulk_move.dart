/// 批量移动待办的纯逻辑：选中日期的规范化与连续日期合并。
///
/// 界面只关心「哪些天被选中」「这些天能压成几段查询区间」，
/// 所以全部做成不碰数据库、不碰 Widget 的纯函数，方便单测。
library;

import 'day.dart';

/// 一组选中的自然日：去重、按时间升序，且统一对齐到 00:00。
///
/// 做成不可变值对象是为了当 Riverpod family 的 key：
/// 每次 build 都会新建一个实例，只有 [==] 判等才能命中同一个 provider，
/// 否则点一下日期就会多订阅一条数据库流。
class DaySelection {
  DaySelection([Iterable<DateTime> days = const <DateTime>[]])
      : _days = _normalize(days);

  final List<DateTime> _days;

  static List<DateTime> _normalize(Iterable<DateTime> days) {
    final unique = <DateTime>{};
    for (final day in days) {
      unique.add(startOfDay(day));
    }
    final sorted = unique.toList()..sort();
    return List<DateTime>.unmodifiable(sorted);
  }

  /// 选中的日期，已排序且只读。
  List<DateTime> get days => _days;

  int get length => _days.length;

  bool get isEmpty => _days.isEmpty;

  bool get isNotEmpty => _days.isNotEmpty;

  bool contains(DateTime day) => _days.contains(startOfDay(day));

  /// 点一下：没选中就加上，已选中就去掉。
  DaySelection toggle(DateTime day) {
    final target = startOfDay(day);
    return contains(target) ? removing([target]) : adding([target]);
  }

  /// 并入更多日期（快速选择「本周 / 整月 / 有任务的天」时用）。
  DaySelection adding(Iterable<DateTime> days) {
    if (days.isEmpty) return this;
    return DaySelection([..._days, ...days]);
  }

  DaySelection removing(Iterable<DateTime> days) {
    if (days.isEmpty) return this;
    final drop = days.map(startOfDay).toSet();
    return DaySelection(_days.where((day) => !drop.contains(day)));
  }

  DaySelection get cleared => DaySelection();

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DaySelection) return false;
    if (other._days.length != _days.length) return false;
    for (var i = 0; i < _days.length; i++) {
      if (other._days[i] != _days[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_days);

  @override
  String toString() => 'DaySelection(${_days.join(', ')})';
}

/// 一段连续的自然日，左闭右开：`[start, end)`。
///
/// 选一整月会压成一段，查询条件就从 31 组 `between` 变成 1 组。
typedef DaySpan = ({DateTime start, DateTime end});

/// 把选中的日期压成尽量少的连续区间（已排序、已去重）。
List<DaySpan> daySpans(Iterable<DateTime> days) {
  final sorted = DaySelection(days).days;
  if (sorted.isEmpty) return const <DaySpan>[];

  final spans = <DaySpan>[];
  var start = sorted.first;
  var end = addDays(start, 1);
  for (final day in sorted.skip(1)) {
    // 下一天正好接在这一段的末尾：并进去，不新开一段。
    if (isSameDay(day, end)) {
      end = addDays(day, 1);
      continue;
    }
    spans.add((start: start, end: end));
    start = day;
    end = addDays(day, 1);
  }
  spans.add((start: start, end: end));
  return spans;
}

/// 选中日期的摘要，例如「11月18日、11月19日 等 5 天」。
///
/// [limit] 是摘要里最多列出几天；超出的部分只报总数，免得把一行撑爆。
String selectedDaysLabel(DaySelection selection, {int limit = 3}) {
  if (selection.isEmpty) return '还没有选日期';
  final shown = selection.days
      .take(limit)
      .map((day) => '${day.month}月${day.day}日')
      .join('、');
  if (selection.length <= limit) return shown;
  return '$shown 等 ${selection.length} 天';
}

/// 目标日期的短标签：今天 / 明天 / 昨天 / 11月20日。
///
/// 和 [dueLabel] 不同，这里**不**标「逾期」——批量移动可以往回挪，
/// 过去的日期只是一个目标，不该被说成过期。
String moveTargetLabel(DateTime day, DateTime today) {
  final target = startOfDay(day);
  if (isSameDay(target, today)) return '今天';
  if (isSameDay(target, addDays(today, 1))) return '明天';
  if (isSameDay(target, addDays(today, -1))) return '昨天';
  return '${target.month}月${target.day}日';
}
