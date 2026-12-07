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

/// 两个日期相差几个自然日（[to] 晚于 [from] 时为正）。
///
/// 先按 UTC 的「年月日」重排再相减：直接用本地时间做差，
/// 遇上夏令时切换的那一天会算出 23 / 25 小时，`inDays` 就会少算一天。
int daysBetween(DateTime from, DateTime to) {
  final a = DateTime.utc(from.year, from.month, from.day);
  final b = DateTime.utc(to.year, to.month, to.day);
  return b.difference(a).inDays;
}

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

/// 单个字的星期，日期条上空间紧张时用。
const List<String> kWeekdayShort = ['一', '二', '三', '四', '五', '六', '日'];

/// 该日期所在周的周一（本地自然日）。
DateTime startOfWeek(DateTime day) =>
    addDays(startOfDay(day), -(day.weekday - 1));

/// 该日期所在周的 7 天，周一到周日。
List<DateTime> weekOf(DateTime day) {
  final monday = startOfWeek(day);
  return List.generate(7, (i) => addDays(monday, i));
}

/// 某个月的 42 天网格（6 行 × 7 列，周一起始），首尾补上相邻月的日期。
///
/// 固定 42 格的好处是切换月份时高度不跳动；月视图现在改用
/// [monthWeekCount] 决定要几行，只有批量移动那种要「每个月一样高」的地方
/// 还按 42 格铺。
List<DateTime> monthGrid(DateTime month) {
  final firstOfMonth = DateTime(month.year, month.month, 1);
  final start = startOfWeek(firstOfMonth);
  return List.generate(42, (i) => addDays(start, i));
}

/// 这个月实际要几行：5 行或 6 行（4 行的二月每 28 年才碰上一次）。
///
/// 月视图按它决定行数，装得下的月份就不再多挂一行全是灰色的日期——
/// 十二月要的 5 行排满屏幕，比 6 行挤在一起能多看一条安排。
int monthWeekCount(DateTime month) {
  final first = DateTime(month.year, month.month, 1);
  // 周一起始：1 号是周一时前面不用补格
  final leading = first.weekday - 1;
  // 下个月的第 0 天就是这个月的最后一天
  final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
  return ((leading + daysInMonth) / 7).ceil();
}

/// 该日期所在月的 1 号。
DateTime startOfMonth(DateTime day) => DateTime(day.year, day.month, 1);

/// 月份加减，自动处理跨年。
DateTime addMonths(DateTime month, int delta) =>
    DateTime(month.year, month.month + delta, 1);

/// 标题里用的月份，例如「2026年11月」。
String monthTitle(DateTime month) => '${month.year}年${month.month}月';
