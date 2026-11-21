import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/holidays.dart';
import 'package:todo/core/lunar_calendar.dart';

void main() {
  group('农历日期', () {
    test('已知春节对得上', () {
      // 2026-02-17 是农历 2026 年正月初一（新华社/国办通知均为此日）
      final f = lunarFor(DateTime(2026, 2, 17))!;
      expect(f.year, 2026);
      expect(f.month, 1);
      expect(f.day, 1);
      expect(f.monthLabel, '正月');
      expect(f.shortLabel, '正月');

      // 2025 春节：1 月 29 日
      final g = lunarFor(DateTime(2025, 1, 29))!;
      expect([g.year, g.month, g.day], [2025, 1, 1]);

      // 2024 春节：2 月 10 日
      final h = lunarFor(DateTime(2024, 2, 10))!;
      expect([h.year, h.month, h.day], [2024, 1, 1]);
    });

    test('中秋对得上（八月十五）', () {
      final f = lunarFor(DateTime(2026, 9, 25))!;
      expect([f.month, f.day], [8, 15]);
      expect(f.dayLabel, '十五');

      final g = lunarFor(DateTime(2025, 10, 6))!;
      expect([g.month, g.day], [8, 15]);
    });

    test('端午对得上（五月初五）', () {
      final f = lunarFor(DateTime(2026, 6, 19))!;
      expect([f.month, f.day], [5, 5]);
      expect(f.dayLabel, '初五');
    });

    test('闰月标注正确', () {
      // 2025 年闰六月：2025-07-25 是闰六月初一
      final f = lunarFor(DateTime(2025, 7, 25))!;
      expect(f.month, 6);
      expect(f.isLeapMonth, isTrue);
      expect(f.shortLabel, '闰六月');
      // 2025-08-22 闰六月廿九；2025-08-23 是七月初一（闰六月为小月）
      expect(lunarFor(DateTime(2025, 8, 22))!.day, 29);
      final next = lunarFor(DateTime(2025, 8, 23))!;
      expect([next.month, next.day, next.isLeapMonth], [7, 1, false]);
    });

    test('除夕与春节衔接', () {
      // 2026 春节是 2 月 17 日，前一天 2 月 16 日属于上一个农历年：
      // 2025 年腊月是小月，除夕是腊月廿九。
      final e = lunarFor(DateTime(2026, 2, 16))!;
      expect(e.year, 2025);
      expect(e.month, 12);
      expect(e.day, 29);
      expect(e.monthLabel, '腊月');
    });
  });

  group('二十四节气', () {
    test('2026 年关键节气', () {
      expect(lunarFor(DateTime(2026, 2, 4))!.term, '立春');
      expect(lunarFor(DateTime(2026, 4, 5))!.term, '清明');
      expect(lunarFor(DateTime(2026, 6, 21))!.term, '夏至');
      expect(lunarFor(DateTime(2026, 12, 22))!.term, '冬至');
      // 2026 年小雪：11 月 22 日
      expect(lunarFor(DateTime(2026, 11, 22))!.term, '小雪');
    });

    test('2025 年关键节气', () {
      expect(lunarFor(DateTime(2025, 3, 20))!.term, '春分');
      expect(lunarFor(DateTime(2025, 8, 7))!.term, '立秋');
      expect(lunarFor(DateTime(2025, 11, 7))!.term, '立冬');
    });

    test('每个节气当天一定命中，前后一天不会误报', () {
      var hits = 0;
      for (var y = 2020; y <= 2030; y++) {
        for (var i = 0; i < 24; i++) {
          for (var d = 1; d <= 31; d++) {
            final date = DateTime(y, 1 + i ~/ 2, d);
            if (date.month != 1 + i ~/ 2) continue;
            final term = lunarFor(date)?.term;
            if (term == kSolarTerms[i]) hits++;
          }
        }
      }
      // 11 年 × 24 个节气，全部都要找到
      expect(hits, 11 * 24);
    });
  });

  group('法定节假日', () {
    test('2026 国庆与春节', () {
      expect(holidayFor(DateTime(2026, 10, 1))!.isDayOff, isTrue);
      expect(holidayFor(DateTime(2026, 10, 1))!.badge, '休');
      expect(holidayFor(DateTime(2026, 10, 10))!.isDayOff, isFalse);
      expect(holidayFor(DateTime(2026, 10, 10))!.badge, '班');
      expect(holidayFor(DateTime(2026, 2, 17))!.name, '春节');
      expect(holidayFor(DateTime(2026, 11, 17)), isNull);
    });

    test('月度统计', () {
      final oct = MonthHolidays.of(2026, 10);
      expect(oct.offDays, 7);
      expect(oct.workDays, 1);
      expect(oct.names, ['国庆节']);
      expect(oct.hasExactData, isTrue);

      final sep = MonthHolidays.of(2026, 9);
      expect(sep.names, ['中秋节']);
      expect(sep.workDays, 1);

      final nov = MonthHolidays.of(2026, 11);
      expect(nov.isEmpty, isTrue);
    });

    test('超出内置年份只做粗略标注', () {
      final d = holidayFor(DateTime(2027, 1, 1))!;
      expect(d.isExempt, isTrue);
      expect(d.isDayOff, isTrue);
      expect(holidayFor(DateTime(2027, 3, 3)), isNull);
    });
  });
}
