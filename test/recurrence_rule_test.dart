import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/recurrence_rule.dart';

void main() {
  // 2026-11-16 是周一
  final monday = DateTime(2026, 11, 16);

  group('重复规则解析', () {
    test('空字符串表示不重复', () {
      final rule = RecurrenceRule.parse('');
      expect(rule.type, RecurrenceType.none);
      expect(rule.isRepeating, isFalse);
      expect(rule.encode(), '');
    });

    test('编码与解析可以互逆', () {
      for (final raw in ['daily', 'weekdays', 'weekly:1,3,5', 'monthly:15']) {
        expect(RecurrenceRule.parse(raw).encode(), raw);
      }
    });

    test('脏数据退化成不重复', () {
      expect(RecurrenceRule.parse('something-else').type, RecurrenceType.none);
      expect(RecurrenceRule.parse(null).type, RecurrenceType.none);
      expect(RecurrenceRule.parse('weekly:9,0').type, RecurrenceType.weekly);
      expect(RecurrenceRule.parse('weekly:9,0').weekdays, isEmpty);
    });

    test('标签可读', () {
      expect(RecurrenceRule.parse('weekdays').label, '工作日');
      expect(RecurrenceRule.parse('weekly:1,3').label, '每周一、三');
      expect(RecurrenceRule.parse('monthly:15').label, '每月 15 日');
    });
  });

  group('下次日期', () {
    test('每天 +1 天，跨月正确', () {
      final rule = RecurrenceRule.parse('daily');
      expect(rule.nextFrom(monday), DateTime(2026, 11, 17));
      expect(
        rule.nextFrom(DateTime(2026, 11, 30)),
        DateTime(2026, 12, 1),
      );
    });

    test('工作日跳到周一', () {
      final rule = RecurrenceRule.parse('weekdays');
      final friday = DateTime(2026, 11, 20);
      expect(rule.nextFrom(friday), DateTime(2026, 11, 23));
    });

    test('每周一三五按顺序推进', () {
      final rule = RecurrenceRule.parse('weekly:1,3,5');
      // 周一 → 周三
      expect(rule.nextFrom(monday), DateTime(2026, 11, 18));
      // 周三 → 周五
      expect(rule.nextFrom(DateTime(2026, 11, 18)), DateTime(2026, 11, 20));
      // 周五 → 下周一
      expect(rule.nextFrom(DateTime(2026, 11, 20)), DateTime(2026, 11, 23));
    });

    test('每周（未指定星期）按当前星期几 +7 天', () {
      final rule = RecurrenceRule.parse('weekly');
      expect(rule.nextFrom(monday), DateTime(2026, 11, 23));
    });

    test('每月 31 号在小月取月末', () {
      final rule = RecurrenceRule.parse('monthly:31');
      // 11 月只有 30 天
      expect(
        rule.nextFrom(DateTime(2026, 11, 30)),
        DateTime(2026, 12, 31),
      );
    });

    test('不重复返回 null', () {
      expect(RecurrenceRule.none.nextFrom(monday), isNull);
    });
  });
}
