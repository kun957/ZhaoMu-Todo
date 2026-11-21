import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../data/database.dart';
import 'task_providers.dart';

/// 热力图的数据窗口：最多回看 53 周（含本周）。
///
/// 宽屏最多画 40 列，这里留一整年的数据——把窗口拉宽也不会突然没格子可画。
const int kWorkloadWindowWeeks = 53;

/// 一天的工作量。
///
/// 「工作量」取的是**当天安排了几条任务**（已完成的也算，做过的事同样是当天的负担），
/// 已完成的条数单独留一份，鼠标悬停时能看到「还剩几条」。
class DayWorkload {
  const DayWorkload({
    required this.day,
    required this.total,
    required this.done,
  });

  /// 这一天 00:00。
  final DateTime day;

  /// 当天安排的任务总条数。
  final int total;

  /// 其中已经完成的条数。
  final int done;

  /// 还没做完的条数。
  int get pending => total - done;
}

/// 一段按天聚合出来的工作量（连续自然日，升序）。
class WorkloadWindow {
  WorkloadWindow({required this.start, required List<DayWorkload> days})
      : days = List.unmodifiable(days),
        _byDay = {for (final day in days) day.day: day};

  /// 窗口第一天 00:00（对齐到周一）。
  final DateTime start;

  /// 连续的自然日，长度是 7 的倍数，方便按列切周。
  final List<DayWorkload> days;

  /// 按日期直接查，热力图每格都要用。
  final Map<DateTime, DayWorkload> _byDay;

  /// 窗口里的任务总条数。
  int get total => days.fold<int>(0, (sum, day) => sum + day.total);

  /// 最忙的一天；一条任务都没有时是 null。
  DayWorkload? get busiestDay {
    DayWorkload? busiest;
    for (final day in days) {
      if (day.total == 0) continue;
      if (busiest == null || day.total > busiest.total) busiest = day;
    }
    return busiest;
  }

  /// 窗口里单日最多的条数，用来把条数映射成颜色深浅。
  int get peak => busiestDay?.total ?? 0;

  /// 某天的条数；不在窗口里按 0 处理。
  int countOf(DateTime day) => _byDay[startOfDay(day)]?.total ?? 0;
}

/// 把任务列表按天聚合到 `[start, end)` 这段自然日里。
///
/// 纯函数：不碰数据库、不读系统时间，可以直接单测。
/// 窗口里没有任务的那天也会生成一条 0 记录——热力图要靠它画空格子。
WorkloadWindow aggregateWorkloads(
  DateTime start,
  DateTime end,
  List<Task> tasks,
) {
  final from = startOfDay(start);
  final to = startOfDay(end);
  final totals = <DateTime, int>{};
  final dones = <DateTime, int>{};

  for (final task in tasks) {
    final due = task.dueAt;
    if (due == null) continue;
    final day = startOfDay(due);
    if (day.isBefore(from) || !day.isBefore(to)) continue;
    totals[day] = (totals[day] ?? 0) + 1;
    if (task.done) dones[day] = (dones[day] ?? 0) + 1;
  }

  final days = <DayWorkload>[];
  for (var day = from; day.isBefore(to); day = addDays(day, 1)) {
    days.add(
      DayWorkload(
        day: day,
        total: totals[day] ?? 0,
        done: dones[day] ?? 0,
      ),
    );
  }
  return WorkloadWindow(start: from, days: days);
}

/// 把单日条数映射成热力图的深浅档位 0–4。
///
/// 按窗口里的峰值做相对分档（这个 App 的量级通常是每天 0–8 条，
/// 固定阈值会让大部分格子挤在同一档），峰值只有 1 时给到最深一档，
/// 免得「唯一有安排的一天」看上去跟没安排差不多。
int workloadLevel(int count, int peak) {
  if (count <= 0) return 0;
  final top = peak <= 0 ? 1 : peak;
  final level = 1 + (count / top * 3).round();
  if (level < 1) return 1;
  if (level > 4) return 4;
  return level;
}

/// 首页顶部曲线：选中日期所在的一周。
///
/// 日期条能无限往后翻，这里必须 autoDispose——否则翻过的每一周都会留下一条
/// 常驻的数据库查询，写一次任务要触发几十上百次重查。
final weekWorkloadProvider =
    StreamProvider.autoDispose.family<WorkloadWindow, DateTime>((ref, anchor) {
  final start = startOfWeek(anchor);
  final end = addDays(start, 7);
  return ref
      .watch(taskRepositoryProvider)
      .watchDueBetween(start, end)
      .map((tasks) => aggregateWorkloads(start, end, tasks));
});

/// 热力图：以本周为最后一列，往前推 [kWorkloadWindowWeeks] 周。
final heatmapWorkloadProvider = StreamProvider<WorkloadWindow>((ref) {
  final thisWeek = startOfWeek(ref.watch(todayProvider));
  final start = addDays(thisWeek, -7 * (kWorkloadWindowWeeks - 1));
  final end = addDays(thisWeek, 7);
  return ref
      .watch(taskRepositoryProvider)
      .watchDueBetween(start, end)
      .map((tasks) => aggregateWorkloads(start, end, tasks));
});
