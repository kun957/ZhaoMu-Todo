import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/task_sort.dart';
import '../../../core/task_tag.dart';
import '../task_providers.dart';

/// 标签选择结果。[tag] 为 null 表示选了「未分类」。
class TagChoice {
  const TagChoice(this.tag);

  final String? tag;
}

/// 打开标签选择面板：单选一个已有标签、新建一个标签，或进入管理模式改名 / 删除。
///
/// 返回 null 表示用户直接关掉了面板（取消）。通过 [onSelectedChanged] 同步
/// 管理动作对当前选中标签的影响（改名、删除时当前任务的标签跟着变）。
Future<TagChoice?> showTagPicker(
  BuildContext context, {
  String? selected,
  ValueChanged<String?>? onSelectedChanged,
}) async {
  final wide = MediaQuery.sizeOf(context).width >= 900;
  final panel = TagPickerPanel(
    selected: selected,
    onSelectedChanged: onSelectedChanged,
  );

  if (wide) {
    return showDialog<TagChoice>(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(child: panel),
        ),
      ),
    );
  }

  return showModalBottomSheet<TagChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: SingleChildScrollView(child: panel),
    ),
  );
}

/// 标签选择面板本体。
class TagPickerPanel extends ConsumerStatefulWidget {
  const TagPickerPanel({
    super.key,
    this.selected,
    this.onSelectedChanged,
  });

  final String? selected;
  final ValueChanged<String?>? onSelectedChanged;

  @override
  ConsumerState<TagPickerPanel> createState() => _TagPickerPanelState();
}

class _TagPickerPanelState extends ConsumerState<TagPickerPanel> {
  final TextEditingController _newTag = TextEditingController();
  late String? _selected = normalizeTag(widget.selected);
  bool _managing = false;

  @override
  void dispose() {
    _newTag.dispose();
    super.dispose();
  }

  void _applySelected(String? tag) {
    _selected = tag;
    widget.onSelectedChanged?.call(tag);
  }

  Future<void> _create() async {
    final normalized = normalizeTag(_newTag.text);
    if (normalized == null) return;
    final existing = await ref.read(taskRepositoryProvider).allTags();
    if (!mounted) return;
    final resolved = resolveTag(normalized, existing) ?? normalized;
    Navigator.of(context).pop(TagChoice(resolved));
  }

  Future<void> _rename(String oldName) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _RenameTagDialog(initial: oldName),
    );
    final next = normalizeTag(result);
    if (!mounted || next == null || next == oldName) return;

    final renamed = await ref.read(taskRepositoryProvider).renameTag(oldName, next);
    if (!mounted || renamed == null) return;
    await ref.read(taskTagOrderProvider.notifier).renameTag(oldName, renamed);
    // 折叠状态跟着改名走，别让这一组悄悄变回展开。
    await ref.read(taskTagCollapsedProvider.notifier).renameTag(oldName, renamed);
    if (!mounted) return;
    if (sameTag(_selected, oldName)) {
      setState(() => _applySelected(renamed));
    }
  }

  Future<void> _delete(String tagName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除标签「$tagName」？'),
        content: const Text('使用这个标签的待办会回到「未分类」，任务本身不会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(taskRepositoryProvider).deleteTag(tagName);
    if (!mounted) return;
    await ref.read(taskTagOrderProvider.notifier).removeTag(tagName);
    if (!mounted) return;
    await ref.read(taskTagCollapsedProvider.notifier).removeTag(tagName);
    if (!mounted) return;
    if (sameTag(_selected, tagName)) {
      setState(() => _applySelected(null));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tags = ref.watch(effectiveTagOrderProvider);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('标签', style: theme.textTheme.titleMedium),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() => _managing = !_managing),
                child: Text(_managing ? '完成' : '管理'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (_managing)
            _buildManage(theme, tags)
          else
            _buildPick(theme, scheme, tags),
        ],
      ),
    );
  }

  Widget _buildPick(ThemeData theme, ColorScheme scheme, List<String> tags) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('未分类'),
              selected: _selected == null,
              onSelected: (_) => Navigator.of(context).pop(const TagChoice(null)),
            ),
            for (final tag in tags)
              ChoiceChip(
                label: Text(tag),
                selected: sameTag(_selected, tag),
                onSelected: (_) => Navigator.of(context).pop(TagChoice(tag)),
              ),
          ],
        ),
        if (tags.isEmpty) ...[
          const SizedBox(height: 10),
          Text(
            '还没有标签。在下面输入一个名字，就会创建并选中它。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _newTag,
                maxLength: kTagMaxLength,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(kTagMaxLength),
                ],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _create(),
                decoration: const InputDecoration(
                  hintText: '新建标签，如 工作、日常',
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _create,
              child: const Text('添加'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildManage(ThemeData theme, List<String> tags) {
    if (tags.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(
          '还没有标签。点「完成」回到选择页新建一个。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tag in tags)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.sell_outlined, size: 18),
            title: Text(tag),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '重命名',
                  onPressed: () => _rename(tag),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
                IconButton(
                  tooltip: '删除',
                  onPressed: () => _delete(tag),
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
              ],
            ),
          ),
        const SizedBox(height: 4),
        Text(
          '删除标签不会删任务；带这个标签的待办会回到「未分类」。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// 重命名标签的弹窗：控制器跟着弹窗自己的生命周期走，关闭后不会在退场
/// 动画里被提前 dispose。
class _RenameTagDialog extends StatefulWidget {
  const _RenameTagDialog({required this.initial});

  final String initial;

  @override
  State<_RenameTagDialog> createState() => _RenameTagDialogState();
}

class _RenameTagDialogState extends State<_RenameTagDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名标签'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: kTagMaxLength,
        inputFormatters: [
          LengthLimitingTextInputFormatter(kTagMaxLength),
        ],
        textInputAction: TextInputAction.done,
        onSubmitted: (value) => Navigator.of(context).pop(value),
        decoration: const InputDecoration(hintText: '标签名'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('确定'),
        ),
      ],
    );
  }
}
