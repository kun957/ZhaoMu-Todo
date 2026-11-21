/// 中国法定节假日（调休）与固定节日标注。
///
/// 数据来源：国务院办公厅历年节假日安排通知
/// （与 github.com/NateScarlet/holiday-cn 整理的数据一致）。
///
/// 为什么写死在代码里：
/// * 调休安排每年由国务院单独发布，没有任何可离线推导的规律；
/// * 联网拉取要处理网络失败、缓存过期，而待办应用的核心卖点是「离线可用」；
/// * 一年几十条数据，体积可以忽略，每年更新一次即可。
///
/// 当前覆盖 2025–2026 年。表里没有的年份只做「按公历日期推导」的粗略标注
/// （元旦、劳动节、国庆节），不会瞎标调休。
library;

/// 一天的节假日状态。
class HolidayInfo {
  const HolidayInfo({
    required this.name,
    required this.isDayOff,
    this.isExempt = false,
  });

  /// 节日名，例如「春节」「国庆节、中秋节」
  final String name;

  /// true = 放假（休息日）；false = 调休上班
  final bool isDayOff;

  /// 是否来自「未发布年度安排」的粗略推导
  final bool isExempt;

  /// 格子里最短的标签，例如「休」「班」。
  String get badge => isDayOff ? '休' : '班';
}

/// 2025–2026 年法定节假日安排：[日期, 名称, 是否放假]。
const Map<String, (String, bool)> _official = {
  // —— 2025 ——
  '2025-01-01': ('元旦', true),
  '2025-01-26': ('春节', false),
  '2025-01-28': ('春节', true),
  '2025-01-29': ('春节', true),
  '2025-01-30': ('春节', true),
  '2025-01-31': ('春节', true),
  '2025-02-01': ('春节', true),
  '2025-02-02': ('春节', true),
  '2025-02-03': ('春节', true),
  '2025-02-04': ('春节', true),
  '2025-02-08': ('春节', false),
  '2025-04-04': ('清明节', true),
  '2025-04-05': ('清明节', true),
  '2025-04-06': ('清明节', true),
  '2025-04-27': ('劳动节', false),
  '2025-05-01': ('劳动节', true),
  '2025-05-02': ('劳动节', true),
  '2025-05-03': ('劳动节', true),
  '2025-05-04': ('劳动节', true),
  '2025-05-05': ('劳动节', true),
  '2025-05-31': ('端午节', true),
  '2025-06-01': ('端午节', true),
  '2025-06-02': ('端午节', true),
  '2025-09-28': ('国庆节、中秋节', false),
  '2025-10-01': ('国庆节、中秋节', true),
  '2025-10-02': ('国庆节、中秋节', true),
  '2025-10-03': ('国庆节、中秋节', true),
  '2025-10-04': ('国庆节、中秋节', true),
  '2025-10-05': ('国庆节、中秋节', true),
  '2025-10-06': ('国庆节、中秋节', true),
  '2025-10-07': ('国庆节、中秋节', true),
  '2025-10-08': ('国庆节、中秋节', true),
  '2025-10-11': ('国庆节、中秋节', false),
  // —— 2026（国办发明电〔2025〕7 号）——
  '2026-01-01': ('元旦', true),
  '2026-01-02': ('元旦', true),
  '2026-01-03': ('元旦', true),
  '2026-01-04': ('元旦', false),
  '2026-02-14': ('春节', false),
  '2026-02-15': ('春节', true),
  '2026-02-16': ('春节', true),
  '2026-02-17': ('春节', true),
  '2026-02-18': ('春节', true),
  '2026-02-19': ('春节', true),
  '2026-02-20': ('春节', true),
  '2026-02-21': ('春节', true),
  '2026-02-22': ('春节', true),
  '2026-02-23': ('春节', true),
  '2026-02-28': ('春节', false),
  '2026-04-04': ('清明节', true),
  '2026-04-05': ('清明节', true),
  '2026-04-06': ('清明节', true),
  '2026-05-01': ('劳动节', true),
  '2026-05-02': ('劳动节', true),
  '2026-05-03': ('劳动节', true),
  '2026-05-04': ('劳动节', true),
  '2026-05-05': ('劳动节', true),
  '2026-05-09': ('劳动节', false),
  '2026-06-19': ('端午节', true),
  '2026-06-20': ('端午节', true),
  '2026-06-21': ('端午节', true),
  '2026-09-20': ('国庆节', false),
  '2026-09-25': ('中秋节', true),
  '2026-09-26': ('中秋节', true),
  '2026-09-27': ('中秋节', true),
  '2026-10-01': ('国庆节', true),
  '2026-10-02': ('国庆节', true),
  '2026-10-03': ('国庆节', true),
  '2026-10-04': ('国庆节', true),
  '2026-10-05': ('国庆节', true),
  '2026-10-06': ('国庆节', true),
  '2026-10-07': ('国庆节', true),
  '2026-10-10': ('国庆节', false),
};

/// 已内置完整年度安排的年份。
int get holidayDataFirstYear => 2025;
int get holidayDataLastYear => 2026;

/// 查某天的节假日信息；不是节假日 / 调休日时返回 null。
HolidayInfo? holidayFor(DateTime date) {
  final key = _key(date);
  final official = _official[key];
  if (official != null) {
    return HolidayInfo(name: official.$1, isDayOff: official.$2);
  }
  // 年度安排还没内置时，只标「肯定不会错」的固定日期
  return _fallbackHoliday(date);
}

/// 固定日期的粗略标注：元旦、劳动节、国庆节。
///
/// 不推测调休、不推测农历节日（春节/清明/端午/中秋的日期每年都在变，
/// 而且中间会夹调休），宁可少标也不标错。
HolidayInfo? _fallbackHoliday(DateTime date) {
  if (date.year >= holidayDataFirstYear && date.year <= holidayDataLastYear) {
    return null;
  }
  if (date.month == 1 && date.day == 1) {
    return const HolidayInfo(name: '元旦', isDayOff: true, isExempt: true);
  }
  if (date.month == 5 && date.day == 1) {
    return const HolidayInfo(name: '劳动节', isDayOff: true, isExempt: true);
  }
  if (date.month == 10 && (date.day >= 1 && date.day <= 3)) {
    return const HolidayInfo(name: '国庆节', isDayOff: true, isExempt: true);
  }
  return null;
}

String _key(DateTime date) => '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// 某个月内的节假日统计：放假天数、调休上班天数、节日名单。
class MonthHolidays {
  const MonthHolidays({
    required this.offDays,
    required this.workDays,
    required this.names,
    required this.hasExactData,
  });

  /// 本月放假天数
  final int offDays;

  /// 本月调休上班天数（周末被借走上班）
  final int workDays;

  /// 本月涉及的节日名（去重、按日期先后）
  final List<String> names;

  /// true = 该月落在已内置的年度安排里；false = 只是粗略标注
  final bool hasExactData;

  bool get isEmpty => offDays == 0 && workDays == 0 && names.isEmpty;

  factory MonthHolidays.of(int year, int month) {
    final daysInMonth = DateTime(year, month + 1, 0).day;
    var off = 0;
    var work = 0;
    final names = <String>[];
    for (var d = 1; d <= daysInMonth; d++) {
      final info = holidayFor(DateTime(year, month, d));
      if (info == null) continue;
      if (info.isDayOff) {
        off++;
        if (!names.contains(info.name)) names.add(info.name);
      } else {
        work++;
      }
    }
    return MonthHolidays(
      offDays: off,
      workDays: work,
      names: names,
      hasExactData: year >= holidayDataFirstYear && year <= holidayDataLastYear,
    );
  }
}
