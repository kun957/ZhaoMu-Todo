// 工作量聚合的纯函数测试：按天汇总、窗口边界、热力档位。
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/day.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/workload_providers.dart';

Task makeTask(
  String id, {
  DateTime? dueAt,
  bool done = false,
  bool deleted = false,
}) {
  return Task(
    id: id,
    title: '任务 $id',
    notes: '',
    dueAt: dueAt,
    priority: 1,
    done: done,
    deleted: deleted,
    sortOrder: 0,
    createdAt: DateTime(2026, 11, 1),
    updatedAt: DateTime(2026, 11, 1),
    completedAt: done ? DateTime(2026, 11, 16, 9) : null,
    recurrence: '',
  );
}

void main() {
  // 2026-11-16 是周一。
  final monday = DateTime(2026, 11, 16);

  test('按天汇总条数，并区分已完成', () {
    final window = aggregateWorkloads(monday, addDays(monday, 7), [
      makeTask('a', dueAt: DateTime(2026, 11, 16, 8)),
      makeTask('b', dueAt: DateTime(2026, 11, 16, 23, 59)),
      makeTask('c', dueAt: DateTime(2026, 11, 18), done: true),
      makeTask('d', dueAt: null),
      makeTask('e', dueAt: DateTime(2026, 11, 10)),
    ]);

    expect(window.days.length, 7, reason: '一周恒定 7 天，缺的那天也要占位');
    expect(window.countOf(DateTime(2026, 11, 16)), 2);
    expect(window.countOf(DateTime(2026, 11, 18)), 1);
    expect(window.countOf(DateTime(2026, 11, 19)), 0);
    expect(window.total, 3);

    final wednesday = window.days[2];
    expect(wednesday.total, 1);
    expect(wednesday.done, 1);
    expect(wednesday.pending, 0);
  });

  test('窗口是左闭右开：前一天和后一天都不算', () {
    final window = aggregateWorkloads(monday, addDays(monday, 7), [
      makeTask('before', dueAt: DateTime(2026, 11, 15)),
      makeTask('first', dueAt: DateTime(2026, 11, 16)),
      makeTask('last', dueAt: DateTime(2026, 11, 22)),
      makeTask('after', dueAt: DateTime(2026, 11, 23)),
    ]);

    expect(window.countOf(DateTime(2026, 11, 15)), 0);
    expect(window.countOf(DateTime(2026, 11, 16)), 1);
    expect(window.countOf(DateTime(2026, 11, 22)), 1);
    expect(window.countOf(DateTime(2026, 11, 23)), 0);
    expect(window.total, 2);
  });

  test('最忙的一天与峰值', () {
    final empty = aggregateWorkloads(monday, addDays(monday, 7), []);
    expect(empty.peak, 0);
    expect(empty.busiestDay, isNull, reason: '一条都没有时不该有「最忙」');

    final window = aggregateWorkloads(monday, addDays(monday, 7), [
      makeTask('a', dueAt: DateTime(2026, 11, 17)),
      makeTask('b', dueAt: DateTime(2026, 11, 20)),
      makeTask('c', dueAt: DateTime(2026, 11, 20)),
      makeTask('d', dueAt: DateTime(2026, 11, 20), done: true),
    ]);

    expect(window.peak, 3);
    expect(window.busiestDay?.day, DateTime(2026, 11, 20));
    expect(window.busiestDay?.done, 1);
  });

  test('热力档位：0 条最浅，峰值最深，条数越多越深', () {
    expect(workloadLevel(0, 0), 0);
    expect(workloadLevel(0, 6), 0);
    expect(workloadLevel(1, 1), 4, reason: '唯一有安排的一天要看得见');
    expect(workloadLevel(6, 6), 4);
    expect(workloadLevel(1, 6), inInclusiveRange(1, 4));

    var previous = 0;
    for (var count = 0; count <= 12; count++) {
      final level = workloadLevel(count, 12);
      expect(level, inInclusiveRange(0, 4));
      expect(level, greaterThanOrEqualTo(previous), reason: '档位不能倒退');
      previous = level;
    }
    expect(workloadLevel(12, 12), 4);
  });
}
