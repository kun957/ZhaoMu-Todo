import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../data/database.dart';
import '../tasks/task_providers.dart';

/// 一天的统计：完成了几件事。
class DayStat {
  const DayStat({
    required this.day,
    required this.completed,
  });

  final DateTime day;
  final int completed;
}

/// 一周（周一到周日）的完成汇总。
///
/// 统计页只看「勾掉了多少待办」，不掺专注时长——两者的数据来自
/// 不同的表，混在一张图里既不好比较，也没有实际意义。
class WeekStats {
  const WeekStats({
    required this.days,
    required this.totalCompleted,
    required this.elapsedDays,
  });

  /// 从周一到周日 7 天，恒定 7 项，方便直接画柱子。
  final List<DayStat> days;
  final int totalCompleted;

  /// 这一周里已经过去的天数（1～7）。
  ///
  /// 本周还没过完，未来的日子不该拉低日均；已经过完的周就是 7。
  final int elapsedDays;

  bool get isEmpty => totalCompleted == 0;

  /// 图表里最高的那一根，用来算柱高比例。
  int get peakCompleted => days.fold<int>(
      0, (max, d) => d.completed > max ? d.completed : max);

  /// 7 天里有多少天至少完成了一件。
  int get activeDays => days.where((d) => d.completed > 0).length;

  /// 日均完成数：按已经过去的天数算，没完成的日子也算进分母。
  double get averageCompleted =>
      elapsedDays <= 0 ? 0 : totalCompleted / elapsedDays;
}

/// 统计页当前看的是第几周：0 是本周，-1 是上一周，依次往前。
///
/// 存偏移量而不是具体日期，跨零点时「本周」会自动跟着滚动，
/// 停在历史周时也不会被今天的日期变化带跑。
final statsWeekOffsetProvider = StateProvider<int>((ref) => 0);

/// 当前查看的那一周的周一（00:00）。
final statsWeekStartProvider = Provider<DateTime>((ref) {
  final today = ref.watch(todayProvider);
  final offset = ref.watch(statsWeekOffsetProvider);
  return addDays(startOfWeek(today), offset * 7);
});

/// 当前查看那一周的完成统计：只监听已完成任务，按 completedAt 归到每天。
final weekStatsProvider = StreamProvider<WeekStats>((ref) {
  final today = ref.watch(todayProvider);
  final start = ref.watch(statsWeekStartProvider);
  final isCurrentWeek = isSameDay(start, startOfWeek(today));

  // 本周只算到今天：还没到的日子既没有记录，也不该摊薄日均。
  final elapsedDays = isCurrentWeek ? daysBetween(start, today) + 1 : 7;
  final end = isCurrentWeek ? addDays(today, 1) : addDays(start, 7);

  return ref
      .watch(taskRepositoryProvider)
      .watchCompletedBetween(start, end)
      .map((tasks) =>
          aggregateWeekStats(start, tasks, elapsedDays: elapsedDays));
});

/// 把已完成任务按天聚合到一整周里。
///
/// 抽成独立函数是为了能直接单测——它不碰数据库，也不读系统时间。
WeekStats aggregateWeekStats(
  DateTime start,
  List<Task> tasks, {
  int elapsedDays = 7,
}) {
  final doneByDay = <DateTime, int>{};
  for (final task in tasks) {
    final completedAt = task.completedAt;
    if (completedAt == null) continue;
    final day = startOfDay(completedAt);
    doneByDay[day] = (doneByDay[day] ?? 0) + 1;
  }

  final days = <DayStat>[];
  var totalCompleted = 0;
  for (var i = 0; i < 7; i++) {
    final day = addDays(start, i);
    final completed = doneByDay[day] ?? 0;
    totalCompleted += completed;
    days.add(DayStat(day: day, completed: completed));
  }

  return WeekStats(
    days: days,
    totalCompleted: totalCompleted,
    elapsedDays: _clampElapsed(elapsedDays),
  );
}

int _clampElapsed(int value) {
  if (value < 1) return 1;
  if (value > 7) return 7;
  return value;
}
