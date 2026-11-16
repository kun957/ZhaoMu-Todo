import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/day.dart';

void main() {
  group('自然日工具', () {
    test('startOfDay 抹掉时分秒', () {
      final value = DateTime(2026, 11, 16, 23, 59, 59, 999);
      expect(startOfDay(value), DateTime(2026, 11, 16));
    });

    test('addDays 跨月与跨年', () {
      expect(addDays(DateTime(2026, 1, 31), 1), DateTime(2026, 2, 1));
      expect(addDays(DateTime(2026, 12, 31), 1), DateTime(2027, 1, 1));
      expect(addDays(DateTime(2026, 3, 1), -1), DateTime(2026, 2, 28));
    });

    test('isSameDay 忽略时间', () {
      expect(
        isSameDay(DateTime(2026, 11, 16, 0, 1), DateTime(2026, 11, 16, 23, 59)),
        isTrue,
      );
      expect(
        isSameDay(DateTime(2026, 11, 16), DateTime(2026, 11, 17)),
        isFalse,
      );
    });

    test('dueLabel 输出人话标签', () {
      final today = DateTime(2026, 11, 16);
      expect(dueLabel(null, today), '收集箱');
      expect(dueLabel(today, today), '今天');
      expect(dueLabel(addDays(today, 1), today), '明天');
      expect(dueLabel(addDays(today, -1), today), '昨天');
      expect(dueLabel(addDays(today, -3), today), contains('逾期'));
      expect(dueLabel(addDays(today, 5), today), '11月21日');
    });

    test('headerDateLabel 带星期', () {
      expect(headerDateLabel(DateTime(2026, 11, 16)), '11月16日 周一');
    });
  });
}
