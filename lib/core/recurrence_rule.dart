/// 重复规则的解析与下次日期计算。
///
/// 规则存成短字符串，跟着任务走：
/// * `''`              不重复
/// * `daily`           每天
/// * `weekdays`        工作日（周一到周五）
/// * `weekly:1,3,5`    每周的指定几天（1 = 周一 … 7 = 周日）
/// * `monthly:15`      每月的 15 号（该月没有 31 号时取月末）
///
/// 纯函数实现，[nextFrom] 不读系统时间，方便直接单测。
library;

import 'day.dart';

enum RecurrenceType { none, daily, weekdays, weekly, monthly }

class RecurrenceRule {
  const RecurrenceRule({
    this.type = RecurrenceType.none,
    this.weekdays = const <int>[],
    this.dayOfMonth,
  });

  final RecurrenceType type;
  final List<int> weekdays;
  final int? dayOfMonth;

  static const RecurrenceRule none = RecurrenceRule();

  /// 解析数据库里存的字符串。解析不了就当「不重复」，不让脏数据炸掉列表。
  static RecurrenceRule parse(String? raw) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return const RecurrenceRule();
    if (value == 'daily') {
      return const RecurrenceRule(type: RecurrenceType.daily);
    }
    if (value == 'weekdays') {
      return const RecurrenceRule(type: RecurrenceType.weekdays);
    }
    if (value == 'weekly') {
      return const RecurrenceRule(type: RecurrenceType.weekly);
    }
    if (value.startsWith('weekly:')) {
      final days = value
          .substring('weekly:'.length)
          .split(',')
          .map((e) => int.tryParse(e.trim()))
          .whereType<int>()
          .where((d) => d >= 1 && d <= 7)
          .toList();
      if (days.isEmpty) {
        return const RecurrenceRule(type: RecurrenceType.weekly);
      }
      days.sort();
      return RecurrenceRule(type: RecurrenceType.weekly, weekdays: days);
    }
    if (value.startsWith('monthly:')) {
      final day = int.tryParse(value.substring('monthly:'.length));
      if (day != null && day >= 1 && day <= 31) {
        return RecurrenceRule(type: RecurrenceType.monthly, dayOfMonth: day);
      }
    }
    return const RecurrenceRule();
  }

  String encode() {
    switch (type) {
      case RecurrenceType.none:
        return '';
      case RecurrenceType.daily:
        return 'daily';
      case RecurrenceType.weekdays:
        return 'weekdays';
      case RecurrenceType.weekly:
        return weekdays.isEmpty
            ? 'weekly'
            : 'weekly:${weekdays.join(',')}';
      case RecurrenceType.monthly:
        return 'monthly:${dayOfMonth ?? 1}';
    }
  }

  bool get isRepeating => type != RecurrenceType.none;

  /// 界面上显示的短标签。
  String get label {
    switch (type) {
      case RecurrenceType.none:
        return '不重复';
      case RecurrenceType.daily:
        return '每天';
      case RecurrenceType.weekdays:
        return '工作日';
      case RecurrenceType.weekly:
        if (weekdays.isEmpty) return '每周';
        const names = ['一', '二', '三', '四', '五', '六', '日'];
        return '每周${weekdays.map((d) => names[d - 1]).join('、')}';
      case RecurrenceType.monthly:
        return '每月 ${dayOfMonth ?? 1} 日';
    }
  }

  /// 从 [from] 往后算下一个执行日；不重复时返回 null。
  DateTime? nextFrom(DateTime from) {
    final base = startOfDay(from);
    switch (type) {
      case RecurrenceType.none:
        return null;
      case RecurrenceType.daily:
        return addDays(base, 1);
      case RecurrenceType.weekdays:
        var next = addDays(base, 1);
        while (next.weekday > 5) {
          next = addDays(next, 1);
        }
        return next;
      case RecurrenceType.weekly:
        final days = weekdays.isEmpty ? <int>[base.weekday] : weekdays;
        var next = addDays(base, 1);
        for (var i = 0; i < 7; i++) {
          if (days.contains(next.weekday)) return next;
          next = addDays(next, 1);
        }
        return addDays(base, 7);
      case RecurrenceType.monthly:
        final target = dayOfMonth ?? base.day;
        final firstOfNext = DateTime(base.year, base.month + 1, 1);
        // 下个月的天数：再往后一个月的第 0 天
        final daysInNext =
            DateTime(firstOfNext.year, firstOfNext.month + 1, 0).day;
        final day = target > daysInNext ? daysInNext : target;
        return DateTime(firstOfNext.year, firstOfNext.month, day);
    }
  }
}
