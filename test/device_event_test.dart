import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/device_calendar_service.dart';

/// 造一条日程：[end] 传进来的必须是 service 层归一化之后的值
/// （全天事件的 end 是「最后一天的 00:00」）。
DeviceEvent makeEvent({
  required DateTime start,
  DateTime? end,
  bool allDay = false,
}) =>
    DeviceEvent(
      id: 'e1',
      title: '日程',
      start: start,
      allDay: allDay,
      end: end,
    );

void main() {
  group('DeviceEvent.coveringDays', () {
    test('普通单日日程只占一天', () {
      final event = makeEvent(
        start: DateTime(2026, 11, 17, 9, 30),
        end: DateTime(2026, 11, 17, 10, 30),
      );
      expect(event.coveringDays, [DateTime(2026, 11, 17)]);
      expect(event.spansDays, isFalse);
    });

    test('跨夜日程占两天', () {
      final event = makeEvent(
        start: DateTime(2026, 11, 16, 22),
        end: DateTime(2026, 11, 17, 2),
      );
      expect(
        event.coveringDays,
        [DateTime(2026, 11, 16), DateTime(2026, 11, 17)],
      );
      expect(event.spansDays, isTrue);
    });

    test('结束于 00:00 时不算进次日', () {
      // 22:00 → 00:00 只是「开到半夜」，没有占用第二天
      final event = makeEvent(
        start: DateTime(2026, 11, 16, 22),
        end: DateTime(2026, 11, 17),
      );
      expect(event.coveringDays, [DateTime(2026, 11, 16)]);
    });

    test('全天单日：end 与 start 是同一天零点', () {
      final event = makeEvent(
        start: DateTime(2026, 11, 17),
        end: DateTime(2026, 11, 17),
        allDay: true,
      );
      expect(event.coveringDays, [DateTime(2026, 11, 17)]);
      expect(event.spansDays, isFalse);
    });

    test('全天跨三天', () {
      final event = makeEvent(
        start: DateTime(2026, 11, 17),
        end: DateTime(2026, 11, 19),
        allDay: true,
      );
      expect(
        event.coveringDays,
        [
          DateTime(2026, 11, 17),
          DateTime(2026, 11, 18),
          DateTime(2026, 11, 19),
        ],
      );
      expect(event.lastDay, DateTime(2026, 11, 19));
    });

    test('跨月日程按自然日展开', () {
      final event = makeEvent(
        start: DateTime(2026, 11, 30, 20),
        end: DateTime(2026, 12, 2, 9),
      );
      expect(
        event.coveringDays,
        [
          DateTime(2026, 11, 30),
          DateTime(2026, 12, 1),
          DateTime(2026, 12, 2),
        ],
      );
    });

    test('没有结束时间时按一天算', () {
      final event = makeEvent(start: DateTime(2026, 11, 17, 9));
      expect(event.coveringDays, [DateTime(2026, 11, 17)]);
    });

    test('coversDay 命中覆盖范围，不越界', () {
      final event = makeEvent(
        start: DateTime(2026, 11, 16, 22),
        end: DateTime(2026, 11, 18, 1),
      );
      expect(event.coversDay(DateTime(2026, 11, 16, 8)), isTrue);
      expect(event.coversDay(DateTime(2026, 11, 17)), isTrue);
      expect(event.coversDay(DateTime(2026, 11, 18)), isTrue);
      expect(event.coversDay(DateTime(2026, 11, 19)), isFalse);
    });
  });
}
