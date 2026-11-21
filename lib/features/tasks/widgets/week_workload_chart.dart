import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/day.dart';
import '../task_providers.dart';
import '../workload_providers.dart';

/// 首页顶部的工作量曲线：一周 7 个点，正好落在日期条那 7 列的正上方。
///
/// 画的是「当天安排了几条任务」，峰谷一眼能看出这周哪几天忙。
/// 高度固定、宽度撑满，横向位置和 [DateStrip] 的格子对齐，
/// 所以曲线挂在日期条上沿，而不是单独一张卡片。
class WeekWorkloadChart extends ConsumerWidget {
  const WeekWorkloadChart({super.key});

  /// 曲线区高度（不含上方那行小字）。
  ///
  /// 46 → 34：曲线只是「这周忙不忙」的一眼提示，压扁之后
  /// 日期条就能整体上提，把高度还给待办列表。
  static const double chartHeight = 34;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);

    final weekStart = startOfWeek(selected);
    final window = ref.watch(weekWorkloadProvider(weekStart)).valueOrNull;

    final counts = <int>[
      for (var i = 0; i < 7; i++) window?.countOf(addDays(weekStart, i)) ?? 0,
    ];
    final total = counts.fold<int>(0, (sum, count) => sum + count);
    final isCurrentWeek = isSameDay(weekStart, startOfWeek(today));
    final weekEnd = addDays(weekStart, 6);

    final captionStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '${weekStart.month}/${weekStart.day} – '
                        '${weekEnd.month}/${weekEnd.day}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: captionStyle,
                      ),
                    ),
                    if (isCurrentWeek) ...[
                      const SizedBox(width: 6),
                      Text(
                        '本周',
                        style: captionStyle?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                total == 0 ? '空闲' : '共 $total 条',
                style: captionStyle?.copyWith(
                  color: total == 0 ? scheme.onSurfaceVariant : scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 1),
        SizedBox(
          height: chartHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _WeekCurvePainter(
                    counts: counts,
                    selectedIndex: selected.weekday - 1,
                    todayIndex: isCurrentWeek ? today.weekday - 1 : null,
                    lineColor: scheme.primary,
                    areaTop: scheme.primary.withValues(alpha: 0.18),
                    areaBottom: scheme.primary.withValues(alpha: 0.01),
                    baselineColor:
                        scheme.outlineVariant.withValues(alpha: 0.45),
                    dotFillColor: scheme.surface,
                    highlightColor: scheme.primary,
                    todayColor: scheme.primaryContainer,
                  ),
                ),
              ),
              if (total == 0)
                Center(
                  child: Padding(
                    // 压到底部那条基线上方，别挡住「这周还没有安排」这句
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '这周还没有安排',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 平滑曲线 + 渐变填充 + 每天一个点。
///
/// 横向坐标按日期条的格子中心算：左右各 4dp 外边距、7 等分、取每格中点，
/// 这样每个点都精确落在对应日期的数字上方。
class _WeekCurvePainter extends CustomPainter {
  const _WeekCurvePainter({
    required this.counts,
    required this.selectedIndex,
    required this.todayIndex,
    required this.lineColor,
    required this.areaTop,
    required this.areaBottom,
    required this.baselineColor,
    required this.dotFillColor,
    required this.highlightColor,
    required this.todayColor,
  });

  final List<int> counts;
  final int? selectedIndex;
  final int? todayIndex;
  final Color lineColor;
  final Color areaTop;
  final Color areaBottom;
  final Color baselineColor;
  final Color dotFillColor;
  final Color highlightColor;
  final Color todayColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (counts.isEmpty || size.width <= 0 || size.height <= 0) return;

    const inset = 4.0;
    const verticalPadding = 5.0;
    final cellWidth = (size.width - inset * 2) / counts.length;
    final usableHeight = size.height - verticalPadding;

    // 基线：一周的数据再空，也有一条地平线兜住视觉
    final baseline = Paint()
      ..color = baselineColor
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(inset, size.height - 0.5),
      Offset(size.width - inset, size.height - 0.5),
      baseline,
    );

    final peak = counts.fold<int>(0, (max, count) => count > max ? count : max);
    if (peak == 0) return;

    final points = <Offset>[
      for (var i = 0; i < counts.length; i++)
        Offset(
          inset + cellWidth * (i + 0.5),
          size.height -
              verticalPadding -
              usableHeight * 0.8 * (counts[i] / peak),
        ),
    ];

    final curve = _smoothPath(points);
    final area = Path.from(curve)
      ..lineTo(points.last.dx, size.height - 0.5)
      ..lineTo(points.first.dx, size.height - 0.5)
      ..close();

    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [areaTop, areaBottom],
        ).createShader(Offset.zero & size),
    );

    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = lineColor,
    );

    for (var i = 0; i < points.length; i++) {
      final isSelected = i == selectedIndex;
      final isToday = i == todayIndex;
      final radius = isSelected ? 3.6 : (isToday ? 2.8 : 2.2);
      if (isSelected) {
        // 选中日：实心大点，外面套一圈底色隔开曲线
        canvas.drawCircle(
            points[i], radius + 1.4, Paint()..color = dotFillColor);
        canvas.drawCircle(points[i], radius, Paint()..color = highlightColor);
      } else {
        canvas.drawCircle(
          points[i],
          radius,
          Paint()..color = isToday ? todayColor : dotFillColor,
        );
        canvas.drawCircle(
          points[i],
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = highlightColor,
        );
      }
    }
  }

  /// Catmull-Rom 转三次贝塞尔：过点平滑，不会像折线那样一节一节的。
  Path _smoothPath(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final previous = i == 0 ? points[i] : points[i - 1];
      final current = points[i];
      final next = points[i + 1];
      final after = i + 2 < points.length ? points[i + 2] : next;
      path.cubicTo(
        current.dx + (next.dx - previous.dx) / 6,
        current.dy + (next.dy - previous.dy) / 6,
        next.dx - (after.dx - current.dx) / 6,
        next.dy - (after.dy - current.dy) / 6,
        next.dx,
        next.dy,
      );
    }
    return path;
  }

  @override
  bool shouldRepaint(_WeekCurvePainter oldDelegate) {
    if (oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.todayIndex != todayIndex ||
        oldDelegate.lineColor != lineColor) {
      return true;
    }
    if (oldDelegate.counts.length != counts.length) return true;
    for (var i = 0; i < counts.length; i++) {
      if (oldDelegate.counts[i] != counts[i]) return true;
    }
    return false;
  }
}
