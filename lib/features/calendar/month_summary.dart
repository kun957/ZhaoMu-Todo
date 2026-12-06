import 'package:material_ui/material_ui.dart';

import '../../core/holidays.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';

/// 本月概览的统计数据。
///
/// 从 `calendar_page.dart` 搬出来单独放：收起成一行时只用到其中三个字段，
/// 展开时才铺开全部；数据本身不该跟着版式变。
class MonthStats {
  const MonthStats({
    required this.activeDays,
    required this.busiestDay,
    required this.busiestCount,
    required this.eventCount,
    required this.eventDays,
    required this.remainingAfterToday,
    required this.upcomingDay,
    required this.holidays,
  });

  /// 本月有安排的天数
  final int activeDays;

  /// 最忙的一天（本月内），没有安排时为 null
  final DateTime? busiestDay;
  final int busiestCount;

  /// 本月系统日历日程条数与覆盖天数
  final int eventCount;
  final int eventDays;

  /// 今天之后还剩多少条未完成任务
  final int remainingAfterToday;

  /// 今天之后最近有安排的一天
  final DateTime? upcomingDay;

  /// 本月法定节假日：放假天数、调休上班天数、节日名单
  final MonthHolidays holidays;

  bool get isEmpty => activeDays == 0 && eventCount == 0;

  factory MonthStats.from({
    required DateTime month,
    required DateTime today,
    required Map<DateTime, List<Task>> byDay,
    required Map<DateTime, List<DeviceEvent>> eventsByDay,
  }) {
    bool inMonth(DateTime d) => d.year == month.year && d.month == month.month;

    var activeDays = 0;
    DateTime? busiestDay;
    var busiestCount = 0;
    var remainingAfterToday = 0;
    DateTime? upcomingDay;
    for (final entry in byDay.entries) {
      final day = entry.key;
      if (!inMonth(day)) continue;
      final list = entry.value;
      if (list.isEmpty) continue;
      activeDays++;
      if (list.length > busiestCount) {
        busiestCount = list.length;
        busiestDay = day;
      }
      final pending = list.where((t) => !t.done).length;
      if (day.isAfter(today) && pending > 0) {
        remainingAfterToday += pending;
        if (upcomingDay == null || day.isBefore(upcomingDay)) {
          upcomingDay = day;
        }
      }
    }

    // 日历日程：只统计本月。跨天日程在两天各有一份，
    // 按 id 去重，否则一条两天的事件会被算成两条
    final eventIds = <String>{};
    final eventDaySet = <DateTime>{};
    for (final entry in eventsByDay.entries) {
      if (!inMonth(entry.key)) continue;
      if (entry.value.isEmpty) continue;
      eventIds.addAll(entry.value.map((event) => event.id));
      eventDaySet.add(entry.key);
    }

    return MonthStats(
      activeDays: activeDays,
      busiestDay: busiestDay,
      busiestCount: busiestCount,
      eventCount: eventIds.length,
      eventDays: eventDaySet.length,
      remainingAfterToday: remainingAfterToday,
      upcomingDay: upcomingDay,
      holidays: MonthHolidays.of(month.year, month.month),
    );
  }
}

/// 本月概览：平时收成议程底部的一条小结，点开才铺成 8 个小块。
///
/// 以前它是一张常驻 96dp 的大卡，占掉的正好是当天议程最需要的空间；
/// 而 8 个小块里有 5 个是不可点的陈述句，日常规划时没人会读第二遍。
/// 现在改成「一行 + 可点开」：空间还给了议程，需要复盘的人点一下就有全量。
class MonthSummaryStrip extends StatefulWidget {
  const MonthSummaryStrip({
    super.key,
    required this.stats,
    this.onSelectDay,
    this.onOpenAllTasks,
  });

  final MonthStats stats;

  /// 点「最忙的一天」「下一个有安排」直接选中那天。
  final ValueChanged<DateTime>? onSelectDay;

  /// 点「今天之后待完成」打开全部待办。
  final VoidCallback? onOpenAllTasks;

  @override
  State<MonthSummaryStrip> createState() => _MonthSummaryStripState();
}

class _MonthSummaryStripState extends State<MonthSummaryStrip> {
  bool _expanded = false;

  String get _oneLine {
    final stats = widget.stats;
    if (stats.isEmpty) return '本月还没有安排';
    final parts = <String>['有安排 ${stats.activeDays} 天'];
    if (stats.busiestDay != null) {
      parts.add('最忙 ${stats.busiestDay!.month}/${stats.busiestDay!.day}'
          '（${stats.busiestCount} 条）');
    }
    parts.add(stats.remainingAfterToday == 0
        ? '之后已清空'
        : '之后待完成 ${stats.remainingAfterToday} 条');
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(kRadius),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
                child: Row(
                  children: [
                    Icon(Icons.insights_outlined, size: 14, color: scheme.primary),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        _oneLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded) ...[
              Divider(
                height: 1,
                thickness: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.25),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: _SummaryTiles(
                  stats: widget.stats,
                  onSelectDay: widget.onSelectDay,
                  onOpenAllTasks: widget.onOpenAllTasks,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 展开后的 8 个小块：能点的一律做成可点的。
class _SummaryTiles extends StatelessWidget {
  const _SummaryTiles({
    required this.stats,
    this.onSelectDay,
    this.onOpenAllTasks,
  });

  final MonthStats stats;
  final ValueChanged<DateTime>? onSelectDay;
  final VoidCallback? onOpenAllTasks;

  @override
  Widget build(BuildContext context) {
    final items = <({
      IconData icon,
      String label,
      String value,
      VoidCallback? onTap,
    })>[
      (
        icon: Icons.event_available_outlined,
        label: '有安排的天数',
        value: '${stats.activeDays} 天',
        onTap: null,
      ),
      (
        icon: Icons.celebration_outlined,
        label: '放假天数',
        value: stats.holidays.offDays == 0 ? '无' : '${stats.holidays.offDays} 天',
        onTap: null,
      ),
      if (stats.holidays.workDays > 0)
        (
          icon: Icons.work_outline,
          label: '调休上班',
          value: '${stats.holidays.workDays} 天',
          onTap: null,
        ),
      if (stats.holidays.names.isNotEmpty)
        (
          icon: Icons.celebration_outlined,
          label: '节日',
          // 节日名已经在格子里标过了，这里只列名字，不重复「放假天数」
          value: stats.holidays.names.join('、'),
          onTap: null,
        ),
      if (stats.busiestDay != null)
        (
          icon: Icons.local_fire_department_outlined,
          label: '最忙的一天',
          value: '${stats.busiestDay!.month}/${stats.busiestDay!.day}'
              ' · ${stats.busiestCount} 条',
          onTap: onSelectDay == null
              ? null
              : () => onSelectDay!(stats.busiestDay!),
        ),
      if (stats.eventCount > 0)
        (
          icon: Icons.calendar_month_outlined,
          label: '系统日程',
          value: '${stats.eventCount} 条 · ${stats.eventDays} 天',
          onTap: null,
        ),
      (
        icon: Icons.schedule_outlined,
        label: '今天之后待完成',
        value:
            stats.remainingAfterToday == 0 ? '已清空' : '${stats.remainingAfterToday} 条',
        onTap: onOpenAllTasks,
      ),
      if (stats.upcomingDay != null)
        (
          icon: Icons.arrow_forward_outlined,
          label: '下一个有安排',
          value: '${stats.upcomingDay!.month}/${stats.upcomingDay!.day}',
          onTap: onSelectDay == null
              ? null
              : () => onSelectDay!(stats.upcomingDay!),
        ),
    ];

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in items)
          _SummaryTile(
            icon: item.icon,
            label: item.label,
            value: item.value,
            onTap: item.onTap,
          ),
      ],
    );
  }
}

/// 概览里的一小块：图标 + 名称 + 数值；有 [onTap] 时整块可点。
class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: onTap == null ? scheme.onSurface : scheme.primary,
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 2),
            Icon(Icons.chevron_right, size: 13, color: scheme.primary),
          ],
        ],
      ),
    );
    if (onTap == null) return chip;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: chip,
      ),
    );
  }
}
