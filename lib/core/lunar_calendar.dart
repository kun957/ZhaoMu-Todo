/// 农历（阴历）与二十四节气：纯计算，不联网；数据覆盖 1900–2100 年。
///
/// 实现要点：
/// * 农历换算只查两张预生成的字符表（`_monthLenSeq` / `_leapMonthSeq`），
///   运行时只做字符串取字符与整数加减，不含任何位运算或浮点估算；
/// * 阳历天数由「整年天数 + 月起点 + 月内天数」逐项相加得到，闰年单独判断；
/// * 节气按太阳视黄经求解（Meeus 简化公式 + ΔT 近似），误差远小于一天。
library;

import 'dart:math' as math;

/// 农历日子写法（1~30）。
const List<String> _dayNames = [
  '初一', '初二', '初三', '初四', '初五', '初六', '初七', '初八', '初九', '初十', //
  '十一', '十二', '十三', '十四', '十五', '十六', '十七', '十八', '十九', '二十', //
  '廿一', '廿二', '廿三', '廿四', '廿五', '廿六', '廿七', '廿八', '廿九', '三十', //
];

/// 农历月份写法（1~12）。
const List<String> _monthNames = [
  '正月', '二月', '三月', '四月', '五月', '六月', //
  '七月', '八月', '九月', '十月', '冬月', '腊月', //
];

/// 二十四节气，从「小寒」开始、按太阳黄经每 15° 一个。
const List<String> kSolarTerms = [
  '小寒', '大寒', '立春', '雨水', '惊蛰', '春分', //
  '清明', '谷雨', '立夏', '小满', '芒种', '夏至', //
  '小暑', '大暑', '立秋', '处暑', '白露', '秋分', //
  '寒露', '霜降', '立冬', '小雪', '大雪', '冬至', //
];

/// 平年每月 1 号的累计天数（1~12 月）。
const List<int> _monthStart = [
  0,
  31,
  59,
  90,
  120,
  151,
  181,
  212,
  243,
  273,
  304,
  334,
];

/// 农历日期与节气信息。
class LunarDay {
  const LunarDay({
    required this.year,
    required this.month,
    required this.day,
    required this.isLeapMonth,
    required this.term,
  });

  /// 农历年（春节为界）
  final int year;

  /// 农历月 1~12，闰月时与所属月份同值
  final int month;

  /// 农历日 1~30
  final int day;

  /// 当天是否处在闰月里
  final bool isLeapMonth;

  /// 当天是某个节气时给出名字，否则为 null
  final String? term;

  /// 月份写法，例如「正月」「冬月」「闰六月」。
  String get monthLabel => '${isLeapMonth ? '闰' : ''}${_monthNames[month - 1]}';

  /// 日子写法，例如「初一」「廿三」「三十」。
  String get dayLabel => _dayNames[day - 1];

  /// 是否落在某个农历月的初一。
  bool get isFirstDay => day == 1;

  /// 月历格子里显示的短标签：节气 / 初一显示月份名 / 其余显示初几。
  String get shortLabel {
    if (term != null) return term!;
    if (isFirstDay) return monthLabel;
    return dayLabel;
  }

  /// 节气或初一，格子里用主色强调。
  bool get isFestivalDay => term != null || isFirstDay;

  @override
  String toString() =>
      'LunarDay($year/$monthLabel$dayLabel${term == null ? '' : ' $term'})';
}

/// 某一天的农历信息（1900–2100 年以外返回 null）。
LunarDay? lunarFor(DateTime date) {
  if (date.year < 1900 || date.year > 2100) return null;
  final offsetOfYear = _daysFrom1900(date.year, date.month, date.day);
  if (offsetOfYear < 0) return null;
  final yearIndex = _lunarYearIndex(offsetOfYear);
  final restOfYear = offsetOfYear - _yearStarts[yearIndex];
  final result = _locate(yearIndex, restOfYear);
  return LunarDay(
    year: 1900 + yearIndex,
    month: result[0],
    day: result[1],
    isLeapMonth: result[2] == 1,
    term: _solarTermOf(date),
  );
}

/// 公历日期距 1900-01-31 的天数（1900-01-31 为 0）。
int _daysFrom1900(int year, int month, int day) {
  var days = 365 * (year - 1900);
  var y = 1900;
  while (y < year) {
    if (_isLeapYear(y)) {
      days += 1;
    }
    y += 1;
  }
  days += _monthStart[month - 1];
  if (_isLeapYear(year) && month > 2) {
    days += 1;
  }
  days += day - 1;
  // 1900-01-31 是 1900 年的第 30 天（0 起算）
  return days - 30;
}

/// 公历闰年判断。
bool _isLeapYear(int year) {
  if (year % 4 != 0) return false;
  if (year % 100 != 0) return true;
  return year % 400 == 0;
}

/// 定位某农历年内第 [restOfYear] 天是几月几日：[月, 日, 是否闰月(1/0)]。
List<int> _locate(int yearIndex, int restOfYear) {
  final leapMonth = _leapMonthOf(yearIndex);
  final leapLength = _leapLengthOf(yearIndex);
  var cursor = restOfYear;
  var monthNo = 1;
  var inLeap = 0;
  while (monthNo <= 12) {
    final length =
        inLeap == 1 ? leapLength : _monthLengthOf(yearIndex, monthNo);
    if (cursor < length) {
      return [monthNo, cursor + 1, inLeap];
    }
    cursor = cursor - length;
    if (inLeap == 1) {
      inLeap = 0;
      monthNo = monthNo + 1;
    } else if (leapMonth > 0 && monthNo == leapMonth) {
      inLeap = 1;
    } else {
      monthNo = monthNo + 1;
    }
  }
  return [12, cursor + 1, 0];
}

/// 第 [monthNo] 个月（1~12）的长度：30 或 29。
int _monthLengthOf(int yearIndex, int monthNo) {
  final code = _monthLenSeq.codeUnitAt(yearIndex * 13 + monthNo - 1);
  return code == 0x31 ? 30 : 29;
}

/// 某农历年闰哪个月（0 = 不闰）。
int _leapMonthOf(int yearIndex) {
  final c = _leapMonthSeq.codeUnitAt(yearIndex);
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c == 0x61) return 10;
  if (c == 0x62) return 11;
  return 0;
}

/// 某农历年闰月的天数（没有闰月时返回 0）。
int _leapLengthOf(int yearIndex) {
  if (_leapMonthOf(yearIndex) == 0) return 0;
  final code = _monthLenSeq.codeUnitAt(yearIndex * 13 + 12);
  return code == 0x31 ? 30 : 29;
}

/// 某个农历年的总天数。
int _yearLength(int yearIndex) {
  var sum = 0;
  for (var m = 1; m <= 12; m++) {
    sum += _monthLengthOf(yearIndex, m);
  }
  return sum + _leapLengthOf(yearIndex);
}

/// 每年正月初一距 1900-01-31 的天数。
final List<int> _yearStarts = _buildYearStarts();

List<int> _buildYearStarts() {
  final list = <int>[];
  var sum = 0;
  for (var y = 0; y <= 201; y++) {
    list.add(sum);
    if (y < 201) {
      sum += _yearLength(y);
    }
  }
  return list;
}

/// 二分查「距 1900-01-31 第 [offset] 天」所在的农历年下标。
int _lunarYearIndex(int offset) {
  var lo = 0;
  var hi = 200;
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    final start = _yearStarts[mid];
    if (start <= offset) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo;
}

/// 当天是否是节气，是则返回节气名。
String? _solarTermOf(DateTime date) {
  final year = date.year;
  final month = date.month;
  final day = date.day;
  if (year < 1900 || year > 2100) return null;
  for (var i = 0; i < 2; i++) {
    final approx = i == 0 ? 6 : 21;
    // 节气只会落在上旬 3~9 号或下旬 18~24 号，放宽到 ±4 天避免漏判
    if ((day - approx).abs() > 4) continue;
    final index = (month - 1) * 2 + i;
    if (_solarTermDay(year, index) == day) return kSolarTerms[index];
  }
  return null;
}

/// 第 [index] 个节气（0 = 小寒）在 [year] 年里落在几号。
int _solarTermDay(int year, int index) {
  final target = (285 + index * 15) % 360;
  final month = index ~/ 2 + 1;
  final start = index.isEven ? 2 : 16;
  final end = index.isEven ? 12 : 27;
  var gapBefore =
      _wrap180(target - _solarLongitude(_julianDay(year, month, start)));
  for (var day = start + 1; day <= end; day++) {
    final gapAfter =
        _wrap180(target - _solarLongitude(_julianDay(year, month, day)));
    if (gapBefore >= 0 && gapAfter < 0) {
      return -gapAfter <= gapBefore ? day : day - 1;
    }
    gapBefore = gapAfter;
  }
  return index.isEven ? 6 : 21;
}

/// 角度差折算到 (-180, 180]。
double _wrap180(double degrees) {
  var v = degrees % 360;
  if (v > 180) v -= 360;
  if (v <= -180) v += 360;
  return v;
}

/// 儒略日（0h UT = 当天 0 点）。
double _julianDay(int year, int month, int day) {
  var y = year;
  var m = month;
  if (m <= 2) {
    y -= 1;
    m += 12;
  }
  final a = (y / 100).floor();
  final b = 2 - a + (a ~/ 4);
  return (365.25 * (y + 4716)).floor() +
      (30.6001 * (m + 1)).floor() +
      day +
      b -
      1524.5;
}

/// 太阳视黄经（度），入参为儒略日（UT）。
double _solarLongitude(double julian) {
  final tt = julian + _deltaTSeconds(julian) / 86400;
  final t = (tt - 2451545.0) / 36525;
  final l0 = _norm360(280.46646 + t * (36000.76983 + t * 0.0003032));
  final m = _norm360(357.52911 + t * (35999.05029 - 0.0001537 * t));
  final mRad = m * math.pi / 180;
  final center = (1.914602 - t * (0.004817 + t * 0.000014)) * math.sin(mRad) +
      (0.019993 - 0.000101 * t) * math.sin(2 * mRad) +
      0.000289 * math.sin(3 * mRad);
  final omega = (125.04 - 1934.136 * t) * math.pi / 180;
  return _norm360(l0 + center - 0.00569 - 0.00478 * math.sin(omega));
}

double _norm360(double value) {
  final r = value % 360;
  return r < 0 ? r + 360 : r;
}

/// ΔT（TT - UT，秒）近似，精度远高于「一天」。
double _deltaTSeconds(double julian) {
  final year = 2000 + (julian - 2451545.0) / 365.2422;
  if (year >= 2005 && year <= 2050) {
    final t = year - 2000;
    return 62.92 + 0.32217 * t + 0.005589 * t * t;
  }
  if (year >= 1986 && year < 2005) {
    final t = year - 2000;
    return 63.86 +
        0.3345 * t -
        0.060374 * t * t +
        0.0017275 * t * t * t +
        0.000651814 * t * t * t * t +
        0.00002373599 * t * t * t * t * t;
  }
  final u = (year - 1820) / 100;
  return -20 + 32 * u * u;
}

/// 1900–2100 年每年 13 个字符的月长序列（正月..十二月 + 闰月）。
///
/// * '1' = 30 天，'0' = 29 天；
/// * 无闰月的年份，第 13 个字符不会被读取。
const String _monthLenSeq =
    '0100101111010010010101110010100101011100101010011010110100100110011011001010'
    '1001100101010110101011010100100110101101001010101110100100101011100101001011'
    '0110101001001101011010010010101101001001011101101010100011010110101001010110'
    '1101001001010110110010010010111101001001011101010010010110101101001011001101'
    '0100101001101101010001010101101011001010110110010010101011100101001011110010'
    '0100101110011001010110011010100101001110101001010011010101001101011010110100'
    '0101011011001000011011101100100101110011001000110111100100101010110101001010'
    '0110110001010110110101010100101011010100101001011011100100101110101001001011'
    '0101101001010110101010010101010110101010100110110010100101101010101001010011'
    '0101101001101101001010010110110010001010111101010010101101010100110100111010'
    '0101010011010101010010101110101001010101101010010010110110010101010111001010'
    '0101011100101001001100111100100110011011001010100101101101010010101101010010'
    '0101101101001001101110100100101011010101001001101011010100110101101001001010'
    '1101010101010101101010100010110110101001001010110101100101011011001001001101'
    '1010101001011101010010010110101100100111001101010010100110110101000101011110'
    '1000101010110110010010101011100100101011110010010010111001100100101100111010'
    '0101001110101001010011010110101001010101110001010101101100100101101101010010'
    '0101110011001001011001101100101010110101001010011011010010100111010101010010'
    '1011010100101010111011000100101110101001001011010110010101011010101001010101'
    '0110100101001011101010100101011010101001010101110100100101110100101001011011'
    '0010100010111101010010101101010100100110011110010101001101010101001010110101'
    '0100101101101010010010110110010100110111001010010011100110100100110011101010'
    '0110011010101001100101101010100011101101010010010110110100100101011110010010'
    '1011010101001001101011010000101111101001001010110101010010011011101010001011'
    '0101101000101011011010010101011011001001001101101010010101110101001001011010'
    '1010100101010110010010110110110100100101011011010001001011011011001001101110'
    '0100100111110010010010111001100100101100110100010101111010100101001101011001'
    '0010100110110011010101011100101000101110011010010111001100100101100110101010'
    '1010110101001010011011010010100101110101010010101101010010100110110100101010'
    '1110100101001011010101010011011010101001010101011010010100101101101010010101'
    '1010101001010101101001010101110100101001011011001010010101101011001001110011'
    '0100100110011100110011001101010101001010110101010010010110101101001011011001'
    '0100101011100101010011100110100010110011101001011001101010100100110110101010'
    '0011010101010101010110110100100101011100101010011101010100010110101101000101'
    '01011110010010101101010100100';

/// 1900–2100 年每年闰哪个月（1 个字符，0 表示不闰）。
///
/// 闰十月/十一月用 'a'/'b' 表示，避免占两个字符。
const String _leapMonthSeq =
    '8005004002060050020700500400206005003070060040020700500308006004003070050040'
    '80060040a006005003080050040020700500409006004002060050030b006005002070050030'
    '8006004003070050040800600400307005004080060040020';
