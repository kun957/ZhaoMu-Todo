import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/stats/stats_providers.dart';

/// 构造一条专注记录，只需要用到开始时与时长。
FocusSession sessionAt(DateTime startedAt, int minutes) => FocusSession(
      id: 'f-${startedAt.millisecondsSinceEpoch}',
      startedAt: startedAt,
      endedAt: startedAt.add(Duration(minutes: minutes)),
      durationSeconds: minutes * 60,
      completed: true,
      deleted: false,
      updatedAt: startedAt,
    );

/// 构造一条已完成任务，只需要 completedAt。
Task doneTaskAt(DateTime completedAt) => Task(
      id: 't-${completedAt.millisecondsSinceEpoch}',
      title: 'done',
      notes: '',
      priority: 1,
      done: true,
      deleted: false,
      sortOrder: 0,
      createdAt: completedAt,
      updatedAt: completedAt,
      completedAt: completedAt,
      recurrence: '',
    );

void main() {
  // 7 天窗口：11/10 ～ 11/16
  final start = DateTime(2026, 11, 10);

  group('近 7 天聚合', () {
    test('空数据时 7 天全为 0', () {
      final stats = aggregateWeekStats(start, const [], const []);
      expect(stats.days.length, 7);
      expect(stats.isEmpty, isTrue);
      expect(stats.totalFocusMinutes, 0);
      expect(stats.totalCompleted, 0);
      expect(stats.peakFocusMinutes, 0);
      expect(stats.days.first.day, start);
      expect(stats.days.last.day, DateTime(2026, 11, 16));
    });

    test('同一天多条专注会累加', () {
      final stats = aggregateWeekStats(
        start,
        [
          sessionAt(DateTime(2026, 11, 12, 9), 25),
          sessionAt(DateTime(2026, 11, 12, 14), 25),
        ],
        const [],
      );
      final day = stats.days.firstWhere((d) => d.day.day == 12);
      expect(day.focusMinutes, 50);
      expect(stats.totalFocusMinutes, 50);
      expect(stats.peakFocusMinutes, 50);
    });

    test('完成任务按 completedAt 归到对应那天', () {
      final stats = aggregateWeekStats(
        start,
        const [],
        [
          doneTaskAt(DateTime(2026, 11, 11, 10)),
          doneTaskAt(DateTime(2026, 11, 11, 18)),
          doneTaskAt(DateTime(2026, 11, 15, 8)),
        ],
      );
      final d11 = stats.days.firstWhere((d) => d.day.day == 11);
      final d15 = stats.days.firstWhere((d) => d.day.day == 15);
      expect(d11.completed, 2);
      expect(d15.completed, 1);
      expect(stats.totalCompleted, 3);
      expect(stats.isEmpty, isFalse);
    });

    test('窗口外的记录不计入', () {
      final stats = aggregateWeekStats(
        start,
        [
          sessionAt(DateTime(2026, 11, 9, 23), 25), // 前一天
          sessionAt(DateTime(2026, 11, 17, 1), 25), // 后一天
        ],
        const [],
      );
      expect(stats.totalFocusMinutes, 0);
    });

    test('峰值取最大的那天', () {
      final stats = aggregateWeekStats(
        start,
        [
          sessionAt(DateTime(2026, 11, 10, 9), 10),
          sessionAt(DateTime(2026, 11, 14, 9), 75),
          sessionAt(DateTime(2026, 11, 16, 9), 25),
        ],
        const [],
      );
      expect(stats.peakFocusMinutes, 75);
    });
  });
}
