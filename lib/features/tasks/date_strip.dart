import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import 'task_providers.dart';

/// 顶部日期条：一周 7 天，左右箭头翻周，点哪天就选哪天。
///
/// 只改 [selectedDateProvider]，页面自然跟着换，不需要额外的页面状态。
class DateStrip extends ConsumerWidget {
  const DateStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final days = weekOf(selected);

    void select(DateTime day) {
      ref.read(selectedDateProvider.notifier).state = startOfDay(day);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Row(
        children: [
          _ArrowButton(
            icon: Icons.chevron_left,
            tooltip: '上一周',
            onPressed: () => select(addDays(selected, -7)),
          ),
          for (final day in days)
            Expanded(
              child: _DayCell(
                day: day,
                isToday: isSameDay(day, today),
                isSelected: isSameDay(day, selected),
                onTap: () => select(day),
              ),
            ),
          _ArrowButton(
            icon: Icons.chevron_right,
            tooltip: '下一周',
            onPressed: () => select(addDays(selected, 7)),
          ),
        ],
      ),
    );
  }
}

class _ArrowButton extends StatelessWidget {
  const _ArrowButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      visualDensity: VisualDensity.compact,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.isToday,
    required this.isSelected,
    required this.onTap,
  });

  final DateTime day;
  final bool isToday;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final Color circleColor;
    final Color textColor;
    if (isSelected) {
      circleColor = scheme.primary;
      textColor = scheme.onPrimary;
    } else if (isToday) {
      circleColor = scheme.primaryContainer;
      textColor = scheme.onPrimaryContainer;
    } else {
      circleColor = Colors.transparent;
      textColor = scheme.onSurface;
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              kWeekdayShort[day.weekday - 1],
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: circleColor,
              ),
              child: Text(
                '${day.day}',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: textColor,
                  fontWeight:
                      isSelected || isToday ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isToday ? scheme.primary : Colors.transparent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
