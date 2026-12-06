import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/theme.dart';
import '../../data/device_calendar_service.dart';

/// 单条系统日程详情的时间文案。
///
/// 三种形态分开写，别用一段拼装逻辑糊在一起：
/// 全天单日、全天跨日、按点钟的日程（含跨夜）。
String eventTimeLabel(DeviceEvent event) {
  final start = event.start;
  if (event.allDay) {
    final days = event.coveringDays;
    if (days.length <= 1) return '${headerDateLabel(start)} · 全天';
    return '${headerDateLabel(days.first)} – '
        '${headerDateLabel(days.last)} · 全天';
  }
  final end = event.end;
  if (end == null) return '${headerDateLabel(start)} ${_hm(start)}';
  if (isSameDay(start, end)) {
    return '${headerDateLabel(start)} ${_hm(start)} – ${_hm(end)}';
  }
  return '${headerDateLabel(start)} ${_hm(start)} → '
      '${headerDateLabel(end)} ${_hm(end)}';
}

String _hm(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}';

/// 弹出单条系统日程的详情。
Future<void> showDeviceEventDetail(BuildContext context, DeviceEvent event) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _EventDetailSheet(event: event),
  );
}

class _EventDetailSheet extends StatelessWidget {
  const _EventDetailSheet({required this.event});

  final DeviceEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              event.title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 14),
            _InfoLine(
              icon: event.allDay
                  ? Icons.event_available_outlined
                  : Icons.schedule_outlined,
              text: eventTimeLabel(event),
            ),
            if (event.calendarName != null)
              _InfoLine(
                icon: Icons.calendar_month_outlined,
                text: event.calendarName!,
                label: '日历',
              ),
            if (event.location != null)
              _InfoLine(
                icon: Icons.place_outlined,
                text: event.location!,
                label: '地点',
              ),
            if (event.notes != null) ...[
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(kRadius),
                ),
                child: Text(
                  event.notes!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
            if (event.spansDays) ...[
              const SizedBox(height: 12),
              Text(
                '跨天日程，月视图里每一天都会显示',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 13,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '来自系统日历，只读；在日历 App 里修改',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 详情里的一行信息：图标 + 可选小标题 + 正文。
class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text, this.label});

  final IconData icon;
  final String text;

  /// 前置的小标题，例如「日历」「地点」。
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final prefix = label == null ? '' : '$label · ';
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 16, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              '$prefix$text',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurface,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
