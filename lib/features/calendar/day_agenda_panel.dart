import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import '../../data/device_calendar_service.dart';
import '../tasks/task_providers.dart';
import '../tasks/widgets/quick_add_sheet.dart';
import '../tasks/widgets/task_tile.dart';
import 'calendar_event_sheet.dart';

/// 选中日期的完整安排：系统日程在上，待办在下。
///
/// 这一块是月视图从「导航图」变成「工作台」的关键：点日期只换这里的内容，
/// 不离开日历页；勾完成、点开编辑、加一条新待办都在原地完成。
class DayAgendaPanel extends ConsumerStatefulWidget {
  const DayAgendaPanel({
    super.key,
    required this.day,
    required this.tasks,
    required this.events,
    this.onOpenDay,
    this.showTitle = true,
    this.footer,
  });

  final DateTime day;
  final List<Task> tasks;
  final List<DeviceEvent> events;

  /// 「进入这一天」：切回首页那天。
  ///
  /// 为 null 时不显示这个入口——它现在是独立的一天页，页面上再放一个
  /// 「进入这一天」只会让人以为点错了地方。
  final VoidCallback? onOpenDay;

  /// 是否显示顶部的日期标题。独立的一天页在页头上已经有日期，这里就不重复。
  final bool showTitle;

  /// 底部固定的本月小结。
  final Widget? footer;

  @override
  ConsumerState<DayAgendaPanel> createState() => _DayAgendaPanelState();
}

class _DayAgendaPanelState extends ConsumerState<DayAgendaPanel> {
  final ScrollController _controller = ScrollController();

  @override
  void didUpdateWidget(DayAgendaPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换了一天就把议程拉回顶部，否则会停在「昨天」的位置上，
    // 看起来像少了半截内容
    if (!isSameDay(oldWidget.day, widget.day) && _controller.hasClients) {
      _controller.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _addTask() async {
    await showQuickAddSheet(
      context,
      dueAt: startOfDay(widget.day),
      hint: '${widget.day.month}月${widget.day.day}日要做什么',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = widget.tasks.length + widget.events.length;
    final pending = widget.tasks.where((t) => !t.done).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 2),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.showTitle) ...[
                      Text(
                        headerDateLabel(widget.day),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // 今天不再额外贴一个「今天」小标签：页头已经有今天胶囊，
                        // 这里再用一次同样的字，既是重复也容易让读屏和测试分不清。
                        // 用主色标出日期本身就够了。
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color:
                              isSameDay(widget.day, ref.watch(todayProvider))
                                  ? scheme.primary
                                  : scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      total == 0
                          ? '没有安排'
                          : '共 $total 条${pending > 0 ? ' · 待完成 $pending' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '在这一天添加待办',
                onPressed: _addTask,
                icon: const Icon(Icons.add_task_outlined, size: 20),
                visualDensity: VisualDensity.compact,
                style: IconButton.styleFrom(
                  foregroundColor: scheme.onSurfaceVariant,
                  minimumSize: const Size(34, 34),
                  padding: EdgeInsets.zero,
                ),
              ),
              if (widget.onOpenDay != null)
                TextButton(
                  onPressed: widget.onOpenDay,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '进入这一天',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 15, color: scheme.primary),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            controller: _controller,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
            children: [
              // 待办在前、系统日程在后：这是待办 App，先回答「今天要做什么」，
              // 会议是背景信息。日程多的一天，把事件排前面会把任务全挤到屏外。
              if (widget.tasks.isNotEmpty) ...[
                _SectionLabel(text: '待办 · ${widget.tasks.length} 条'),
                for (final task in widget.tasks)
                  TaskTile(
                    task: task,
                    // 仓库在点的这一刻才取：构建期读它会白白把数据库打开，
                    // 日历页只看数据源（两个 provider）就够了。
                    onToggle: () =>
                        ref.read(taskRepositoryProvider).toggle(task),
                    onTap: () => openTaskEditor(context, task),
                  ),
              ],
              if (widget.events.isNotEmpty) ...[
                _SectionLabel(text: '系统日历 · ${widget.events.length} 条'),
                for (final event in widget.events)
                  _AgendaEventTile(event: event, day: widget.day),
              ],
              if (total == 0) _EmptyDay(onAdd: _addTask),
            ],
          ),
        ),
        if (widget.footer != null) widget.footer!,
      ],
    );
  }
}

/// 这一天什么都没有：给一句说明 + 一个能直接开始的入口。
///
/// 空态不只是一句「暂无日程」——日历页的空白天恰恰是最该落任务的地方。
class _EmptyDay extends StatelessWidget {
  const _EmptyDay({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      height: 150,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.event_note_outlined,
            size: 30,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
          ),
          const SizedBox(height: 8),
          Text(
            '这一天没有安排',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 16),
            label: const Text('添加待办'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          ),
        ],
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
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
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

/// 议程里的一条系统日程：左侧时间列 + 标题 + 所属日历。
///
/// 时间列宽 46dp 固定，标题才能对齐；「续」表示这是跨天日程的延续那一天。
class _AgendaEventTile extends StatelessWidget {
  const _AgendaEventTile({required this.event, required this.day});

  final DeviceEvent event;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isContinuation = !isSameDay(event.start, day);
    final time = event.allDay
        ? '全天'
        : isContinuation
            ? '续'
            : '${event.start.hour.toString().padLeft(2, '0')}:'
                '${event.start.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(kRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showDeviceEventDetail(context, event),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(kRadius),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            child: Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text(
                    time,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.tertiary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        event.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                      if (event.calendarName != null ||
                          event.location != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (event.calendarName != null)
                              event.calendarName!,
                            if (event.location != null) event.location!,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant
                                .withValues(alpha: 0.75),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 17,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
