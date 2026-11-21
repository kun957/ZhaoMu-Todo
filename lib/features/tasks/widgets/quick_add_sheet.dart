import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/day.dart';
import '../task_providers.dart';

/// 打开「快速添加」面板：首页、收件箱右下角的 FAB 都走这里。
///
/// 窄屏从底部弹出，宽屏用居中对话框，和任务编辑面板（[openTaskEditor]）保持
/// 同一套形态；面板里回车即建，建完自动关闭。
Future<void> showQuickAddSheet(
  BuildContext context, {
  required DateTime? dueAt,
  required String hint,
}) async {
  final sheet = QuickAddSheet(initialDueAt: dueAt, hint: hint);
  final wide = MediaQuery.sizeOf(context).width >= 900;

  if (wide) {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: sheet,
        ),
      ),
    );
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => sheet,
  );
}

/// 快速添加面板的内容：一行标题 + 一排日期快捷选择。
///
/// 只做「先记下来」这一件事；备注、优先级、重复这些细项留给建好之后的编辑面板，
/// 免得每次记一条都要面对一整页表单。
class QuickAddSheet extends ConsumerStatefulWidget {
  const QuickAddSheet({
    super.key,
    required this.initialDueAt,
    required this.hint,
  });

  /// 新任务默认落在哪一天；null 表示收件箱。
  final DateTime? initialDueAt;

  /// 输入框的占位文案，由调用方按当前页面决定。
  final String hint;

  @override
  ConsumerState<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends ConsumerState<QuickAddSheet> {
  final TextEditingController _title = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  late DateTime? _dueAt = widget.initialDueAt;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _title.text.trim();
    if (text.isEmpty || _saving) return;
    setState(() => _saving = true);
    await ref.read(taskRepositoryProvider).create(title: text, dueAt: _dueAt);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _pickDate() async {
    // 先把键盘收起来：日期选择器是居中对话框，键盘还挂着会把可点区域压得很小。
    _focusNode.unfocus();
    final today = ref.read(todayProvider);
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueAt ?? today,
      firstDate: addDays(today, -365),
      lastDate: addDays(today, 3650),
      helpText: '选择日期',
    );
    if (picked == null || !mounted) return;
    setState(() => _dueAt = startOfDay(picked));
    _focusNode.requestFocus();
  }

  /// 选完日期把焦点还给输入框：点日期是录入动作中的一环，
  /// 不该让人再点一下输入框才能继续打字。
  void _selectDate(DateTime? due) {
    setState(() => _dueAt = due);
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final tomorrow = addDays(today, 1);
    final due = _dueAt;
    final dueText = dueLabel(due, today);
    final quickDate =
        due == null || isSameDay(due, today) || isSameDay(due, tomorrow);

    return Padding(
      // 键盘弹出时把面板顶到键盘上方；窄屏弹层里这层 padding 跟着 viewInsets 走。
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _title,
                    focusNode: _focusNode,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(hintText: widget.hint),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(width: 10),
                IconButton.filled(
                  onPressed: _saving ? null : _submit,
                  tooltip: '添加任务',
                  icon: const Icon(Icons.arrow_upward),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('加到哪天', style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('今天'),
                  selected: due != null && isSameDay(due, today),
                  onSelected: (_) => _selectDate(today),
                ),
                ChoiceChip(
                  label: const Text('明天'),
                  selected: due != null && isSameDay(due, tomorrow),
                  onSelected: (_) => _selectDate(tomorrow),
                ),
                ChoiceChip(
                  label: const Text('收集箱'),
                  selected: due == null,
                  onSelected: (_) => _selectDate(null),
                ),
                ActionChip(
                  // 不带图标：四个 chip 要挤在一行里，图标一上就换行了。
                  label: Text(quickDate ? '选日期' : dueText),
                  onPressed: _pickDate,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '回车即可添加，之后还能补备注、优先级和重复',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
