import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/day.dart';
import '../../../core/theme.dart';
import '../task_providers.dart';
import '../workload_providers.dart';

/// 工作量热力图：GitHub 贡献图那种「颜色深浅」的日历。
///
/// 一列一周、一行一天，颜色越深说明当天安排得越多。和日历网格相比，
/// 它不占标题、不画农历，一屏就能扫完半年，也更适合看「忙闲的节奏」。
///
/// 面板高度是算出来的常量（[heightFor]），首页的展开动画直接按这个高度插值，
/// 不需要先测量再动画。文字统一不跟随系统字号放大——这是图表刻度，
/// 放大反而会挤破格子，具体信息靠悬停提示和点选补充。
class WorkloadHeatmapPanel extends ConsumerWidget {
  const WorkloadHeatmapPanel({
    super.key,
    required this.compact,
    required this.onSelectDay,
  });

  /// 矮窗口（横屏、小窗）下把格子收紧一档。
  final bool compact;

  /// 点某格：把选中日期改成那天，由外层负责收起面板。
  final ValueChanged<DateTime> onSelectDay;

  static const double _gap = 2;
  static const double _axisWidth = 16;

  /// 上边留给日期条一点呼吸，下边留给那条小横杠。
  static const double _marginTop = 8;
  static const double _marginBottom = 10;
  static const int _maxWeeks = kWorkloadWindowWeeks;

  /// 面板占用的总高度（含上下外边距），首页拿它做展开动画的终点。
  static double heightFor({required bool compact}) =>
      _contentHeight(compact: compact) + _marginTop + _marginBottom;

  static double _cellFor(bool compact) => compact ? 10 : 12;

  static double _gridHeightFor(bool compact) =>
      _cellFor(compact) * 7 + _gap * 6;

  /// 标题行 15 + 月份行 9 + 图例 9 + 上下内边距 22 + 三处间距 18 = 73，留 3dp 余量。
  static const double _chromeHeight = 76;

  static double _contentHeight({required bool compact}) =>
      _chromeHeight + _gridHeightFor(compact);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cell = _cellFor(compact);

    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final window = ref.watch(heatmapWorkloadProvider).valueOrNull;

    // 图表刻度不跟随系统字号放大，否则格子会被文字撑破
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1,
      child: Container(
        height: _contentHeight(compact: compact),
        margin: const EdgeInsets.only(top: _marginTop, bottom: _marginBottom),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(kRadius + 4),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final gridWidth =
                math.max(0.0, constraints.maxWidth - _axisWidth - _gap);
            final fitting = ((gridWidth + _gap) / (cell + _gap)).floor();
            // 列数跟着宽度走：窄屏少画几周也不溢出，宽屏最多画 40 周
            final weeks = fitting.clamp(1, _maxWeeks).toInt();

            final blank = _blankDays(today, weeks);
            final source = window?.days ?? blank;
            final totalWeeks = source.length ~/ 7;
            // 默认显示到本周；如果选中的日期在更早的周（日期条滑过去半年那种），
            // 就把窗口挪回去，保证选中的那天始终在图上。
            var lastWeek = totalWeeks - 1;
            if (window != null) {
              final selectedWeek = (startOfWeek(selected)
                          .difference(startOfWeek(source.first.day))
                          .inDays /
                      7)
                  .round();
              if (selectedWeek >= 0 && selectedWeek < lastWeek) {
                lastWeek = math.min(
                  lastWeek,
                  math.max(selectedWeek + 3, weeks - 1),
                );
              }
            }
            final firstWeek = math.max(0, lastWeek - weeks + 1);
            final shown = source.sublist(firstWeek * 7, (lastWeek + 1) * 7);
            final columns = <List<DayWorkload>>[
              for (var w = 0; w < shown.length ~/ 7; w++)
                shown.sublist(w * 7, w * 7 + 7),
            ];

            final total = shown.fold<int>(0, (sum, day) => sum + day.total);
            final peak = shown.fold<int>(
              0,
              (max, day) => day.total > max ? day.total : max,
            );
            final known = window != null;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _titleRow(
                  theme: theme,
                  scheme: scheme,
                  status: known ? '近 ${columns.length} 周 · 共 $total 条' : '读取中…',
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 9,
                  child: Row(
                    children: [
                      const SizedBox(width: _axisWidth + _gap),
                      Expanded(
                        child: _monthLabels(
                          theme: theme,
                          scheme: scheme,
                          columns: columns,
                          cell: cell,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: _axisWidth,
                      height: _gridHeightFor(compact),
                      child: _weekdayAxis(theme: theme, scheme: scheme),
                    ),
                    const SizedBox(width: _gap),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final column in columns)
                            Padding(
                              padding: const EdgeInsets.only(right: _gap),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (var i = 0; i < column.length; i++)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        bottom:
                                            i == column.length - 1 ? 0 : _gap,
                                      ),
                                      child: _cell(
                                        context: context,
                                        window: window,
                                        workload: column[i],
                                        peak: peak,
                                        cell: cell,
                                        isSelected: known &&
                                            isSameDay(column[i].day, selected),
                                        isToday: known &&
                                            isSameDay(column[i].day, today),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                _legend(theme: theme, scheme: scheme),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 还在读库时先铺一屏空格子，避免展开瞬间面板高度跳一下。
  List<DayWorkload> _blankDays(DateTime today, int weeks) {
    final start = addDays(startOfWeek(today), -7 * (weeks - 1));
    return [
      for (var i = 0; i < weeks * 7; i++)
        DayWorkload(day: addDays(start, i), total: 0, done: 0),
    ];
  }

  Widget _titleRow({
    required ThemeData theme,
    required ColorScheme scheme,
    required String status,
  }) {
    return Row(
      children: [
        Icon(Icons.grid_view_rounded, size: 13, color: scheme.primary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '工作量热力图',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              fontSize: 12,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            status,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10,
              height: 1.2,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  /// 月份刻度：只在月份切换的那一列打一个「n月」。
  Widget _monthLabels({
    required ThemeData theme,
    required ColorScheme scheme,
    required List<List<DayWorkload>> columns,
    required double cell,
  }) {
    final style = theme.textTheme.labelSmall?.copyWith(
      fontSize: 9,
      height: 1,
      color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final labels = <Widget>[];
        var lastMonth = -1;
        var lastX = double.negativeInfinity;
        for (var w = 0; w < columns.length; w++) {
          final first = columns[w].first.day;
          if (first.month == lastMonth) continue;
          lastMonth = first.month;
          final x = w * (cell + _gap);
          // 离右边界太近就不画了，免得被裁成半个字
          if (x + 26 > constraints.maxWidth) continue;
          // 两个刻度至少隔 3 列，窄屏上不会叠在一起
          if (x - lastX < (cell + _gap) * 3) continue;
          lastX = x;
          labels.add(
            Positioned(
                left: x, top: 0, child: Text('${first.month}月', style: style)),
          );
        }
        return Stack(clipBehavior: Clip.hardEdge, children: labels);
      },
    );
  }

  /// 左侧星期刻度：一 / 三 / 五 / 日，和 GitHub 一样隔行标。
  Widget _weekdayAxis({
    required ThemeData theme,
    required ColorScheme scheme,
  }) {
    final style = theme.textTheme.labelSmall?.copyWith(
      fontSize: 8.5,
      height: 1,
      color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
    );
    return Column(
      children: [
        for (var i = 0; i < 7; i++)
          SizedBox(
            height: _cellFor(compact) + (i == 6 ? 0 : _gap),
            child: Align(
              alignment: Alignment.centerLeft,
              child: i.isEven
                  ? Text(kWeekdayShort[i], style: style)
                  : const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }

  Widget _cell({
    required BuildContext context,
    required WorkloadWindow? window,
    required DayWorkload workload,
    required int peak,
    required double cell,
    required bool isSelected,
    required bool isToday,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final known = window != null;
    final level = known ? workloadLevel(workload.total, peak) : 0;
    final color = Color.lerp(
      scheme.surfaceContainerHighest.withValues(alpha: 0.75),
      scheme.primary,
      _levelTint[level],
    )!;
    final radius = cell <= 10 ? 2.5 : 3.0;

    return Tooltip(
      message: known ? _cellLabel(workload) : '读取中',
      waitDuration: const Duration(milliseconds: 350),
      child: GestureDetector(
        key: ValueKey<DateTime>(workload.day),
        onTap: known ? () => onSelectDay(workload.day) : null,
        child: Container(
          width: cell,
          height: cell,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(radius),
            border: isSelected
                ? Border.all(
                    color: scheme.onSurface.withValues(alpha: 0.72),
                    width: 1.4,
                  )
                : isToday
                    ? Border.all(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                        width: 1,
                      )
                    : null,
          ),
        ),
      ),
    );
  }

  static const List<double> _levelTint = [0, 0.28, 0.46, 0.66, 0.86];

  String _cellLabel(DayWorkload workload) {
    final date = '${workload.day.month}月${workload.day.day}日';
    if (workload.total == 0) return '$date · 空闲';
    if (workload.done == 0) return '$date · ${workload.total} 条';
    return '$date · ${workload.total} 条（已完成 ${workload.done}）';
  }

  Widget _legend({
    required ThemeData theme,
    required ColorScheme scheme,
  }) {
    final style = theme.textTheme.labelSmall?.copyWith(
      fontSize: 9,
      height: 1,
      color: scheme.onSurfaceVariant,
    );
    const swatch = 9.0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Text('少', style: style),
        const SizedBox(width: 4),
        for (var level = 0; level <= 4; level++)
          Padding(
            padding: EdgeInsets.only(right: level == 4 ? 0 : 2),
            child: Container(
              width: swatch,
              height: swatch,
              decoration: BoxDecoration(
                color: Color.lerp(
                  scheme.surfaceContainerHighest.withValues(alpha: 0.75),
                  scheme.primary,
                  _levelTint[level],
                ),
                borderRadius: BorderRadius.circular(2.5),
              ),
            ),
          ),
        const SizedBox(width: 4),
        Text('多', style: style),
      ],
    );
  }
}
