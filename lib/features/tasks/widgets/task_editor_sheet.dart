import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/day.dart';
import '../../../core/notification_service.dart';
import '../../../core/recurrence_rule.dart';
import '../../../core/task_tag.dart';
import '../../../data/database.dart';
import '../../../data/note_attachments.dart';
import '../../../data/task_repository.dart';
import '../task_note_page.dart';
import '../task_providers.dart';
import 'delete_feedback.dart';
import 'reminder_picker.dart';
import 'tag_picker_sheet.dart';

/// 任务编辑 / 新建面板：底部弹层与对话框共用同一套内容。
///
/// [task] 为 null 时是「新建」模式：各字段从默认值开始；传了 [task] 就是
/// 编辑已有任务。
///
/// **不用点保存**：标题、备注、日期、优先级、重复改完之后停顿一下就会自动
/// 落库，面板被下滑、返回键或点遮罩关掉时也会把最后一笔补上。所以底部那个
/// 按钮只是「完成」——关面板，不是唯一的保存入口；写了一堆才发现要退出，
/// 内容也不会丢。
///
/// 新建时第一笔内容落库之后，面板就从「新建」变成在这条任务上继续编辑：
/// 标题被清空，这条自动建出来的任务会被收回去；按「取消」则整条丢弃，
/// 回收站里不留残渣。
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

/// 面板里「待保存」的那份内容。
///
/// 单独抽出来是为了能把它带过 `await`：写库的时候输入框可能已经变了，
/// 甚至这个面板已经被关掉（dispose 之后不能再去读 controller）。
class _Draft {
  const _Draft({
    required this.title,
    required this.notes,
    required this.dueAt,
    required this.remindAt,
    required this.remindMode,
    required this.priority,
    required this.recurrence,
    required this.tag,
  });

  final String title;
  final String notes;
  final DateTime? dueAt;
  final DateTime? remindAt;
  final int remindMode;
  final int priority;
  final String recurrence;
  final String? tag;

  @override
  bool operator ==(Object other) =>
      other is _Draft &&
      other.title == title &&
      other.notes == notes &&
      other.dueAt == dueAt &&
      _sameMinute(other.remindAt, remindAt) &&
      other.remindMode == remindMode &&
      other.priority == priority &&
      other.recurrence == recurrence &&
      other.tag == tag;

  @override
  int get hashCode => Object.hash(
        title,
        notes,
        dueAt,
        remindAt == null ? null : _minuteKey(remindAt!),
        remindMode,
        priority,
        recurrence,
        tag,
      );

  /// 提醒只精确到分钟，秒和毫秒不该让两笔内容被当成不同（会多写一次库）。
  static int _minuteKey(DateTime t) =>
      t.year * 100000000 + t.month * 1000000 + t.day * 10000 + t.hour * 100 + t.minute;

  static bool _sameMinute(DateTime? a, DateTime? b) {
    if (a == null || b == null) return a == b;
    return _minuteKey(a) == _minuteKey(b);
  }
}

class _TaskEditorPanelState extends ConsumerState<TaskEditorPanel> {
  /// 自动保存的防抖窗口：敲字时别每个字符都写一次库。
  static const Duration _autosaveDelay = Duration(milliseconds: 350);

  /// 当前这条任务。新建模式下先是 null，第一笔内容写进去之后变成新任务。
  late Task? _current = widget.task;
  late final TextEditingController _title =
      TextEditingController(text: _current?.title ?? '');
  late final TextEditingController _notes =
      TextEditingController(text: _current?.notes ?? '');
  final FocusNode _titleFocus = FocusNode();
  late DateTime? _dueAt = _current?.dueAt ?? widget.initialDueAt;
  late DateTime? _remindAt = _current?.remindAt;
  late int _remindMode = _current?.remindMode ?? ReminderMode.notification;
  late int _priority = _current?.priority ?? 1;
  late String _recurrence = _current?.recurrence ?? '';
  late String? _tag = normalizeTag(_current?.tag);

  late final TaskRepository _repo;

  Timer? _debounce;

  /// 串行写库队列：防抖到期、点「完成」、面板被关掉都可能发起写入，
  /// 排队执行才不会把同一份内容并发写成两条任务。
  Future<void> _queue = Future<void>.value();

  /// 有还没落库的改动。关面板时据此决定要不要补一笔。
  bool _dirty = false;

  /// 本次打开面板后至少写过一次库（底部「已自动保存」那行小字的依据）。
  bool _written = false;

  /// 面板正在关闭：别再 setState，也别再补写。
  bool _closing = false;

  /// 这条任务是本面板自动建出来的（按「取消」要整条收回）。
  bool _createdHere = false;

  bool get _creating => widget.task == null;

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
  void initState() {
    super.initState();
    // 存一份引用：dispose 时还要靠它补写最后一笔，那时候别再去碰 ref。
    _repo = ref.read(taskRepositoryProvider);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    // 面板被下滑、返回键或点遮罩关掉时，把还没写的那一笔补上。
    // 这里不能等：仓储和数据库都是全局单例，写入不依赖这个 State 还活着，
    // 所以 fire-and-forget 就够了，用户退出后内容照样进库。
    if (_dirty && !_closing) {
      final draft = _draft(); // controller 还活着，先把值取出来
      _dirty = false;
      unawaited(_enqueue(draft));
    }
    _closing = true;
    _title.dispose();
    _notes.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  _Draft _draft() => _Draft(
        title: _title.text,
        notes: _notes.text,
        dueAt: _dueAt,
        remindAt: _remindAt == null
            ? null
            : DateTime(
                _remindAt!.year,
                _remindAt!.month,
                _remindAt!.day,
                _remindAt!.hour,
                _remindAt!.minute,
              ),
        remindMode: _remindMode,
        priority: _priority,
        recurrence: _recurrence,
        tag: _tag,
      );

  /// 用户改了点东西：记账并排一次自动保存。
  void _touch() {
    if (_closing) return;
    _dirty = true;
    if (mounted) setState(() {});
    _debounce?.cancel();
    _debounce = Timer(_autosaveDelay, () {
      _debounce = null;
      unawaited(_enqueue(_draft()));
    });
  }

  /// 把一份内容排进写库队列。
  ///
  /// 返回的 Future 完成时这份内容已经落库，给「完成」和「取消」等待用。
  Future<void> _enqueue(_Draft draft) {
    final next = _queue.then((_) => _apply(draft));
    // 写库失败不该把整条队列卡死；错误由调用方决定怎么处理。
    _queue = next.catchError((Object _) {});
    return next;
  }

  /// 真正写库。只在 [_queue] 里串行执行。
  Future<void> _apply(_Draft draft) async {
    final text = draft.title.trim();
    final current = _current;

    // 标题清空：本轮自动建出来的那条跟着收回，别在列表里留个空壳。
    if (text.isEmpty) {
      if (current != null && _createdHere) {
        _createdHere = false;
        _current = null;
        await _repo.discard(current.id);
        _settle(draft);
      }
      return;
    }

    if (current == null) {
      final created = await _repo.create(
        title: text,
        notes: draft.notes,
        dueAt: draft.dueAt,
        remindAt: draft.remindAt,
        remindMode: draft.remindMode,
        priority: draft.priority,
        recurrence: draft.recurrence,
        tag: draft.tag,
      );
      if (created == null) return;
      _createdHere = true;
      _current = created;
      _settle(draft);
      return;
    }

    final updated = await _repo.updateDetails(
      current,
      title: text,
      notes: draft.notes,
      dueAt: draft.dueAt,
      remindAt: draft.remindAt,
      remindMode: draft.remindMode,
      priority: draft.priority,
      recurrence: draft.recurrence,
      tag: draft.tag,
    );
    // 快照跟上刚写进去的值：下一次判断「优先级/日期变没变」要看最新的，
    // 不能还拿打开面板那一刻的旧数据。
    _current = updated ?? current;
    _settle(draft);
  }

  /// 一次写库收尾：内容还是最新的就记成「已保存」，否则保持「保存中」，
  /// 等后面那次写入。
  void _settle(_Draft written) {
    if (_closing) return;
    if (!mounted) {
      _dirty = false;
      return;
    }
    if (_draft() == written) _dirty = false;
    _written = true;
    setState(() {});
  }

  /// 底部「完成」：补写最后一笔再关面板。
  Future<void> _finish() async {
    _closing = true;
    _debounce?.cancel();
    try {
      if (_dirty) await _enqueue(_draft());
    } catch (_) {
      // 写库失败也别把人困在面板里。
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  /// 新建模式的「取消」：把这条自动建出来的任务整条丢掉再关面板。
  Future<void> _cancel() async {
    _closing = true;
    _debounce?.cancel();
    try {
      // 先等排队中的写入落地，才知道到底建没建出来。
      if (_dirty) {
        _dirty = false;
        await _enqueue(_draft());
      } else {
        await _queue;
      }
    } catch (_) {
      // 上面那次写没成功，就没有要收的东西。
    }
    final current = _current;
    if (current != null && _createdHere) {
      _createdHere = false;
      _current = null;
      try {
        await _repo.discard(current.id);
      } catch (_) {
        // 收不回来也不该挡住关闭；最多回收站/列表里留一条。
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  /// 进笔记页。先把面板里的改动落库，再 push。
  Future<void> _openNote() async {
    if (_current == null) return;
    _debounce?.cancel();
    try {
      if (_dirty) {
        _dirty = false;
        await _enqueue(_draft());
      }
    } catch (_) {
      // 落库失败也还能进笔记页，笔记是另一份内容。
    }
    final task = _current;
    if (task == null || !mounted) return;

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
    final task = _current;
    if (task == null) return;
    _closing = true;
    _debounce?.cancel();
    final repository = _repo;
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
    _touch();
  }

  /// 设 / 改提醒：弹窗里直接选日期、自己填 HH:mm + 选方式。
  ///
  /// 中途取消不改动原值。
  Future<void> _pickReminder() async {
    _titleFocus.unfocus();
    final now = DateTime.now();
    final choice = await showReminderPicker(
      context: context,
      now: now,
      initial: _remindAt,
      initialMode: _remindMode,
    );
    if (choice == null || !mounted) return;

    // 用户明确要提醒了才弹系统授权：先「闹钟和提醒」（非精确调度会飘几分钟，
    // 对「九点整吃药」这种场景不够），选了闹钟方式再引导「全屏通知」，否则
    // 锁屏弹不出来、也没有全屏闹钟界面可关。拒绝也不挡着，仍会照常注册。
    unawaited(
      _requestReminderPermissions(choice.mode == ReminderMode.alarm),
    );
    setState(() {
      _remindAt = choice.at;
      _remindMode = choice.mode;
    });
    _touch();
  }

  /// 系统授权走完还缺「全屏通知」时，弹窗说明并给一个直达开关页的按钮。
  ///
  /// 国产 ROM（如 vivo）还要关掉「锁屏显示 / 后台弹出界面」限制，一并提示，
  /// 否则到点只响铃、屏幕不亮也看不到闹钟界面。
  Future<void> _requestReminderPermissions(bool alarm) async {
    final granted = await NotificationService.instance
        .requestReminderPermissions(alarm: alarm);
    if (!alarm || granted || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('开启「全屏通知」'),
        content: const Text(
          '闹钟提醒需要系统的「全屏通知」权限，到点才会在锁屏上全屏弹出、'
          '并显示「关闭闹钟」按钮。\n\n'
          '没开时到点只会响铃并在通知栏提示。\n'
          '如果手机里关掉了本应用的「锁屏显示」「自启动」或「后台弹出界面」'
          '（vivo 在 设置 → 应用与权限 → 权限管理 → 权限），也请一并打开。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('暂不'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              unawaited(NotificationService.instance
                  .openFullScreenIntentSettings());
            },
            child: const Text('去开启'),
          ),
        ],
      ),
    );
  }

  /// 提醒入口上那行字：「明天 09:00」「12月18日 14:30」这样。
  String _remindLabel(DateTime today) {
    final at = _remindAt!;
    final clock = '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}';
    final day = DateTime(at.year, at.month, at.day);
    if (day == today) return '今天 $clock';
    if (day == addDays(today, 1)) return '明天 $clock';
    if (day == addDays(today, 2)) return '后天 $clock';
    return '${at.month}月${at.day}日 $clock';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final tomorrow = addDays(today, 1);
    final recurrence = RecurrenceRule.parse(_recurrence);

    // 笔记内容和这条任务的实时状态：存完笔记退回来，这里的摘要就是新的。
    final task = _current;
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
            onChanged: (_) => _touch(),
            onSubmitted: (_) => _finish(),
            decoration: InputDecoration(hintText: widget.titleHint),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          // 备注：永远是纯文本，两到五行，不解析任何语法。
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 5,
            onChanged: (_) => _touch(),
            decoration: const InputDecoration(hintText: '备注（可选）'),
          ),
          // 笔记是另一份东西，只在这里给个入口。任务还没 id 时不显示：
          // 输入框一有内容就会自动建出任务，入口随之出现。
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
                onSelected: (_) => _selectDue(today),
              ),
              ChoiceChip(
                label: const Text('明天'),
                selected: _dueAt != null && isSameDay(_dueAt!, tomorrow),
                onSelected: (_) => _selectDue(tomorrow),
              ),
              ChoiceChip(
                label: const Text('收集箱'),
                selected: _dueAt == null,
                onSelected: (_) => _selectDue(null),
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
          const SizedBox(height: 14),
          // 提醒和标签同一行放：都是单个胶囊，没设时高度增加极小，
          // 设了之后才多出「取消」那个胶囊。
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: ActionChip(
                  avatar: const Icon(Icons.sell_outlined, size: 16),
                  label: Text(
                    _tag ?? '标签',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: _pickTag,
                ),
              ),
              ActionChip(
                avatar: Icon(
                  _remindAt == null
                      ? Icons.notifications_none
                      : (_remindMode == ReminderMode.alarm
                          ? Icons.alarm
                          : Icons.notifications_active),
                  size: 16,
                ),
                label: Text(
                  _remindAt == null ? '提醒' : _remindLabel(today),
                ),
                onPressed: _pickReminder,
              ),
              if (_remindAt != null)
                ActionChip(
                  avatar: const Icon(Icons.alarm_off, size: 16),
                  label: const Text('取消'),
                  onPressed: () {
                    setState(() => _remindAt = null);
                    _touch();
                  },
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
                  onSelected: (_) => _selectRecurrence(option.value),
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
                  onSelected: (_) => _selectPriority(level),
                ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              if (_creating)
                TextButton(
                  onPressed: _cancel,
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
              // 一句话交代「不用点按钮」：改动停下就已经进库了。
              if (task != null && (_written || _dirty))
                _AutoSaveHint(pending: _dirty),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: _finish,
                child: const Text('完成'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _selectDue(DateTime? day) {
    setState(() => _dueAt = day);
    _touch();
  }

  void _selectPriority(int level) {
    setState(() => _priority = level);
    _touch();
  }

  void _selectRecurrence(String value) {
    setState(() => _recurrence = value);
    _touch();
  }

  /// 选标签：点已有标签、新建一个，或在面板里改名 / 删除。
  Future<void> _pickTag() async {
    _titleFocus.unfocus();
    final choice = await showTagPicker(
      context,
      selected: _tag,
      onSelectedChanged: (tag) {
        if (_closing || !mounted) return;
        final next = normalizeTag(tag);
        if (next == _tag) return;
        setState(() => _tag = next);
        _touch();
      },
    );
    if (!mounted || choice == null) return;
    final next = normalizeTag(choice.tag);
    if (next == _tag) return;
    setState(() => _tag = next);
    _touch();
  }
}

/// 底部那行小字：告诉用户改动已经进库，直接退出也不会丢。
class _AutoSaveHint extends StatelessWidget {
  const _AutoSaveHint({required this.pending});

  /// 还有改动没写完。
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = pending ? scheme.outline : scheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          pending ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
          size: 14,
          color: color,
        ),
        const SizedBox(width: 4),
        Text(
          pending ? '自动保存中' : '已自动保存',
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 11,
            color: color,
          ),
        ),
      ],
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
