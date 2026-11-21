import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../tasks/task_providers.dart';
import 'stats_providers.dart';

/// 统计页：按周查看完成了多少待办，可以往前翻到更早的周。
///
/// 数据只来自本地任务表的 completedAt，和专注记录无关；专注页有自己的
/// 今日统计，这里不重复出现。
class StatsPage extends ConsumerWidget {
  const StatsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final weekStart = ref.watch(statsWeekStartProvider);
    final async = ref.watch(weekStatsProvider);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: GestureDetector(
              // 手机上左右滑一下也能翻周；纵向滚动仍然交给 ListView。
              onHorizontalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity > 120) _shiftWeek(ref, -1);
                if (velocity < -120) _shiftWeek(ref, 1);
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                children: [
                  Text(
                    '统计',
                    style: theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '按周看 · 完成情况',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const _WeekSwitcher(),
                  const SizedBox(height: 12),
                  ...switch (async) {
                    AsyncData(:final value) =>
                      _content(context, value, today, weekStart),
                    AsyncError(:final error) => [
                        Text('数据读取失败：$error'),
                      ],
                    _ => const [
                        Padding(
                          padding: EdgeInsets.only(top: 60),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      ],
                  },
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    WeekStats stats,
    DateTime today,
    DateTime weekStart,
  ) {
    final theme = Theme.of(context);
    final isCurrentWeek = isSameDay(weekStart, startOfWeek(today));

    return [
      _SummaryCard(
        completed: stats.totalCompleted,
        average: stats.averageCompleted,
        activeDays: stats.activeDays,
      ),
      const SizedBox(height: 16),
      _ChartCard(stats: stats, today: today),
      if (!stats.isEmpty) ...[
        const SizedBox(height: 16),
        Text(
          isCurrentWeek
              ? '柱高 = 当天完成的任务数 · 日均只算到今天'
              : '柱高 = 当天完成的任务数 · 日均按整周 7 天算',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ];
  }
}

/// 翻到前 / 后几周。
///
/// 只往过去翻：未来的周还没有「完成」可言，翻过去只有一片空柱。
/// 本周（offset 0）时「下一周」按钮直接禁用。
void _shiftWeek(WidgetRef ref, int delta) {
  final current = ref.read(statsWeekOffsetProvider);
  final next = current + delta;
  if (next > 0) return;
  ref.read(statsWeekOffsetProvider.notifier).state = next;
}

/// 周区间的标题，例如「11月17日 – 11月23日」。
///
/// 跨年时两头都带上年份，免得「12月28日 – 1月3日」看不出是哪一年。
String weekRangeLabel(DateTime weekStart) {
  final sunday = addDays(weekStart, 6);
  if (weekStart.year == sunday.year) {
    return '${weekStart.month}月${weekStart.day}日 – '
        '${sunday.month}月${sunday.day}日';
  }
  return '${weekStart.year}年${weekStart.month}月${weekStart.day}日 – '
      '${sunday.year}年${sunday.month}月${sunday.day}日';
}

/// 区间下面那行小字：本周 / 上一周 / N 周前。
String relativeWeekLabel(int offset) {
  if (offset == 0) return '本周';
  if (offset == -1) return '上一周';
  return '${-offset} 周前';
}

/// 周切换条：左右箭头 + 区间标题 + 相对位置，另有「回到本周」。
class _WeekSwitcher extends ConsumerWidget {
  const _WeekSwitcher();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final offset = ref.watch(statsWeekOffsetProvider);
    final weekStart = ref.watch(statsWeekStartProvider);
    final isCurrentWeek = offset == 0;

    return Column(
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => _shiftWeek(ref, -1),
              tooltip: '上一周',
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Column(
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      weekRangeLabel(weekStart),
                      maxLines: 1,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    relativeWeekLabel(offset),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isCurrentWeek
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                      fontWeight:
                          isCurrentWeek ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: isCurrentWeek ? null : () => _shiftWeek(ref, 1),
              tooltip: '下一周',
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        // 固定高度，翻页时下面的卡片不会上下跳
        SizedBox(
          height: 40,
          child: isCurrentWeek
              ? null
              : TextButton.icon(
                  onPressed: () =>
                      ref.read(statsWeekOffsetProvider.notifier).state = 0,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.today, size: 16),
                  label: const Text('回到本周'),
                ),
        ),
      ],
    );
  }
}

/// 日均数字：整数就不带小数点，免得「2.0 个」看着别扭。
String _formatAverage(double value) {
  final rounded = value.roundToDouble();
  if ((value - rounded).abs() < 0.05) return rounded.toInt().toString();
  return value.toStringAsFixed(1);
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.completed,
    required this.average,
    required this.activeDays,
  });

  final int completed;
  final double average;
  final int activeDays;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Row(
          children: [
            Expanded(
              child: _Metric(
                value: '$completed',
                unit: '个',
                label: '完成任务',
              ),
            ),
            _Divider(color: theme.colorScheme.outlineVariant),
            Expanded(
              child: _Metric(
                value: _formatAverage(average),
                unit: '个',
                label: '日均完成',
              ),
            ),
            _Divider(color: theme.colorScheme.outlineVariant),
            Expanded(
              child: _Metric(
                value: '$activeDays',
                unit: '天',
                label: '有完成的天数',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(width: 1, height: 36, color: color);
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.value,
    required this.unit,
    required this.label,
  });

  final String value;
  final String unit;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        RichText(
          text: TextSpan(
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
            children: [
              TextSpan(text: value),
              TextSpan(
                text: ' $unit',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.stats, required this.today});

  final WeekStats stats;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final peak = stats.peakCompleted == 0 ? 1 : stats.peakCompleted;

    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
        child: SizedBox(
          height: 210,
          child: stats.isEmpty
              ? const _EmptyChart()
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final stat in stats.days)
                      Expanded(
                        child: _Bar(
                          stat: stat,
                          peak: peak,
                          isToday: isSameDay(stat.day, today),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// 这一周没有任何完成记录时的图表占位。
class _EmptyChart extends StatelessWidget {
  const _EmptyChart();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.bar_chart,
            size: 48,
            color: theme.colorScheme.outlineVariant,
          ),
          const SizedBox(height: 10),
          Text('这一周没有完成记录', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            '左右翻一翻，看看别的周',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.stat,
    required this.peak,
    required this.isToday,
  });

  final DayStat stat;
  final int peak;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ratio = (stat.completed / peak).clamp(0.0, 1.0);
    // 0 也留一条细底，让「这天没完成」看得出来
    final barHeight = stat.completed == 0 ? 4.0 : 10 + ratio * 110;

    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Text(
          stat.completed > 0 ? '${stat.completed}' : '',
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 10,
            color: isToday ? scheme.primary : scheme.onSurfaceVariant,
            fontWeight: isToday ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        const SizedBox(height: 4),
        Container(
          height: barHeight,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: isToday
                ? scheme.primary
                : scheme.primary.withValues(alpha: 0.55),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(6),
              bottom: Radius.circular(2),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          kWeekdayShort[stat.day.weekday - 1],
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 10,
            color: isToday ? scheme.primary : scheme.onSurfaceVariant,
            fontWeight: isToday ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ],
    );
  }
}
