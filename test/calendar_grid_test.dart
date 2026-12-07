import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/day.dart';

void main() {
  group('周与月网格', () {
    test('startOfWeek 对齐到周一', () {
      // 2026-11-16 是周一，2026-11-22 是周日
      expect(startOfWeek(DateTime(2026, 11, 16)), DateTime(2026, 11, 16));
      expect(startOfWeek(DateTime(2026, 11, 22)), DateTime(2026, 11, 16));
      expect(
        startOfWeek(DateTime(2026, 11, 19, 23, 30)),
        DateTime(2026, 11, 16),
      );
    });

    test('weekOf 返回周一到周日 7 天', () {
      final week = weekOf(DateTime(2026, 11, 18));
      expect(week.length, 7);
      expect(week.first, DateTime(2026, 11, 16));
      expect(week.last, DateTime(2026, 11, 22));
    });

    test('monthGrid 固定 42 格，首尾补齐相邻月', () {
      final grid = monthGrid(DateTime(2026, 11));
      expect(grid.length, 42);
      // 11/1 是周日，网格从它所在周的周一（10/26）开始
      expect(grid.first, DateTime(2026, 10, 26));
      expect(grid[6], DateTime(2026, 11, 1));
      expect(grid.last, DateTime(2026, 12, 6));
    });

    test('monthWeekCount 只算这个月真正需要的行数', () {
      // 12 月 1 日是周二：前面补 1 格，31 天，5 行就够
      expect(monthWeekCount(DateTime(2026, 12)), 5);
      // 11 月 1 日是周日：前面补 6 格，30 天，需要 6 行
      expect(monthWeekCount(DateTime(2026, 11)), 6);
      // 2021 年 2 月 1 日是周一且只有 28 天：只要 4 行
      expect(monthWeekCount(DateTime(2021, 2)), 4);
    });

    test('addMonths 处理跨年，startOfMonth 取 1 号', () {
      expect(addMonths(DateTime(2026, 12, 1), 1), DateTime(2027, 1, 1));
      expect(addMonths(DateTime(2026, 1, 1), -1), DateTime(2025, 12, 1));
      expect(startOfMonth(DateTime(2026, 11, 20)), DateTime(2026, 11, 1));
    });

    test('monthTitle 带年份', () {
      expect(monthTitle(DateTime(2026, 11, 1)), '2026年11月');
    });
  });
}
