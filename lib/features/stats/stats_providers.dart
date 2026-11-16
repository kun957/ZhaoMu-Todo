import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../data/database.dart';
import '../focus/focus_providers.dart';
import '../tasks/task_providers.dart';

/// 一天的统计：专注了多少分钟、完成了几件事。
class DayStat {
  const DayStat({
    required this.day,
    required this.focusMinutes,
    required this.completed,
  });

  final DateTime day;
  final int focusMinutes;
  final int completed;
}

/// 近 7 天的汇总。
class WeekStats {
  const WeekStats({
    required this.days,
    required this.totalFocusMinutes,
    required this.totalCompleted,
  });

  /// 从早到晚 7 天，恒定 7 项，方便直接画柱子。
  final List<DayStat> days;
  final int totalFocusMinutes;
  final int totalCompleted;

  bool get isEmpty => totalFocusMinutes == 0 && totalCompleted == 0;

  /// 图表里最高的那一根，用来算柱高比例。
  int get peakFocusMinutes => days.fold<int>(
      0, (max, d) => d.focusMinutes > max ? d.focusMinutes : max);
}

/// 近 7 天统计：把专注记录和已完成任务两个流合并成一份按天聚合的数据。
final weekStatsProvider = StreamProvider<WeekStats>((ref) {
  final today = ref.watch(todayProvider);
  final end = addDays(today, 1);
  final start = addDays(end, -7);

  final focusStream = ref.watch(focusRepositoryProvider).watchRange(start, end);
  final taskStream =
      ref.watch(taskRepositoryProvider).watchCompletedBetween(start, end);

  final controller = StreamController<WeekStats>();
  var sessions = <FocusSession>[];
  var tasks = <Task>[];
  var closed = false;

  void emit() {
    if (closed) return;
    controller.add(aggregateWeekStats(start, sessions, tasks));
  }

  final focusSub = focusStream.listen((rows) {
    sessions = rows;
    emit();
  });
  final taskSub = taskStream.listen((rows) {
    tasks = rows;
    emit();
  });

  ref.onDispose(() {
    closed = true;
    focusSub.cancel();
    taskSub.cancel();
    controller.close();
  });

  return controller.stream;
});

/// 把专注记录与已完成任务按天聚合到固定 7 天窗口里。
///
/// 抽成独立函数是为了能直接单测——它不碰数据库，也不读系统时间。
WeekStats aggregateWeekStats(
  DateTime start,
  List<FocusSession> sessions,
  List<Task> tasks,
) {
  final focusByDay = <DateTime, int>{};
  for (final session in sessions) {
    final day = startOfDay(session.startedAt);
    focusByDay[day] = (focusByDay[day] ?? 0) + session.durationSeconds;
  }

  final doneByDay = <DateTime, int>{};
  for (final task in tasks) {
    final completedAt = task.completedAt;
    if (completedAt == null) continue;
    final day = startOfDay(completedAt);
    doneByDay[day] = (doneByDay[day] ?? 0) + 1;
  }

  final days = <DayStat>[];
  var totalMinutes = 0;
  var totalCompleted = 0;
  for (var i = 0; i < 7; i++) {
    final day = addDays(start, i);
    final seconds = focusByDay[day] ?? 0;
    final minutes = (seconds / 60).round();
    final completed = doneByDay[day] ?? 0;
    totalMinutes += minutes;
    totalCompleted += completed;
    days.add(
      DayStat(day: day, focusMinutes: minutes, completed: completed),
    );
  }

  return WeekStats(
    days: days,
    totalFocusMinutes: totalMinutes,
    totalCompleted: totalCompleted,
  );
}
