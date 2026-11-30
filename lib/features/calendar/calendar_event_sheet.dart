import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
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

/// 弹出某一天的完整安排：被折叠的待办 + 系统日程全列出来。
///
/// 月视图格子里最多显示 3 条标题和 1 条日程，剩下的折成「+N」，
/// 点「+N」之前没有反应，用户没法知道被折叠的到底是什么。
///
/// 返回被点开的那条日程（没有则为 null），调用方据此再弹详情——
/// 两层 modal 叠在一起不如关掉再开一层。
Future<DeviceEvent?> showDayAgenda(
  BuildContext context, {
  required DateTime day,
  required List<Task> tasks,
  required List<DeviceEvent> events,
}) {
  return showModalBottomSheet<DeviceEvent>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _DayAgendaSheet(
      day: day,
      tasks: tasks,
      events: events,
    ),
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

/// 某一天的全部安排。
class _DayAgendaSheet extends StatelessWidget {
  const _DayAgendaSheet({
    required this.day,
    required this.tasks,
    required this.events,
  });

  final DateTime day;
  final List<Task> tasks;
  final List<DeviceEvent> events;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = tasks.length + events.length;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        // 一天排满时也不会把弹层顶到屏幕外：最多占七成高，内容自己滚
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text(
                      headerDateLabel(day),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    '共 $total 条',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 12),
                children: [
                  if (events.isNotEmpty) ...[
                    _SectionLabel(text: '系统日历 · ${events.length} 条'),
                    for (final event in events)
                      _AgendaEventTile(event: event, day: day),
                  ],
                  if (tasks.isNotEmpty) ...[
                    _SectionLabel(text: '待办 · ${tasks.length} 条'),
                    for (final task in tasks) _AgendaTaskTile(task: task),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// 议程里的一条日程，点一下返回给调用方去弹详情。
class _AgendaEventTile extends StatelessWidget {
  const _AgendaEventTile({required this.event, required this.day});

  final DeviceEvent event;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // 跨天日程在延续的那一天不重复显示开始时间，标「续」更准确
    final isContinuation = !isSameDay(event.start, day);
    final time = event.allDay
        ? '全天'
        : isContinuation
            ? '续'
            : _hm(event.start);

    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: SizedBox(
        width: 42,
        child: Text(
          time,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.tertiary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      title: Text(
        event.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium,
      ),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: () => Navigator.of(context).pop(event),
    );
  }
}

/// 议程里的一条待办；这里只读展示，改状态回列表里点。
class _AgendaTaskTile extends StatelessWidget {
  const _AgendaTaskTile({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Icon(
        task.done ? Icons.check_circle : Icons.radio_button_unchecked,
        size: 18,
        color: task.done ? scheme.outline : scheme.primary,
      ),
      title: Text(
        task.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: task.done
              ? scheme.onSurfaceVariant.withValues(alpha: 0.7)
              : scheme.onSurface,
          decoration: task.done ? TextDecoration.lineThrough : null,
        ),
      ),
    );
  }
}
