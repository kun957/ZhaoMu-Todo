/// 日期工具：所有函数都以「自然日」为单位，避免时区与夏令时带来的偏移。
///
/// 待办类应用里最容易被忽略的 bug 就是「今天」的边界：
/// 直接用 `DateTime.now()` 做比较会把时分秒带进来，导致今天新建的任务
/// 在几秒后就查不到了。这里统一先对齐到 00:00 再比较。
library;

/// 取某天的 00:00（本地时区）。
DateTime startOfDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// 在自然日上加减天数，跨月/跨年由 [DateTime] 自动进位。
DateTime addDays(DateTime value, int days) =>
    DateTime(value.year, value.month, value.day + days);

/// 判断两个时间是否落在同一个自然日。
bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 把截止日期渲染成人话标签；[today] 需传入今天 00:00。
String dueLabel(DateTime? due, DateTime today) {
  if (due == null) return '收集箱';
  final day = startOfDay(due);
  if (isSameDay(day, today)) return '今天';
  if (isSameDay(day, addDays(today, 1))) return '明天';
  if (isSameDay(day, addDays(today, -1))) return '昨天';
  if (day.isBefore(today)) return '${day.month}月${day.day}日 · 逾期';
  return '${day.month}月${day.day}日';
}

/// 用于列表标题的短日期，例如「11月16日 周日」。
String headerDateLabel(DateTime day) {
  const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return '${day.month}月${day.day}日 ${weekdays[day.weekday - 1]}';
}
