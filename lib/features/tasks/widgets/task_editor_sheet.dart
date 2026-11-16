import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/day.dart';
import '../../../core/recurrence_rule.dart';
import '../../../data/database.dart';
import '../task_providers.dart';

/// 任务编辑面板：底部弹层与对话框共用同一套内容。
class TaskEditorPanel extends ConsumerStatefulWidget {
  const TaskEditorPanel({super.key, required this.task});

  final Task task;

  @override
  ConsumerState<TaskEditorPanel> createState() => _TaskEditorPanelState();
}

class _TaskEditorPanelState extends ConsumerState<TaskEditorPanel> {
  late final TextEditingController _title =
      TextEditingController(text: widget.task.title);
  late final TextEditingController _notes =
      TextEditingController(text: widget.task.notes);
  late DateTime? _dueAt = widget.task.dueAt;
  late int _priority = widget.task.priority;
  late String _recurrence = widget.task.recurrence;
  bool _saving = false;

  /// 重复规则的候选值：每周/每月跟着当前日期走，不另开选择器。
  static List<({String label, String value})> _recurrenceOptions(
    DateTime base,
  ) =>
      [
        (label: '不重复', value: ''),
        (label: '每天', value: 'daily'),
        (label: '工作日', value: 'weekdays'),
        (label: '每周', value: 'weekly:${base.weekday}'),
        (label: '每月', value: 'monthly:${base.day}'),
      ];

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return;
    setState(() => _saving = true);
    await ref.read(taskRepositoryProvider).updateDetails(
          widget.task,
          title: _title.text,
          notes: _notes.text,
          dueAt: _dueAt,
          priority: _priority,
          recurrence: _recurrence,
        );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    await ref.read(taskRepositoryProvider).softDelete(widget.task.id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _pickDate() async {
    final today = ref.read(todayProvider);
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueAt ?? today,
      firstDate: addDays(today, -365),
      lastDate: addDays(today, 3650),
      helpText: '选择日期',
    );
    if (picked == null) return;
    setState(() => _dueAt = startOfDay(picked));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final tomorrow = addDays(today, 1);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _title,
            autofocus: true,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(hintText: '要做什么？'),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(hintText: '备注（可选）'),
          ),
          const SizedBox(height: 18),
          Text('日期', style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('今天'),
                selected: _dueAt != null && isSameDay(_dueAt!, today),
                onSelected: (_) => setState(() => _dueAt = today),
              ),
              ChoiceChip(
                label: const Text('明天'),
                selected: _dueAt != null && isSameDay(_dueAt!, tomorrow),
                onSelected: (_) => setState(() => _dueAt = tomorrow),
              ),
              ChoiceChip(
                label: const Text('收集箱'),
                selected: _dueAt == null,
                onSelected: (_) => setState(() => _dueAt = null),
              ),
              ActionChip(
                avatar: const Icon(Icons.calendar_month, size: 16),
                label: Text(
                  _dueAt == null ? '选择日期' : dueLabel(_dueAt, today),
                ),
                onPressed: _pickDate,
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Text('重复', style: theme.textTheme.labelMedium),
              const SizedBox(width: 8),
              if (RecurrenceRule.parse(_recurrence).isRepeating)
                Text(
                  RecurrenceRule.parse(_recurrence).label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in _recurrenceOptions(_dueAt ?? today))
                ChoiceChip(
                  label: Text(option.label),
                  selected: RecurrenceRule.parse(_recurrence).type ==
                      RecurrenceRule.parse(option.value).type,
                  onSelected: (_) =>
                      setState(() => _recurrence = option.value),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Text('优先级', style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final (level, name) in const [(0, '低'), (1, '中'), (2, '高')])
                ChoiceChip(
                  label: Text(name),
                  selected: _priority == level,
                  onSelected: (_) => setState(() => _priority = level),
                ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              TextButton.icon(
                onPressed: _delete,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('删除'),
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
              ),
              const Spacer(),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: const Text('保存'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
