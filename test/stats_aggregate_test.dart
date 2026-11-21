import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/stats/stats_providers.dart';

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

/// 构造一条未完成任务（completedAt 为空）。
Task openTaskAt(DateTime createdAt) => Task(
      id: 'o-${createdAt.millisecondsSinceEpoch}',
      title: 'open',
      notes: '',
      priority: 1,
      done: false,
      deleted: false,
      sortOrder: 0,
      createdAt: createdAt,
      updatedAt: createdAt,
      recurrence: '',
    );

void main() {
  // 一整周：11/10（周一）～ 11/16（周日）
  final start = DateTime(2026, 11, 10);

  group('一周完成统计', () {
    test('空数据时 7 天全为 0', () {
      final stats = aggregateWeekStats(start, const []);
      expect(stats.days.length, 7);
      expect(stats.isEmpty, isTrue);
      expect(stats.totalCompleted, 0);
      expect(stats.peakCompleted, 0);
      expect(stats.activeDays, 0);
      expect(stats.averageCompleted, 0);
      expect(stats.days.first.day, start);
      expect(stats.days.last.day, DateTime(2026, 11, 16));
    });

    test('同一天完成多件会累加', () {
      final stats = aggregateWeekStats(
        start,
        [
          doneTaskAt(DateTime(2026, 11, 12, 9)),
          doneTaskAt(DateTime(2026, 11, 12, 14)),
        ],
      );
      final day = stats.days.firstWhere((d) => d.day.day == 12);
      expect(day.completed, 2);
      expect(stats.totalCompleted, 2);
      expect(stats.peakCompleted, 2);
      expect(stats.activeDays, 1);
    });

    test('按 completedAt 归到对应那天', () {
      final stats = aggregateWeekStats(
        start,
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
      expect(stats.activeDays, 2);
      expect(stats.isEmpty, isFalse);
    });

    test('窗口外的记录不计入', () {
      final stats = aggregateWeekStats(
        start,
        [
          doneTaskAt(DateTime(2026, 11, 9, 23)), // 前一天
          doneTaskAt(DateTime(2026, 11, 17, 1)), // 后一天
        ],
      );
      expect(stats.totalCompleted, 0);
      expect(stats.isEmpty, isTrue);
    });

    test('未完成的任务不算数', () {
      final stats = aggregateWeekStats(
        start,
        [openTaskAt(DateTime(2026, 11, 13, 9))],
      );
      expect(stats.totalCompleted, 0);
      expect(stats.peakCompleted, 0);
    });

    test('峰值取完成最多的那天', () {
      final stats = aggregateWeekStats(
        start,
        [
          doneTaskAt(DateTime(2026, 11, 10, 9)),
          doneTaskAt(DateTime(2026, 11, 14, 9)),
          doneTaskAt(DateTime(2026, 11, 14, 10)),
          doneTaskAt(DateTime(2026, 11, 14, 11)),
          doneTaskAt(DateTime(2026, 11, 14, 12)),
          doneTaskAt(DateTime(2026, 11, 16, 9)),
        ],
      );
      expect(stats.peakCompleted, 4);
      expect(stats.totalCompleted, 6);
      expect(stats.activeDays, 3);
    });

    test('日均按整段 7 天算，含没完成的日子', () {
      final stats = aggregateWeekStats(
        start,
        [
          doneTaskAt(DateTime(2026, 11, 10, 9)),
          doneTaskAt(DateTime(2026, 11, 11, 9)),
          doneTaskAt(DateTime(2026, 11, 12, 9)),
          doneTaskAt(DateTime(2026, 11, 13, 9)),
          doneTaskAt(DateTime(2026, 11, 14, 9)),
          doneTaskAt(DateTime(2026, 11, 15, 9)),
          doneTaskAt(DateTime(2026, 11, 16, 9)),
        ],
      );
      expect(stats.totalCompleted, 7);
      expect(stats.elapsedDays, 7);
      expect(stats.averageCompleted, 1.0);
    });

    test('本周只按已经过去的天数算日均', () {
      // 今天是周三，本周过了 3 天，未来 4 天不该把日均摊薄
      final stats = aggregateWeekStats(
        start,
        [
          doneTaskAt(DateTime(2026, 11, 10, 9)),
          doneTaskAt(DateTime(2026, 11, 11, 9)),
          doneTaskAt(DateTime(2026, 11, 11, 20)),
        ],
        elapsedDays: 3,
      );
      expect(stats.totalCompleted, 3);
      expect(stats.elapsedDays, 3);
      expect(stats.averageCompleted, 1.0);
    });

    test('已过天数会被夹在 1～7 之间', () {
      expect(aggregateWeekStats(start, const [], elapsedDays: 0).elapsedDays, 1);
      expect(aggregateWeekStats(start, const [], elapsedDays: 9).elapsedDays, 7);
    });

    test('周一当天的分母是 1，不是 0', () {
      final stats = aggregateWeekStats(
        start,
        [doneTaskAt(DateTime(2026, 11, 10, 9))],
        elapsedDays: 1,
      );
      expect(stats.averageCompleted, 1.0);
    });
  });
}
