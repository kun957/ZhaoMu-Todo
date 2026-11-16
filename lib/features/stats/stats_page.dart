import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../tasks/task_providers.dart';
import 'stats_providers.dart';

/// 统计页：近 7 天的专注时长柱状图 + 完成情况。
///
/// 数据全部来自本地库（专注记录表 + 任务的 completedAt），不联网。
class StatsPage extends ConsumerWidget {
  const StatsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final async = ref.watch(weekStatsProvider);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: [
                Text(
                  '统计',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '近 7 天 · 专注与完成情况',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                ...switch (async) {
                  AsyncData(:final value) => _content(context, value, today),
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
    );
  }

  List<Widget> _content(
    BuildContext context,
    WeekStats stats,
    DateTime today,
  ) {
    final theme = Theme.of(context);
    final average = stats.days.isEmpty
        ? 0
        : (stats.totalFocusMinutes / stats.days.length).round();

    if (stats.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 48),
          child: Column(
            children: [
              Icon(
                Icons.bar_chart,
                size: 56,
                color: theme.colorScheme.outlineVariant,
              ),
              const SizedBox(height: 12),
              Text('还没有数据', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                '跑几个番茄、勾掉几件事，这里就会有曲线了',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ];
    }

    return [
      _SummaryCard(
        focusMinutes: stats.totalFocusMinutes,
        completed: stats.totalCompleted,
        averageMinutes: average,
      ),
      const SizedBox(height: 16),
      _ChartCard(stats: stats, today: today),
      const SizedBox(height: 16),
      Text(
        '柱高 = 当天专注分钟数，柱下小字 = 当天完成的任务数',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ];
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.focusMinutes,
    required this.completed,
    required this.averageMinutes,
  });

  final int focusMinutes;
  final int completed;
  final int averageMinutes;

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
                value: '$focusMinutes',
                unit: '分钟',
                label: '专注总时长',
              ),
            ),
            _Divider(color: theme.colorScheme.outlineVariant),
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
                value: '$averageMinutes',
                unit: '分钟',
                label: '日均专注',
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
    final peak = stats.peakFocusMinutes == 0 ? 1 : stats.peakFocusMinutes;

    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
        child: SizedBox(
          height: 210,
          child: Row(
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
    final ratio = (stat.focusMinutes / peak).clamp(0.0, 1.0);
    // 0 分钟也留一条细底，让「这天没专注」看得出来
    final barHeight = stat.focusMinutes == 0 ? 4.0 : 10 + ratio * 110;

    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Text(
          stat.focusMinutes > 0 ? '${stat.focusMinutes}' : '',
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 9,
            color: scheme.onSurfaceVariant,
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
        const SizedBox(height: 2),
        Text(
          stat.completed > 0 ? '✓${stat.completed}' : '',
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 9,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
