import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/day.dart';
import '../../../core/recurrence_rule.dart';
import '../../../data/database.dart';
import '../../../data/note_attachments.dart';
import '../task_note_page.dart';
import '../task_providers.dart';
import 'delete_feedback.dart';

/// 任务编辑 / 新建面板：底部弹层与对话框共用同一套内容。
///
/// [task] 为 null 时是「新建」模式：各字段从默认值开始，底部是「取消 / 添加」；
/// 传了 [task] 就是编辑已有任务，底部是「删除 / 保存」。
///
/// 两种模式打开时都不自动聚焦标题：面板弹出来就顶起输入法会挡住下面的
/// 日期、重复、优先级，用户点了输入框才弹。
class TaskEditorPanel extends ConsumerStatefulWidget {
  const TaskEditorPanel({
    super.key,
    this.task,
    this.initialDueAt,
    this.titleHint = '要做什么？',
  });

  /// 要编辑的任务；null 表示新建。
  final Task? task;

  /// 新建时新任务默认落在哪一天；null 表示收件箱。
  final DateTime? initialDueAt;

  /// 标题输入框的占位文案。
  final String titleHint;

  @override
  ConsumerState<TaskEditorPanel> createState() => _TaskEditorPanelState();
}

class _TaskEditorPanelState extends ConsumerState<TaskEditorPanel> {
  late final Task? _task = widget.task;
  late final TextEditingController _title =
      TextEditingController(text: _task?.title ?? '');
  late final TextEditingController _notes =
      TextEditingController(text: _task?.notes ?? '');
  final FocusNode _titleFocus = FocusNode();
  late DateTime? _dueAt = _task?.dueAt ?? widget.initialDueAt;
  late int _priority = _task?.priority ?? 1;
  late String _recurrence = _task?.recurrence ?? '';
  bool _saving = false;

  bool get _creating => _task == null;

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
    _titleFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (await _persist()) {
      if (!mounted) return;
      Navigator.of(context).pop();
    }
  }

  /// 把面板里的改动写进数据库，但**不关闭**面板。
  ///
  /// 拆出来是给「进笔记页」用的：进之前得先把标题、日期这些落库，
  /// 否则用户在笔记页里看到的是旧标题，返回后改动还悬在输入框里。
  /// 标题为空时返回 false（跟保存按钮灰掉的条件保持一致）。
  Future<bool> _persist() async {
    final text = _title.text.trim();
    if (text.isEmpty || _saving) return false;
    setState(() => _saving = true);
    final repo = ref.read(taskRepositoryProvider);
    final task = _task;
    try {
      if (task == null) {
        await repo.create(
          title: text,
          notes: _notes.text,
          dueAt: _dueAt,
          priority: _priority,
          recurrence: _recurrence,
        );
      } else {
        await repo.updateDetails(
          task,
          title: text,
          notes: _notes.text,
          dueAt: _dueAt,
          priority: _priority,
          recurrence: _recurrence,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    return true;
  }

  /// 进笔记页。先把面板里的改动落库，再 push。
  Future<void> _openNote() async {
    final task = _task;
    if (task == null) return;
    await _persist();
    if (!mounted) return;

    // 优先用实时流里的内容：用户可能刚在笔记页里存过（比如从别处返回），
    // 手里的 task 是打开面板那一刻的快照，可能已经旧了。
    final live = ref.read(taskByIdProvider(task.id)).valueOrNull ?? task;
    final title = _title.text.trim();

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaskNotePage(
          taskId: task.id,
          initialTitle: title.isEmpty ? task.title : title,
          initialMarkdown: live.noteMarkdown ?? '',
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final task = _task;
    if (task == null) return;
    final repository = ref.read(taskRepositoryProvider);
    // 先拿到 messenger：面板 pop 之后 context 就不可用了，
    // 但根 ScaffoldMessenger 还在，提示条照样能弹在列表页上。
    final messenger = ScaffoldMessenger.of(context);
    await repository.softDelete(task.id);
    if (!mounted) return;
    Navigator.of(context).pop();
    showMovedToTrashSnackBar(messenger, repository, task);
  }

  Future<void> _pickDate() async {
    // 日期选择器是居中对话框，键盘还挂着会把可点区域压得很小。
    _titleFocus.unfocus();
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
    final recurrence = RecurrenceRule.parse(_recurrence);

    // 笔记内容和这条任务的实时状态：存完笔记退回来，这里的摘要就是新的。
    final task = _task;
    final liveTask = task == null
        ? null
        : ref.watch(taskByIdProvider(task.id)).valueOrNull;
    final noteMarkdown =
        (liveTask?.noteMarkdown ?? task?.noteMarkdown ?? '').trim();
    final noteImageCount =
        NoteAttachments.referencedFiles(noteMarkdown).length;
    final noteTodoCount =
        RegExp(r'^\s*- \[ \]', multiLine: true).allMatches(noteMarkdown).length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _title,
            focusNode: _titleFocus,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(hintText: widget.titleHint),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          // 备注：永远是纯文本，两到五行，不解析任何语法。
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(hintText: '备注（可选）'),
          ),
          // 笔记是另一份东西，只在这里给个入口。新建时不显示：
          // 任务还没 id，进去写完再点「取消」就落空了。
          if (task != null) ...[
            const SizedBox(height: 4),
            _NoteEntry(
              hasNote: noteMarkdown.isNotEmpty,
              imageCount: noteImageCount,
              todoCount: noteTodoCount,
              onTap: _openNote,
            ),
          ],
          const SizedBox(height: 14),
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
              if (recurrence.isRepeating)
                Text(
                  recurrence.label,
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
                  selected: recurrence.type ==
                      RecurrenceRule.parse(option.value).type,
                  onSelected: (_) => setState(() => _recurrence = option.value),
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
              if (_creating)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                )
              else
                TextButton.icon(
                  onPressed: _delete,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('删除'),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                ),
              const Spacer(),
              ListenableBuilder(
                listenable: _title,
                builder: (context, _) {
                  // 标题空着没什么可存的，按钮直接灰掉，省得点了没反应。
                  final canSave = !_saving && _title.text.trim().isNotEmpty;
                  return FilledButton(
                    onPressed: canSave ? _save : null,
                    child: Text(_creating ? '添加' : '保存'),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 弹层里的「笔记」入口。
///
/// 和上面的备注框是并列的两样东西：备注随时能改，笔记要点进来写。
/// 没有笔记时是一行小按钮；有笔记时换成一条浅底的行，带上图片/待勾的数量。
class _NoteEntry extends StatelessWidget {
  const _NoteEntry({
    required this.hasNote,
    required this.imageCount,
    required this.todoCount,
    required this.onTap,
  });

  final bool hasNote;
  final int imageCount;
  final int todoCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (!hasNote) {
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: onTap,
          icon: const Icon(Icons.edit_note, size: 18),
          label: const Text('写笔记', style: TextStyle(fontSize: 12.5)),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(0, 30),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      );
    }

    final parts = <String>[
      if (imageCount > 0) '$imageCount 张图',
      if (todoCount > 0) '$todoCount 个待勾',
    ];
    final summary = parts.isEmpty ? '已写笔记' : parts.join(' · ');

    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
          child: Row(
            children: [
              Icon(
                Icons.description_outlined,
                size: 16,
                color: scheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                '笔记',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  summary,
                  style: theme.textTheme.labelSmall?.copyWith(fontSize: 11),
                ),
              ),
              Icon(
                Icons.chevron_right,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
